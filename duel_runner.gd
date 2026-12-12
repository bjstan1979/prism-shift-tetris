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
	OS.set_environment("DUEL_ROUND", str(maxi(1, round)))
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
	if not _scene_root.left_agent.strategy_loaded or not _scene_root.right_agent.strategy_loaded:
		quit(2)
		return true

	# With zero delay the next fight can already be live by the next frame.
	var fights: int = _scene_root.king_history.size()
	var finished: bool = fights > _last_king_round if _king_mode else _scene_root.is_series_over
	if finished:
		if not _scene_root.report_archived:
			push_error("DUEL_RUNNER_ERROR failed to archive current result")
			quit(3)
			return true
		if not _king_mode:
			print("DUEL_RUNNER_END winner=", _scene_root.match_status_label.text, " timed_out=false")
			_copy_report_to_desktop()
			quit(0)
			return true
		_last_king_round = fights
		print("KING_FIGHT_DONE #", fights, " ", _scene_root.last_king_report.last_report.winner, " wins=", _scene_root.king_wins)
		_copy_report_to_desktop()
		if _scene_root.king_crowned:
			var champ: String = _scene_root.king_streak_holder
			print("KING_CROWNED champion=", champ, " points=", _scene_root.king_wins[champ])
			quit(0)
			return true
		if _king_target_fights > 0 and fights >= _king_target_fights:
			print("DUEL_RUNNER_END king_fights=", fights)
			quit(0)
			return true

	if Time.get_ticks_msec() >= _deadline_ms:
		push_error("DUEL_RUNNER_TIMEOUT deadline_ms=%d" % _deadline_ms)
		quit(1)
		return true
	return false


func _copy_report_to_desktop() -> void:
	# Mirror only the current in-memory result, never a previous run's archive.
	var desktop := OS.get_environment("DUEL_DESKTOP")
	if desktop == "":
		desktop = "/mnt/c/Users/Administrator/Desktop"
	if not DirAccess.dir_exists_absolute(desktop):
		push_warning("Runner: desktop directory unavailable: " + desktop)
		return
	var dst := desktop.path_join("duel_report.json")
	var report: Dictionary = _scene_root.last_king_report.last_report if _king_mode else _scene_root.last_report
	var result := StrategyIO.export_report_file(report, dst)
	if result.ok:
		print("RUNNER_DESKTOP_REPORT ", dst)
	else:
		push_warning(result.error)
	if _king_mode:
		var king_result := StrategyIO.export_report_file(_scene_root.last_king_report, desktop.path_join("king_hill.json"))
		if not king_result.ok:
			push_warning(king_result.error)
