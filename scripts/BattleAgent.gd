class_name BattleAgent
extends RefCounted

var agent_name: String = "AGENT"
var style: String = "combo"  # "combo" or "survival"

# External strategy weights (JSON) OR programmable script (NDJSON stdio).
var strategy_path: String = ""
var agent_kind: String = "weights"  # "weights" or "script"
var weights: Dictionary = {}
var decisions: Array = []  # numeric decision log for replay/stats
var strategy_loaded: bool = false
var strategy_error: String = ""
var strategy_warnings: Array[String] = []

var _bridge: ExternalAgentBridge = null
var _last_think_ms: float = 0.0
var _last_source: String = "builtin"


func _init(p_name: String = "AGENT", p_style: String = "combo") -> void:
	agent_name = p_name
	style = p_style
	var slug := p_name.to_lower().replace("agent ", "")
	strategy_path = "res://strategies/%s.json" % slug
	_load_weights()


func set_strategy_path(path: String, selection: Dictionary = {}) -> void:
	shutdown()
	strategy_path = path
	_load_weights(selection)


func _load_weights(selection: Dictionary = {}) -> void:
	weights = {}
	agent_kind = "weights"
	strategy_loaded = false
	strategy_error = ""
	strategy_warnings = []
	var res := selection if selection.get("path") == strategy_path else StrategyIO.load_strategy_file(strategy_path)
	if res["ok"]:
		weights = res["data"]
		agent_kind = str(res.get("kind", "weights"))
		strategy_loaded = true
		strategy_warnings = res["warnings"]
		if agent_kind == "script":
			_bridge = ExternalAgentBridge.new()
			var raw_args: Array = weights.get("args", [])
			var packed := PackedStringArray()
			for a in raw_args:
				packed.append(str(a))
			_bridge.configure(
				str(weights.get("executable", "")),
				packed,
				int(weights.get("timeout_ms", ExternalAgentBridge.DEFAULT_TIMEOUT_MS))
			)
	else:
		strategy_error = str(res["error"])


func get_display_name() -> String:
	var n := str(weights.get("agent", "")).strip_edges()
	if n != "":
		return n
	return agent_name.replace("AGENT ", "")


func get_model_name() -> String:
	var m := str(weights.get("model", "")).strip_edges()
	return m if m != "" else "unknown"


func get_telemetry() -> Dictionary:
	if _bridge != null:
		return _bridge.get_telemetry()
	return {
		"protocol": "builtin_weights",
		"timeout_ms": 0,
		"think_count": decisions.size(),
		"avg_think_ms": 0.0,
		"max_think_ms": 0.0,
		"timeouts": 0,
		"invalid_moves": 0,
		"errors": 0,
		"last_error": "",
	}


func is_waiting_for_decision() -> bool:
	return agent_kind == "script" and _bridge != null and _bridge.is_thinking()


func has_pending_decision() -> bool:
	return agent_kind == "script" and _bridge != null and _bridge.has_pending_request()


func shutdown() -> void:
	if _bridge != null:
		_bridge.close()
		_bridge = null


func _w(key: String, default_val: float) -> float:
	if agent_kind != "weights":
		return default_val
	return float(weights.get(key, default_val))


func reset() -> void:
	decisions.clear()
	_last_think_ms = 0.0
	_last_source = "builtin"
	if _bridge != null:
		_bridge.close()
		_bridge.reset_stats()


# --- Lockstep Turn Decision API ---

func begin_turn_decision(board: BattleBoard, opp_snapshot: Dictionary) -> Dictionary:
	if board.is_game_over or board.active_piece.is_empty():
		return {"ready": true, "decision": {"type": "noop"}}

	if agent_kind == "script" and _bridge != null:
		var obs := _build_observation_from_snapshot(board, opp_snapshot)
		if _bridge.request_decision(obs):
			return {"ready": false, "decision": {}}
		# Failed to launch process -> deterministic fallback
		_last_think_ms = 0.0
		_last_source = "fallback_launch_error"
		return {"ready": true, "decision": _plan_builtin_decision(board)}

	_last_think_ms = 0.0
	_last_source = "builtin"
	return {"ready": true, "decision": _plan_builtin_decision(board)}


func poll_turn_decision(board: BattleBoard) -> Dictionary:
	if board.is_game_over or board.active_piece.is_empty():
		return {"ready": true, "decision": {"type": "noop"}}
	if agent_kind != "script" or _bridge == null or not _bridge.has_pending_request():
		return {"ready": true, "decision": _plan_builtin_decision(board)}

	var polled := _bridge.poll_decision()
	var st := str(polled.get("status", "idle"))
	if st == "thinking":
		return {"ready": false, "decision": {}}

	_last_think_ms = float(polled.get("elapsed_ms", 0.0))
	if st == "ok":
		var parsed := _parse_external_action(board, polled["action"])
		if bool(parsed["ok"]):
			_last_source = "script"
			return {"ready": true, "decision": parsed["decision"]}
		_bridge.invalid_moves += 1
		_last_source = "fallback_invalid"
		return {"ready": true, "decision": _plan_builtin_decision(board)}

	_last_source = "fallback_" + st
	return {"ready": true, "decision": _plan_builtin_decision(board)}


func record_turn_decision(board: BattleBoard, action_name: String, piece_num: int, piece_name: String) -> void:
	var heights := _compute_heights(board.grid)
	var sum_h := 0
	var max_h := 0
	for h in heights:
		sum_h += h
		max_h = maxi(max_h, h)
	decisions.append({
		"turn": board.turn_count,
		"action": action_name,
		"source": _last_source,
		"think_ms": snappedf(_last_think_ms, 0.01),
		"piece": piece_num,
		"piece_name": piece_name,
		"score": board.score,
		"level": board.level,
		"clears": board.total_clears,
		"attacks": board.attacks_sent,
		"combo": board.combo,
		"b2b": board.b2b,
		"blocks": _count_blocks(board.grid),
		"max_height": max_h,
		"sum_height": sum_h,
		"holes": _count_holes(board.grid),
		"garbage_pending": board.pending_garbage,
	})


# --- Perfect-Information Protocol v2 Observation Builders ---

func build_opponent_snapshot(opponent_board: BattleBoard) -> Dictionary:
	if opponent_board == null:
		return {}
	var oh := _compute_heights(opponent_board.grid)
	var omax := 0
	var osum := 0
	for h in oh:
		osum += h
		omax = maxi(omax, h)
	var opp_next: Array = []
	for np in opponent_board.next_queue:
		opp_next.append(BattleBoard.export_piece_dict(np))
	return {
		"grid": opponent_board.export_grid_compact(),
		"active_piece": BattleBoard.export_piece_dict(opponent_board.active_piece),
		"next_queue": opp_next,
		"hold_piece": BattleBoard.export_piece_dict(opponent_board.hold_piece),
		"can_hold": opponent_board.can_hold,
		"score": opponent_board.score,
		"level": opponent_board.level,
		"attacks_sent": opponent_board.attacks_sent,
		"pending_garbage": opponent_board.pending_garbage,
		"incoming_garbage": opponent_board.export_incoming_garbage(),
		"prism_charge": opponent_board.prism_charge,
		"combo": opponent_board.combo,
		"b2b": opponent_board.b2b,
		"heights": oh,
		"max_height": omax,
		"sum_height": osum,
		"holes": _count_holes(opponent_board.grid),
		"is_game_over": opponent_board.is_game_over,
	}


func _build_observation_from_snapshot(board: BattleBoard, opp_info: Dictionary) -> Dictionary:
	var heights := _compute_heights(board.grid)
	var max_h := 0
	var sum_h := 0
	for h in heights:
		sum_h += h
		max_h = maxi(max_h, h)

	var next_arr: Array = []
	for np in board.next_queue:
		next_arr.append(BattleBoard.export_piece_dict(np))

	return {
		"protocol_version": 2,
		"ruleset_version": BattleBoard.RULESET_VERSION,
		"width": GameData.GRID_WIDTH,
		"height": GameData.GRID_HEIGHT,
		"turn": board.turn_count,
		"match_state": {
			"turn": board.turn_count,
			"difficulty_tier": board.difficulty_tier,
			"attack_multiplier": snappedf(board.attack_multiplier, 0.01),
			"bedrock_rows": board.bedrock_rows,
			"max_garbage_per_lock": board.max_garbage_per_lock,
			"next_overdrive_in_turns": board.next_overdrive_in_turns(),
			"next_bedrock_in_turns": board.next_bedrock_in_turns(),
		},
		"self": {
			"grid": board.export_grid_compact(),
			"active_piece": BattleBoard.export_piece_dict(board.active_piece),
			"next_queue": next_arr,
			"hold_piece": BattleBoard.export_piece_dict(board.hold_piece),
			"can_hold": board.can_hold,
			"score": board.score,
			"level": board.level,
			"attacks_sent": board.attacks_sent,
			"prism_charge": board.prism_charge,
			"pending_garbage": board.pending_garbage,
			"incoming_garbage": board.export_incoming_garbage(),
			"combo": board.combo,
			"b2b": board.b2b,
			"bedrock_rows": board.bedrock_rows,
			"max_garbage_per_lock": board.max_garbage_per_lock,
			"heights": heights,
			"max_height": max_h,
			"sum_height": sum_h,
			"holes": _count_holes(board.grid),
		},
		"opponent": opp_info,
	}


# --- External Action Validation (v1 & v2 compatible) ---

static func _integer_in_range(value: Variant, low: int, high: int) -> bool:
	# JSON numbers arrive as floats. Check before narrowing or normalizing.
	return (value is int or value is float) and is_finite(value) and value >= low and value <= high and value == floorf(value)


func _parse_external_action(board: BattleBoard, resp: Dictionary) -> Dictionary:
	if not (resp.get("action", "place") is String and resp.get("use_hold", false) is bool and resp.get("use_nova", false) is bool):
		return {"ok": false, "decision": {}}
	var action := str(resp.get("action", "place")).strip_edges().to_lower()
	var use_hold: bool = resp.get("use_hold", false)
	if resp.get("use_nova", false):
		if resp.has("action") and action != "nova":
			return {"ok": false, "decision": {}}
		action = "nova"
	if use_hold and action != "place":
		return {"ok": false, "decision": {}}

	if action == "nova":
		if resp.has("element") and not _integer_in_range(resp.element, GameData.Element.SOLAR, GameData.Element.VERDANT):
			return {"ok": false, "decision": {}}
		var elem := int(resp.get("element", 0))
		if board.prism_charge >= GameData.MAX_PRISM_CHARGE and _count_playable_elements(board.grid, elem) > 0:
			return {"ok": true, "decision": {"type": "nova", "element": elem}}
		return {"ok": false, "decision": {}}

	# Standalone Hold (v1 compatible: engine executes hold and re-prompts within same turn)
	if action == "hold":
		if board.can_hold:
			return {"ok": true, "decision": {"type": "hold"}}
		return {"ok": false, "decision": {}}

	if action != "place":
		return {"ok": false, "decision": {}}

	var piece_to_place: Dictionary = board.active_piece
	if use_hold:
		if not board.can_hold:
			return {"ok": false, "decision": {}}
		piece_to_place = board.next_piece if board.hold_piece.is_empty() else board.hold_piece
		if piece_to_place.is_empty():
			return {"ok": false, "decision": {}}

	var rot_val = resp.get("rot", 0)
	if not _integer_in_range(rot_val, 0, 3):
		return {"ok": false, "decision": {}}
	var rot := int(rot_val)

	var base_piece := {
		"name": piece_to_place["name"],
		"cells": piece_to_place["cells"].duplicate(true),
		"pos": _compute_spawn_pos(piece_to_place),
	}
	var rot_piece := _rotated_piece(base_piece, rot)
	var spawn_pos := _compute_spawn_pos(rot_piece)

	var target_x := spawn_pos.x
	if resp.has("x"):
		var xv = resp["x"]
		if not _integer_in_range(xv, 0, GameData.GRID_WIDTH - 1):
			return {"ok": false, "decision": {}}
		target_x = int(xv)
	elif resp.has("lat_steps"):
		var lv = resp["lat_steps"]
		if not _integer_in_range(lv, -spawn_pos.x, GameData.GRID_WIDTH - 1 - spawn_pos.x):
			return {"ok": false, "decision": {}}
		target_x = spawn_pos.x + int(lv)
	else:
		return {"ok": false, "decision": {}}

	var target_pos := Vector2i(target_x, spawn_pos.y)
	if not BattleBoard.check_piece_valid(board.grid, rot_piece, target_pos):
		return {"ok": false, "decision": {}}

	return {
		"ok": true,
		"decision": {
			"type": "place",
			"rot": rot,
			"x": target_x,
			"use_hold": use_hold,
		},
	}


# --- Built-in Weight Heuristic Planner (Atomic Lockstep) ---

func _plan_builtin_decision(board: BattleBoard) -> Dictionary:
	if board.prism_charge >= GameData.MAX_PRISM_CHARGE and _count_playable_elements(board.grid) >= clampi(int(_w("nova_min_blocks", 12)), 1, 200):
		return {"type": "nova", "element": 0}

	var best_eval := _find_best_placement(board.grid, board.active_piece)
	var use_hold := false

	if board.can_hold:
		var hold_candidate: Dictionary = board.next_piece if board.hold_piece.is_empty() else board.hold_piece
		if not hold_candidate.is_empty() and BattleBoard.check_piece_valid(board.grid, hold_candidate, _compute_spawn_pos(hold_candidate)):
			var hold_eval := _find_best_placement(board.grid, hold_candidate)
			if bool(hold_eval["valid"]) and (not bool(best_eval["valid"]) or float(hold_eval["score"]) > float(best_eval["score"]) + _w("hold_bonus_threshold", 12.0)):
				use_hold = true
				best_eval = hold_eval

	return {
		"type": "place",
		"rot": int(best_eval["rot"]),
		"x": int(best_eval["x"]),
		"use_hold": use_hold,
	}


func _find_best_placement(g: Array, piece: Dictionary) -> Dictionary:
	var best_score := -1e18
	var best_rot := 0
	var best_x := int(GameData.GRID_WIDTH / 2) - 1
	var found_valid := false

	var base_piece := {
		"name": piece["name"],
		"cells": piece["cells"].duplicate(true),
		"pos": _compute_spawn_pos(piece),
	}

	var lr := clampi(int(_w("lat_range", 6.0)), 1, 9)
	for r in range(4):
		var rot_piece := _rotated_piece(base_piece, r)
		var spawn_pos: Vector2i = _compute_spawn_pos(rot_piece)
		rot_piece["pos"] = spawn_pos

		for lat_delta in range(-lr, lr + 1):
			var test_x := spawn_pos.x + lat_delta
			var test_pos := Vector2i(test_x, spawn_pos.y)
			if not BattleBoard.check_piece_valid(g, rot_piece, test_pos):
				continue

			var drop_pos := test_pos
			while BattleBoard.check_piece_valid(g, rot_piece, drop_pos + Vector2i(0, 1)):
				drop_pos += Vector2i(0, 1)

			var val := _evaluate_placement(g, rot_piece, drop_pos)
			if not found_valid or val > best_score:
				found_valid = true
				best_score = val
				best_rot = r
				best_x = test_x

	return {
		"valid": found_valid,
		"score": best_score,
		"rot": best_rot,
		"x": best_x,
	}


func _evaluate_placement(g: Array, piece: Dictionary, origin: Vector2i) -> float:
	var sim := BattleBoard.clone_grid(g)
	for c in piece["cells"]:
		var p: Vector2i = origin + c["offset"]
		if BattleBoard.in_bounds(p):
			sim[p.y][p.x] = {
				"element": c["element"],
				"catalyst": c["catalyst"],
			}

	BattleBoard.cascade_grid(sim, GameData.GravityDir.DOWN)

	var total_cleared := 0
	var total_lines := 0
	var total_resonance := 0
	var chains := 0
	var purged := false

	for _step in range(5):
		var res := BattleBoard.find_clears(sim, GameData.GravityDir.DOWN)
		var to_clear: Dictionary = res["to_clear"]
		if to_clear.is_empty():
			break
		chains += 1
		total_cleared += to_clear.size()
		total_lines += int(res["line_count"])
		total_resonance += int(res["resonance_groups"])
		if res["purged"]:
			purged = true
		for p in to_clear.keys():
			sim[p.y][p.x] = null
		BattleBoard.cascade_grid(sim, GameData.GravityDir.DOWN)

	var heights := _compute_heights(sim)
	var sum_h := 0
	var max_h := 0
	for h in heights:
		sum_h += h
		max_h = maxi(max_h, h)

	var bumpiness := 0
	for i in range(heights.size() - 1):
		bumpiness += absi(heights[i] - heights[i + 1])

	var holes := _count_holes(sim)
	var adj := _count_element_adjacency(sim)

	var w_clear := _w("w_clear", 28.0 if style == "combo" else 22.0)
	var w_chain := _w("w_chain", 95.0 if style == "combo" else 60.0)
	var w_line := _w("w_line", 55.0 if style == "survival" else 42.0)
	var w_res := _w("w_resonance", 35.0)
	var w_adj := _w("w_adj", 4.5 if style == "combo" else 2.2)
	var w_height := _w("w_height", -2.8 if style == "survival" else -2.0)
	var w_max_h := _w("w_max_h", -5.5 if style == "survival" else -3.5)
	var w_holes := _w("w_holes", -16.0 if style == "survival" else -11.0)
	var w_bump := _w("w_bump", -1.8 if style == "survival" else -1.1)
	var w_purge := _w("w_purge", 80.0)

	var score_val := 0.0
	score_val += float(total_cleared) * w_clear
	score_val += float(total_lines) * w_line
	score_val += float(total_resonance) * w_res
	score_val += float(maxi(0, chains - 1)) * w_chain
	if purged:
		score_val += w_purge
	score_val += float(adj) * w_adj
	score_val += float(sum_h) * w_height
	score_val += float(max_h) * w_max_h
	score_val += float(holes) * w_holes
	score_val += float(bumpiness) * w_bump
	return score_val


func _compute_heights(sim: Array) -> Array[int]:
	var heights: Array[int] = []
	heights.resize(GameData.GRID_WIDTH)
	for x in range(GameData.GRID_WIDTH):
		var h := 0
		for y in range(GameData.GRID_HEIGHT):
			if sim[y][x] != null:
				h = GameData.GRID_HEIGHT - y
				break
		heights[x] = h
	return heights


func _count_holes(sim: Array) -> int:
	var holes := 0
	for x in range(GameData.GRID_WIDTH):
		var seen_block := false
		for y in range(GameData.GRID_HEIGHT):
			if sim[y][x] != null:
				seen_block = true
			elif seen_block:
				holes += 1
	return holes


func _count_element_adjacency(sim: Array) -> int:
	var adj := 0
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			var c = sim[y][x]
			if c == null:
				continue
			var e: int = c["element"]
			if x + 1 < GameData.GRID_WIDTH and sim[y][x + 1] != null and sim[y][x + 1]["element"] == e:
				adj += 1
			if y + 1 < GameData.GRID_HEIGHT and sim[y + 1][x] != null and sim[y + 1][x]["element"] == e:
				adj += 1
	return adj


func _count_blocks(g: Array) -> int:
	var count := 0
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			if g[y][x] != null:
				count += 1
	return count


func _count_playable_elements(g: Array, target: int = 0) -> int:
	var count := 0
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			var c = g[y][x]
			if c != null:
				var e: int = int(c["element"])
				if e >= GameData.Element.SOLAR and e <= GameData.Element.VERDANT and (target == 0 or e == target):
					count += 1
	return count


func _rotated_piece(piece: Dictionary, rot_count: int) -> Dictionary:
	var cells: Array = []
	for c in piece["cells"]:
		var o: Vector2i = c["offset"]
		for _i in range(rot_count):
			o = GameData.rotate_offset_cw(o)
		cells.append({
			"offset": o,
			"element": c["element"],
			"catalyst": c["catalyst"],
		})
	return {
		"name": piece["name"],
		"cells": cells,
		"pos": piece["pos"],
	}


func _compute_spawn_pos(piece: Dictionary) -> Vector2i:
	var min_y := 999
	for c in piece["cells"]:
		var o: Vector2i = c["offset"]
		min_y = mini(min_y, o.y)
	var center_x := int(GameData.GRID_WIDTH / 2) - 1
	return Vector2i(center_x, -min_y)
