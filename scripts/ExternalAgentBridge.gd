class_name ExternalAgentBridge
extends RefCounted

# Persistent NDJSON stdin/stdout bridge for programmable external agents (Python/Node/etc.).
# Runs blocking pipe reads in a background Thread so Godot's UI never stutters, enforces a
# strict per-move timeout, tracks latency telemetry, and cleans up processes without zombies.

enum State { IDLE, THINKING, DONE, ERROR }

const DEFAULT_TIMEOUT_MS: int = 250
const MIN_TIMEOUT_MS: int = 50
const MAX_TIMEOUT_MS: int = 3000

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
var _response_dict: Dictionary = {}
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
		last_error = "Failed to launch external agent: " + executable
		return false
	_pid = int(info["pid"])
	_stdio = info["stdio"] as FileAccess
	_stderr = info.get("stderr", null) as FileAccess
	if _pid <= 0 or _stdio == null:
		last_error = "Invalid process handle for: " + executable
		close()
		return false
	return true


func is_running() -> bool:
	return _pid > 0 and _stdio != null and OS.is_process_running(_pid)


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
	if is_thinking():
		return false
	if not is_running():
		if not start_process():
			errors += 1
			return false

	_join_thread_if_finished()

	var line := JSON.stringify(obs)
	_stdio.store_line(line)
	_stdio.flush()

	var pipe := _stdio
	var start_ms := Time.get_ticks_msec()

	_mutex.lock()
	_state = State.THINKING
	_request_start_msec = start_ms
	_response_dict = {}
	_response_error = ""
	_response_elapsed_ms = 0.0
	_mutex.unlock()

	_thread = Thread.new()
	var err := _thread.start(Callable(self, "_worker_read_line").bind(pipe, start_ms))
	if err != OK:
		_mutex.lock()
		_state = State.ERROR
		_response_error = "Failed to start worker thread (%d)" % err
		_mutex.unlock()
		errors += 1
		last_error = _response_error
		return false
	return true


func _worker_read_line(pipe: FileAccess, start_ms: int) -> void:
	var raw := ""
	if pipe != null:
		raw = pipe.get_line()
	var elapsed := float(Time.get_ticks_msec() - start_ms)

	if raw.strip_edges() == "":
		_mutex.lock()
		_state = State.ERROR
		_response_error = "External agent closed stdout or returned empty line"
		_response_elapsed_ms = elapsed
		_mutex.unlock()
		return

	var json := JSON.new()
	var perr := json.parse(raw)
	if perr != OK or not (json.data is Dictionary):
		_mutex.lock()
		_state = State.ERROR
		_response_error = "Invalid JSON response from agent: " + raw.left(120)
		_response_elapsed_ms = elapsed
		_mutex.unlock()
		return

	_mutex.lock()
	_state = State.DONE
	_response_dict = json.data
	_response_elapsed_ms = elapsed
	_mutex.unlock()


func poll_decision() -> Dictionary:
	_mutex.lock()
	var s := _state
	var start_ms := _request_start_msec
	var resp := _response_dict
	var err_msg := _response_error
	var elapsed := _response_elapsed_ms
	_mutex.unlock()

	if s == State.IDLE:
		return {"status": "idle"}

	if s == State.THINKING:
		var now_elapsed := float(Time.get_ticks_msec() - start_ms)
		if now_elapsed >= float(timeout_ms):
			timeouts += 1
			last_error = "Decision timed out after %dms (limit %dms)" % [int(now_elapsed), timeout_ms]
			# Kill hung process so worker thread unblocks immediately
			close()
			return {"status": "timeout", "elapsed_ms": now_elapsed, "error": last_error}
		return {"status": "thinking", "elapsed_ms": now_elapsed}

	_join_thread_if_finished()

	_mutex.lock()
	_state = State.IDLE
	_mutex.unlock()

	if s == State.DONE:
		think_count += 1
		think_total_ms += elapsed
		think_max_ms = maxf(think_max_ms, elapsed)
		return {"status": "ok", "action": resp, "elapsed_ms": elapsed}

	errors += 1
	last_error = err_msg
	# Restart cleanly on next move if pipe broke
	if not is_running():
		close()
	return {"status": "error", "error": err_msg, "elapsed_ms": elapsed}


func _join_thread_if_finished() -> void:
	if _thread != null:
		if _thread.is_started():
			_thread.wait_to_finish()
		_thread = null


func close() -> void:
	if _pid > 0:
		if OS.is_process_running(_pid):
			if OS.get_name() in ["Linux", "macOS", "FreeBSD"]:
				OS.execute("pkill", ["-KILL", "-P", str(_pid)])
			OS.kill(_pid)
		_pid = -1
	_join_thread_if_finished()
	_stdio = null
	_stderr = null
	_mutex.lock()
	_state = State.IDLE
	_mutex.unlock()
