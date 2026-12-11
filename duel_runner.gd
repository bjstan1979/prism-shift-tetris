extends SceneTree

# Headless duel runner:
#   godot --headless --path . --script duel_runner.gd \
#     -- DUEL_ROUND=1 DUEL_SEED=12345 DUEL_OUT_DIR=/abs/path
# Loads Battle.tscn, fast-forwards until match over, writes numeric report.

var _scene_root: Node = null
var _deadline_ms: int = 240000
var _king_mode: bool = false
var _king_target_fights: int = 0
var _last_king_round: int = 0

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var round := 1
	var seed_val := 0
	var out_dir := OS.get_user_data_dir() + "/duel_reports"
	for a in args:
		if a.begins_with("DUEL_ROUND="):
			round = int(a.substr(11))
		elif a.begins_with("DUEL_SEED="):
			seed_val = int(a.substr(10))
		elif a.begins_with("DUEL_OUT_DIR="):
			out_dir = a.substr(13)
	OS.set_environment("DUEL_ROUND", str(round))
	OS.set_environment("DUEL_OUT_DIR", out_dir)
	OS.set_environment("DUEL_SERIES_DELAY", "0")
	# Pass through left/right strategy slugs, script paths, and series config.
	for a in args:
		if a.begins_with("DUEL_LEFT="):
			OS.set_environment("DUEL_LEFT", a.substr(10))
		elif a.begins_with("DUEL_RIGHT="):
			OS.set_environment("DUEL_RIGHT", a.substr(11))
		elif a.begins_with("DUEL_LEFT_PATH="):
			StrategyIO.left_strategy_path = a.substr(15)
		elif a.begins_with("DUEL_RIGHT_PATH="):
			StrategyIO.right_strategy_path = a.substr(16)
		elif a.begins_with("DUEL_BEST_OF="):
			OS.set_environment("DUEL_BEST_OF", a.substr(13))
		elif a.begins_with("DUEL_SEEDS="):
			OS.set_environment("DUEL_SEEDS", a.substr(11))
		elif a.begins_with("DUEL_KING="):
			OS.set_environment("DUEL_KING", a.substr(10))
		elif a.begins_with("DUEL_KING_FIGHTS="):
			_king_target_fights = int(a.substr(17))
		elif a.begins_with("DUEL_DEADLINE_MS="):
			OS.set_environment("DUEL_DEADLINE_MS", a.substr(17))
		elif a.begins_with("DUEL_TIMEOUT_SEC="):
			OS.set_environment("DUEL_TIMEOUT_SEC", a.substr(17))
	_king_mode = OS.get_environment("DUEL_KING") == "1"

	var best_of := maxi(1, int(OS.get_environment("DUEL_BEST_OF")))
	_deadline_ms = maxi(240000, best_of * 150000)
	var dl_env := OS.get_environment("DUEL_DEADLINE_MS").strip_edges()
	var to_env := OS.get_environment("DUEL_TIMEOUT_SEC").strip_edges()
	if dl_env != "":
		_deadline_ms = clampi(int(dl_env), 30000, 3600000)
	elif to_env != "":
		_deadline_ms = clampi(int(round(float(to_env) * 1000.0)), 30000, 3600000)

	var packed: PackedScene = load("res://scenes/Battle.tscn")
	if packed == null:
		push_error("Cannot load Battle.tscn")
		quit(2)
		return
	_scene_root = packed.instantiate()
	root.add_child(_scene_root)
	# deterministic seed
	if seed_val != 0:
		_scene_root.call("_set_fixed_seed", seed_val)
	# Defer speed change until the scene's @onready nodes exist.
	_scene_root.call_deferred("set", "speed_idx", 2)
	print("DUEL_RUNNER_START round=", round, " seed=", seed_val, " out=", out_dir,
		" left=", OS.get_environment("DUEL_LEFT"), " right=", OS.get_environment("DUEL_RIGHT"),
		" deadline_ms=", _deadline_ms)

func _process(_delta: float) -> bool:
	if _scene_root == null:
		return true
	if _king_mode:
		var kr: int = int(_scene_root.get("king_round"))
		var over_now: bool = bool(_scene_root.get("is_match_over"))
		if over_now and kr != _last_king_round:
			_last_king_round = kr
			var w: String = str(_scene_root.get("match_status_label").text)
			print("KING_FIGHT_DONE #", kr, " ", w,
				" wins=", _scene_root.get("king_wins"))
			_copy_report_to_desktop()
		# Let Battle auto-advance; stop once target reached or deadline hit.
		var crowned: bool = bool(_scene_root.get("king_crowned"))
		if crowned:
			var champ: String = str(_scene_root.get("king_streak_holder"))
			var st: int = int(_scene_root.get("king_streak"))
			print("KING_CROWNED champion=", champ, " points=", st)
			_copy_report_to_desktop()
			quit(0)
			return true
		if (_king_target_fights > 0 and kr > _king_target_fights) or Time.get_ticks_msec() > _deadline_ms:
			print("DUEL_RUNNER_END king_fights=", kr - 1)
			quit(0)
			return true
		return false
	var over: bool = bool(_scene_root.get("is_series_over"))
	var timed_out := (not over) and (Time.get_ticks_msec() > _deadline_ms)
	if over or timed_out:
		if timed_out:
			push_warning("DUEL_RUNNER_TIMEOUT deadline_ms=%d" % _deadline_ms)
		var winner: String = str(_scene_root.get("match_status_label").text)
		print("DUEL_RUNNER_END winner=", winner, " timed_out=", timed_out)
		_copy_report_to_desktop()
		quit(0)
		return true
	return false

func _copy_report_to_desktop() -> void:
	var round: int = int(OS.get_environment("DUEL_ROUND"))
	var out_dir: String = OS.get_environment("DUEL_OUT_DIR")
	var src := out_dir + "/duel_round_%d.json" % round
	if not FileAccess.file_exists(src):
		push_warning("Runner: round report missing: " + src)
		return
	var f := FileAccess.open(src, FileAccess.READ)
	if f == null:
		return
	var text := f.get_as_text()
	f.close()
	# Desktop path in this WSL setup; override via DUEL_DESKTOP env if needed.
	var desktop: String = OS.get_environment("DUEL_DESKTOP")
	if desktop == "":
		desktop = "/mnt/c/Users/Administrator/Desktop"
	var dst := desktop + "/duel_report.json"
	var g := FileAccess.open(dst, FileAccess.WRITE)
	if g:
		g.store_string(text)
		g.close()
		print("RUNNER_DESKTOP_REPORT ", dst)
	else:
		push_warning("Runner: cannot write desktop report: " + dst)
	# In king mode, also mirror the leaderboard file to the Desktop.
	if _king_mode:
		var ksrc := OS.get_executable_path().get_base_dir().path_join("king_hill.json")
		if FileAccess.file_exists(ksrc):
			var kf := FileAccess.open(ksrc, FileAccess.READ)
			var kt := kf.get_as_text()
			kf.close()
			var kdst := desktop + "/king_hill.json"
			var ko := FileAccess.open(kdst, FileAccess.WRITE)
			if ko:
				ko.store_string(kt)
				ko.close()
