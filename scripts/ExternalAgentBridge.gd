class_name ExternalAgentBridge
extends RefCounted

# Persistent NDJSON stdin/stdout bridge for programmable external agents (Python/Node/etc.).
# Runs blocking pipe reads in a background Thread so Godot's UI never stutters, enforces a
# strict per-move timeout, tracks latency telemetry, and cleans up processes without zombies.

enum State { IDLE, THINKING, DONE, ERROR }

const DEFAULT_TIMEOUT_MS: int = 250
const MIN_TIMEOUT_MS: int = 50
const MAX_TIMEOUT_MS: int = 3000
const MAX_REPLY_BYTES: int = 4096

var executable: String = ""
var args: PackedStringArray = PackedStringArray()
var timeout_ms: int = DEFAULT_TIMEOUT_MS
var last_error: String = ""

var _pid: int = -1
var _stdio: FileAccess = null
var _stderr: FileAccess = null
var _thread: Thread = null
var _mutex := Mutex.new()

var _state: int = State.IDLE
var _request_start_msec: int = 0
var _response_bytes := PackedByteArray()
var _response_error: String = ""
var _response_elapsed_ms: float = 0.0

# Latency & reliability telemetry exported in match review
var think_count: int = 0
var think_total_ms: float = 0.0
var think_max_ms: float = 0.0
var timeouts: int = 0
var errors: int = 0
var invalid_moves: int = 0


func configure(p_exec: String, p_args: PackedStringArray, p_timeout_ms: int = DEFAULT_TIMEOUT_MS) -> void:
	close()
	executable = p_exec
	args = p_args
	timeout_ms = clampi(p_timeout_ms, MIN_TIMEOUT_MS, MAX_TIMEOUT_MS)
	reset_stats()


func reset_stats() -> void:
	think_count = 0
	think_total_ms = 0.0
	think_max_ms = 0.0
	timeouts = 0
	errors = 0
	invalid_moves = 0
	last_error = ""


func get_telemetry() -> Dictionary:
	var avg_ms := (think_total_ms / float(think_count)) if think_count > 0 else 0.0
	return {
		"protocol": "ndjson_stdio",
		"timeout_ms": timeout_ms,
		"think_count": think_count,
		"avg_think_ms": snappedf(avg_ms, 0.01),
		"max_think_ms": snappedf(think_max_ms, 0.01),
		"timeouts": timeouts,
		"invalid_moves": invalid_moves,
		"errors": errors,
		"last_error": last_error,
	}


func start_process() -> bool:
	close()
	if executable.strip_edges() == "":
		last_error = "Empty executable path"
		return false
	var info := OS.execute_with_pipe(executable, args, true)
	if info.is_empty() or not info.has("pid") or not info.has("stdio"):
		last_error = "Failed to launch external agent"
		return false
	_pid = int(info["pid"])
	_stdio = info["stdio"] as FileAccess
	_stderr = info.get("stderr", null) as FileAccess
	if _pid <= 0 or _stdio == null:
		last_error = "Invalid external agent process handle"
		close()
		return false
	return true


func is_running() -> bool:
	_mutex.lock()
	if _pid > 0 and not OS.is_process_running(_pid):
		_pid = -1
	var running := _pid > 0 and _stdio != null
	_mutex.unlock()
	return running


func is_thinking() -> bool:
	_mutex.lock()
	var s := _state
	_mutex.unlock()
	return s == State.THINKING


func has_pending_request() -> bool:
	_mutex.lock()
	var s := _state
	_mutex.unlock()
	return s != State.IDLE


func request_decision(obs: Dictionary) -> bool:
	if has_pending_request():
		return false
	if not is_running() and not start_process():
		errors += 1
		return false

	var request := (JSON.stringify(obs) + "\n").to_utf8_buffer()
	var start_ms := Time.get_ticks_msec()
	_mutex.lock()
	_state = State.THINKING
	_request_start_msec = start_ms
	_response_bytes = PackedByteArray()
	_response_error = ""
	_response_elapsed_ms = 0.0
	_mutex.unlock()

	_thread = Thread.new()
	var err := _thread.start(_exchange.bind(request, start_ms))
	if err != OK:
		errors += 1
		last_error = "Failed to start worker thread (%d)" % err
		close()
		return false
	return true


func _exchange(request: PackedByteArray, start_ms: int) -> void:
	# A script can stop reading stdin. Even the write must stay off the UI thread.
	if _stdio.get_length() > 0:
		_finish_reply("Unsolicited agent output")
		return
	if not _stdio.store_buffer(request):
		_finish_reply("Failed to send observation")
		return
	_stdio.flush()
	var reply := PackedByteArray()
	while Time.get_ticks_msec() - start_ms < timeout_ms:
		# Consume diagnostic output without retaining it or starving stdout.
		if _stderr != null:
			var diagnostic_bytes := mini(8192, _stderr.get_length())
			if diagnostic_bytes > 0:
				_stderr.get_buffer(diagnostic_bytes)
		var available := _stdio.get_length()
		if available <= 0:
			if not is_running():
				if _stdio.get_length() > 0:
					continue
				_finish_reply("Agent exited without a complete reply")
				return
			OS.delay_msec(1)
			continue
		if available > MAX_REPLY_BYTES - reply.size():
			_finish_reply("Agent reply exceeds %d bytes" % MAX_REPLY_BYTES)
			return
		var chunk := _stdio.get_buffer(available)
		var newline := chunk.find(10)
		reply.append_array(chunk)
		if newline >= 0:
			if newline != chunk.size() - 1:
				_finish_reply("Multiple replies to one observation")
			else:
				_finish_reply("", reply)
			return
	_finish_reply("Decision timed out")


func _finish_reply(error: String, reply := PackedByteArray()) -> void:
	_mutex.lock()
	_response_elapsed_ms = float(Time.get_ticks_msec() - _request_start_msec)
	_response_error = error
	_response_bytes = reply
	_state = State.DONE if error == "" else State.ERROR
	_mutex.unlock()


func poll_decision() -> Dictionary:
	_mutex.lock()
	var s := _state
	var reply := _response_bytes
	var err_msg := _response_error
	# Use completion time for finished requests, even if polling was paused.
	var elapsed := float(Time.get_ticks_msec() - _request_start_msec) if s == State.THINKING else _response_elapsed_ms
	_mutex.unlock()

	if s == State.IDLE:
		return {"status": "idle"}
	if elapsed >= timeout_ms:
		timeouts += 1
		last_error = "Decision timed out after %dms (limit %dms)" % [int(elapsed), timeout_ms]
		close()
		return {"status": "timeout", "elapsed_ms": elapsed, "error": last_error}
	if s == State.THINKING:
		return {"status": "thinking", "elapsed_ms": elapsed}

	_join_thread_if_finished()
	_state = State.IDLE
	if s == State.DONE:
		var json := JSON.new()
		var raw := reply.get_string_from_utf8()
		if raw.to_utf8_buffer() == reply and json.parse(raw) == OK and json.data is Dictionary:
			think_count += 1
			think_total_ms += elapsed
			think_max_ms = maxf(think_max_ms, elapsed)
			return {"status": "ok", "action": json.data, "elapsed_ms": elapsed}
		err_msg = "Invalid JSON response from agent"

	# Never carry unread output into another turn or echo raw script data in reports.
	errors += 1
	last_error = err_msg
	close()
	return {"status": "error", "error": err_msg, "elapsed_ms": elapsed}


func _join_thread_if_finished() -> void:
	if _thread != null:
		if _thread.is_started():
			_thread.wait_to_finish()
		_thread = null


func close() -> void:
	# Detach the PID before killing it, so the reader cannot poll a reaped child.
	_mutex.lock()
	var pid := _pid
	_pid = -1
	_mutex.unlock()
	if pid > 0 and OS.is_process_running(pid):
		if OS.get_name() in ["Linux", "macOS", "FreeBSD"]:
			OS.execute("pkill", ["-KILL", "-P", str(pid)])
		OS.kill(pid)
	_join_thread_if_finished()
	_stdio = null
	_stderr = null
	_state = State.IDLE
