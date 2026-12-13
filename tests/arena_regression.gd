extends SceneTree

# Run with godot --headless --path . --script tests/arena_regression.gd
var failures := 0


func _init() -> void:
	_check(_test_actions_and_reports(), "action and report checks completed")
	_check(_test_bridge(), "bridge checks completed")
	print("Arena regression failures: ", failures)
	quit(1 if failures else 0)


func _check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", description)


func _test_actions_and_reports() -> bool:
	var board := BattleBoard.new()
	board.reset(12345)
	var agent := BattleAgent.new("AGENT ALPHA")
	var battle = load("res://scripts/Battle.gd").new()
	var stats := func(): return battle._numeric_stats(board, agent)
	_check(stats.call().pieces_placed == 0, "spawn is not a placement")
	_check(agent._parse_external_action(board, {"lat_steps": 0}).ok, "legacy placement")
	_check(agent._parse_external_action(board, {"x": 4.0, "rot": 3.0, "use_hold": true}).ok, "JSON integral numbers")
	for bad in [{"x": 4.5}, {"x": 4, "rot": -1}, {"x": 4, "rot": 4}, {"lat_steps": 0.5},
			{"x": 4, "use_hold": "false"}, {"x": 4, "rot": INF}, {"x": 4, "use_nova": 0}]:
		_check(not agent._parse_external_action(board, bad).ok, "reject " + str(bad))
	board.hold_active_piece()
	_check(not agent._parse_external_action(board, {"action": "hold"}).ok, "no double hold")
	_check(stats.call().pieces_placed == 0, "hold is not a placement")
	_check(not board.execute_place_and_resolve(0, -20).ok, "invalid drop")
	_check(board.execute_place_and_resolve(0, 4).ok, "valid drop")
	board.spawn_next_piece()
	_check(stats.call().pieces_placed == 1, "one successful lock")
	board.reset(12345)
	board.grid[19][0] = {"element": 1, "catalyst": false}
	board.prism_charge = 100
	_check(agent._parse_external_action(board, {"use_nova": true}).ok, "legacy auto nova")
	_check(agent._parse_external_action(board, {"action": "nova", "element": 1}).ok, "targeted nova")
	for elem in [0, 1.5, 2, 5, "1"]:
		_check(not agent._parse_external_action(board, {"action": "nova", "element": elem}).ok, "reject nova " + str(elem))
	_check(not board.execute_nova_and_resolve(2).ok and board.prism_charge == 100, "invalid nova preserves charge")
	var nova := board.execute_nova_and_resolve(1)
	_check(nova.net_attack == 7 and board.perfect_clears == 1, "direct nova perfect clear")
	_check(stats.call().pieces_placed == 0, "nova is not a placement")
	for x in range(GameData.GRID_WIDTH):
		board.grid[19][x] = {"element": GameData.Element.GARBAGE, "catalyst": false}
	board._resolve_board_reactions()
	_check(stats.call().lines_cleared == 1 and board.total_clears == 10, "one full row vs ten cells")
	board.is_game_over = true
	board.update_difficulty_turn(120)
	_check(board.turn_count == 120 and board.bedrock_rows == 0, "clock advances on topout without further gameplay")
	agent.agent_kind = "script"
	agent.weights = {"args": ["private-arg"]}
	agent.strategy_path = "/private-folder/agent.py"
	_check(not JSON.stringify(stats.call()).contains("private-"), "omit launch details from public reports")
	_check(not StrategyIO._validate_script_manifest({"command": ["python", null]}, "a.json").ok, "reject malformed command")
	_check(not StrategyIO._validate_script_manifest({"command": ["python"], "timeout_ms": INF}, "a.json").ok, "reject nonfinite timeout")
	var preset := StrategyIO.load_strategy_file("res://strategies/alpha.json")
	preset.data.agent = "SELECTED"
	agent.set_strategy_path(preset.path, preset)
	agent.reset()
	_check(agent.get_display_name() == "SELECTED", "preserve menu selection between games")
	battle.king_crown_target = 2
	battle._king_advance("left")
	battle.left_slug = "alpha"
	battle.right_slug = "gamma"
	battle._king_advance("right")
	battle.left_slug = "gamma"
	battle.right_slug = "beta"
	battle._king_advance("right")
	battle.left_slug = "beta"
	battle.right_slug = "alpha"
	battle._king_advance("right")
	_check(battle.king_crowned and battle.king_wins.alpha == 2 and battle.king_streak == 1, "wins vs streak")
	var exe_report := OS.get_executable_path().get_base_dir().path_join("duel_report.json")
	var exe_existed := FileAccess.file_exists(exe_report)
	var exe_hash_before := FileAccess.get_sha256(exe_report) if exe_existed else ""
	var report_dir := OS.get_user_data_dir().path_join("arena_regression_reports")
	var status_label := Label.new()
	var feed_label := Label.new()
	status_label.text = "SELECTED WINS"
	battle.left_board = board
	battle.right_board = board
	battle.left_agent = agent
	battle.right_agent = agent
	battle.match_status_label = status_label
	battle.attack_feed_label = feed_label
	battle.duel_out_dir = report_dir
	battle.duel_round = 99
	battle.is_match_over = true
	battle.is_series_over = true
	battle.king_mode = false
	battle._dump_duel_report("left")
	_check(battle.report_archived and battle.last_report.get("winner_side", "") == "left", "dump keeps archive and in-memory report")
	var exe_hash_after := FileAccess.get_sha256(exe_report) if FileAccess.file_exists(exe_report) else ""
	_check(FileAccess.file_exists(exe_report) == exe_existed and exe_hash_after == exe_hash_before, "do not auto-write duel_report.json next to exe")
	var manual_path := report_dir.path_join("manual_review.json")
	battle._on_export_review_selected(manual_path)
	var manual_parsed = JSON.parse_string(FileAccess.get_file_as_string(manual_path))
	_check(typeof(manual_parsed) == TYPE_DICTIONARY and manual_parsed.get("winner_side", "") == "left", "manual export writes last_report")
	DirAccess.remove_absolute(report_dir.path_join("duel_round_99.json"))
	DirAccess.remove_absolute(manual_path)
	DirAccess.remove_absolute(report_dir)
	status_label.free()
	feed_label.free()
	battle.free()
	return true


func _test_bridge() -> bool:
	var bridge := ExternalAgentBridge.new()
	var python := StrategyIO._default_python_exe()
	var fixture := "import sys,time\ninput()\n"
	var reply := "print('{}',flush=True)\ninput()"
	bridge.configure(python, ["-u", "-c", fixture + "time.sleep(0.12)\n" + reply], 60)
	_check(bridge.request_decision({}), "launch delayed fixture")
	OS.delay_msec(300)
	_check(bridge.poll_decision().status == "timeout" and bridge.timeouts == 1, "late response before delayed poll")
	bridge.configure(python, ["-u", "-c", fixture + reply], 500)
	_check(bridge.request_decision({}), "launch on-time fixture")
	OS.delay_msec(600)
	_check(bridge.poll_decision().status == "ok", "on-time response survives delayed poll")
	for line in ["print('private-invalid-data')", "print('{}\\n{}')", "print('{}' + ' ' * 20000)"]:
		bridge.configure(python, ["-u", "-c", fixture + line + "\ninput()"], 1000)
		_check(bridge.request_decision({}), "launch invalid-response fixture")
		var result := bridge.poll_decision()
		while result.status == "thinking":
			OS.delay_msec(2)
			result = bridge.poll_decision()
		_check(result.status == "error" and not bridge.is_running(), "discard bad response and reset pipe")
		_check(not bridge.last_error.contains("private-"), "no raw script output in telemetry")
	bridge.configure(python, ["-u", "-c", fixture + "sys.stderr.write('x'*65536)\n" + reply], 1500)
	_check(bridge.request_decision({"data": "a".repeat(12000)}), "large request and diagnostics")
	_check(not bridge.request_decision({}), "one outstanding request per agent")
	var result := bridge.poll_decision()
	while result.status == "thinking":
		OS.delay_msec(2)
		result = bridge.poll_decision()
	_check(result.status == "ok", "drain stderr while waiting for a reply")
	bridge.configure(python, ["-u", "-c", "import time;time.sleep(2)"], 80)
	_check(bridge.request_decision({"data": "a".repeat(131072)}), "stalled reader fixture")
	OS.delay_msec(120)
	_check(bridge.poll_decision().status == "timeout", "timeout blocked write")
	bridge.close()
	return true
