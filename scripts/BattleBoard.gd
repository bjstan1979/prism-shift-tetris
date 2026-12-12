class_name BattleBoard
extends RefCounted

# Pro Competitive Arena Ruleset (v2):
# - 100% deterministic turn-based lockstep (zero FPS/delta drift)
# - Isolated 9-bag shape + 12-bag balanced element-pair RNG (zero piece desync or drought)
# - Clean, deterministic, fully-observable incoming garbage waves [{lines, gap}]
# - Additive pro attack formula (Lines + Resonance + Chain + Purge + Combo + B2B + Perfect Clear)
# - Tactical targeted Prism Nova (element 1..4 selectable) with balanced charge rate

const RULESET_VERSION: int = 2
const NEXT_QUEUE_SIZE: int = 6

# Deterministic turn-based difficulty curve (replaces wall-clock sim_elapsed):
const OVERDRIVE_START_TURN: int = 60
const OVERDRIVE_STEP_TURN: int = 30
const OVERDRIVE_STEP_MULT: float = 0.25
const OVERDRIVE_MAX_MULT: float = 3.0
const BEDROCK_START_TURN: int = 120
const BEDROCK_INTERVAL_TURN: int = 15
const BASE_MAX_GARBAGE_PER_LOCK: int = 4
const CAP_MAX_GARBAGE_PER_LOCK: int = 10

var grid: Array = []
var active_piece: Dictionary = {}
var next_piece: Dictionary = {}
var next_queue: Array = []
var hold_piece: Dictionary = {}
var can_hold: bool = true

# Classic downward gravity only (Prism Shift battle arena: 10x20).
var gravity_dir: int = GameData.GravityDir.DOWN

var piece_counter: int = 0
var pieces_spawned: int = 0
var pieces_placed: int = 0
var turn_count: int = 0
var score: int = 0
var level: int = 1
var total_clears: int = 0
var lines_cleared: int = 0
var best_chain: int = 0
var combo: int = 0
var max_combo: int = 0
var b2b: int = 0
var max_b2b: int = 0
var perfect_clears: int = 0
var prism_charge: int = 0
var attacks_sent: int = 0
var pending_garbage: int = 0
var incoming_garbage: Array = []  # Array of {"lines": int, "gap": int}
var garbage_received_total: int = 0
var garbage_canceled_total: int = 0
var nova_activations: int = 0
var sim_elapsed: float = 0.0  # Kept for legacy report compatibility (= float(turn_count))
var difficulty_tier: int = 0
var attack_multiplier: float = 1.0
var bedrock_rows: int = 0
var max_garbage_per_lock: int = BASE_MAX_GARBAGE_PER_LOCK

var is_game_over: bool = false
var status_text: String = "READY"
var status_color: Color = Color(0.65, 0.85, 1.0)

# Strictly isolated deterministic RNG streams:
# _piece_rng is NEVER consumed by garbage or anything else -> both sides get identical piece k.
var _piece_rng := RandomNumberGenerator.new()
var _garbage_rng := RandomNumberGenerator.new()
var _shape_bag: Array[int] = []
var _elem_pair_bag: Array = []
var _last_garbage_gap: int = -1

# Visual/audio event queues drained by Battle.gd
var events: Array = []


func reset(seed_value: int) -> void:
	_piece_rng.seed = seed_value
	_garbage_rng.seed = int(seed_value) ^ 0x5F3759DF
	_shape_bag.clear()
	_elem_pair_bag.clear()
	_last_garbage_gap = -1

	grid.clear()
	for _y in range(GameData.GRID_HEIGHT):
		var row: Array = []
		row.resize(GameData.GRID_WIDTH)
		grid.append(row)

	gravity_dir = GameData.GravityDir.DOWN
	piece_counter = 0
	pieces_spawned = 0
	pieces_placed = 0
	turn_count = 0
	score = 0
	level = 1
	total_clears = 0
	lines_cleared = 0
	best_chain = 0
	combo = 0
	max_combo = 0
	b2b = 0
	max_b2b = 0
	perfect_clears = 0
	prism_charge = 0
	attacks_sent = 0
	pending_garbage = 0
	incoming_garbage.clear()
	garbage_received_total = 0
	garbage_canceled_total = 0
	nova_activations = 0
	sim_elapsed = 0.0
	difficulty_tier = 0
	attack_multiplier = 1.0
	bedrock_rows = 0
	max_garbage_per_lock = BASE_MAX_GARBAGE_PER_LOCK
	is_game_over = false
	status_text = "PLAYING"
	status_color = Color(0.55, 0.90, 1.0)
	hold_piece = {}
	can_hold = true
	events.clear()

	next_queue.clear()
	for _i in range(NEXT_QUEUE_SIZE):
		next_queue.append(_generate_piece())
	spawn_next_piece()


func _refill_shape_bag() -> void:
	_shape_bag.clear()
	for i in range(GameData.SHAPES.size()):
		_shape_bag.append(i)
	for i in range(_shape_bag.size() - 1, 0, -1):
		var j := _piece_rng.randi_range(0, i)
		var tmp: int = _shape_bag[i]
		_shape_bag[i] = _shape_bag[j]
		_shape_bag[j] = tmp


func _refill_elem_pair_bag() -> void:
	# All 12 ordered distinct pairs of the 4 elements -> exact uniform element balance every 12 pieces.
	_elem_pair_bag.clear()
	var elems := [
		GameData.Element.SOLAR,
		GameData.Element.FROST,
		GameData.Element.PULSE,
		GameData.Element.VERDANT,
	]
	for a in elems:
		for b in elems:
			if a != b:
				_elem_pair_bag.append([a, b])
	for i in range(_elem_pair_bag.size() - 1, 0, -1):
		var j := _piece_rng.randi_range(0, i)
		var tmp = _elem_pair_bag[i]
		_elem_pair_bag[i] = _elem_pair_bag[j]
		_elem_pair_bag[j] = tmp


func _generate_piece() -> Dictionary:
	piece_counter += 1
	if _shape_bag.is_empty():
		_refill_shape_bag()
	var shape_idx: int = _shape_bag.pop_back()
	var shape_def: Dictionary = GameData.SHAPES[shape_idx]
	var raw_cells: Array = shape_def["cells"]

	if _elem_pair_bag.is_empty():
		_refill_elem_pair_bag()
	var pair: Array = _elem_pair_bag.pop_back()
	var primary: int = int(pair[0])
	var secondary: int = int(pair[1])

	var has_catalyst := (piece_counter % 5 == 0)
	var cat_index := _piece_rng.randi() % raw_cells.size() if has_catalyst else -1

	var cells: Array = []
	for i in range(raw_cells.size()):
		var elem := primary if (i % 2 == 0) else secondary
		cells.append({
			"offset": raw_cells[i],
			"element": elem,
			"catalyst": (i == cat_index),
		})

	return {
		"name": shape_def["name"],
		"cells": cells,
		"pos": Vector2i.ZERO,
	}


func spawn_next_piece() -> void:
	if next_queue.is_empty():
		next_queue.append(_generate_piece())
	active_piece = next_queue.pop_front()
	while next_queue.size() < NEXT_QUEUE_SIZE:
		next_queue.append(_generate_piece())
	next_piece = next_queue[0]
	pieces_spawned += 1
	can_hold = true
	place_piece_at_spawn(active_piece)

	if not is_piece_valid(active_piece, active_piece["pos"]):
		_trigger_game_over()


func place_piece_at_spawn(piece: Dictionary) -> void:
	var min_y := 999
	for c in piece["cells"]:
		var o: Vector2i = c["offset"]
		min_y = mini(min_y, o.y)
	var center_x := int(GameData.GRID_WIDTH / 2) - 1
	piece["pos"] = Vector2i(center_x, -min_y)


func try_move(delta: Vector2i) -> bool:
	if is_game_over or active_piece.is_empty():
		return false
	var target: Vector2i = active_piece["pos"] + delta
	if is_piece_valid(active_piece, target):
		active_piece["pos"] = target
		events.append({"type": "sfx", "key": "move"})
		return true
	return false


func rotate_piece(dir: int) -> bool:
	if is_game_over or active_piece.is_empty():
		return false
	var new_cells: Array = []
	for c in active_piece["cells"]:
		var o: Vector2i = c["offset"]
		var rot := GameData.rotate_offset_cw(o) if dir > 0 else GameData.rotate_offset_ccw(o)
		new_cells.append({
			"offset": rot,
			"element": c["element"],
			"catalyst": c["catalyst"],
		})

	var candidate := {
		"name": active_piece["name"],
		"cells": new_cells,
		"pos": active_piece["pos"],
	}

	var kicks := [
		Vector2i(0, 0),
		Vector2i(1, 0),
		Vector2i(-1, 0),
		Vector2i(0, 1),
		Vector2i(0, -1),
		Vector2i(2, 0),
		Vector2i(-2, 0),
	]
	for kick in kicks:
		var test_pos: Vector2i = candidate["pos"] + kick
		if is_piece_valid(candidate, test_pos):
			candidate["pos"] = test_pos
			active_piece = candidate
			events.append({"type": "sfx", "key": "rotate"})
			return true
	return false


func hold_active_piece() -> bool:
	if is_game_over or not can_hold or active_piece.is_empty():
		return false
	can_hold = false
	var current_copy := {
		"name": active_piece["name"],
		"cells": active_piece["cells"].duplicate(true),
		"pos": Vector2i.ZERO,
	}
	if hold_piece.is_empty():
		hold_piece = current_copy
		spawn_next_piece()
		can_hold = false
	else:
		var swap := hold_piece
		hold_piece = current_copy
		active_piece = swap
		place_piece_at_spawn(active_piece)
		if not is_piece_valid(active_piece, active_piece["pos"]):
			_trigger_game_over()
			return false
	events.append({"type": "sfx", "key": "rotate"})
	return true


func step_gravity(is_soft_drop: bool = false) -> bool:
	if is_game_over or active_piece.is_empty():
		return false
	var target: Vector2i = active_piece["pos"] + Vector2i(0, 1)
	if is_piece_valid(active_piece, target):
		active_piece["pos"] = target
		if is_soft_drop:
			score += 1
		return true
	else:
		_lock_active_piece()
		return false


func hard_drop() -> void:
	if is_game_over or active_piece.is_empty():
		return
	var steps := 0
	while is_piece_valid(active_piece, active_piece["pos"] + Vector2i(0, 1)):
		active_piece["pos"] += Vector2i(0, 1)
		steps += 1
	score += steps * 2
	events.append({"type": "shake", "strength": 4.0, "duration": 0.10})
	_lock_active_piece()


# Atomic lockstep placement: rotates active_piece to `rot` CW, positions at column `target_x`,
# hard-drops straight down, resolves reactions & self-cancellation, and returns outgoing net attack.
# Caller (Battle.gd) handles simultaneous mid-air clash, existing garbage rise, new garbage queue, and spawn.
func execute_place_and_resolve(rot: int, target_x: int) -> Dictionary:
	if is_game_over or active_piece.is_empty():
		return {"ok": false, "net_attack": 0, "piece_name": "", "piece_num": pieces_spawned}

	var r := posmod(rot, 4)
	var rot_cells: Array = []
	var min_y := 999
	for c in active_piece["cells"]:
		var o: Vector2i = c["offset"]
		for _i in range(r):
			o = GameData.rotate_offset_cw(o)
		min_y = mini(min_y, o.y)
		rot_cells.append({
			"offset": o,
			"element": c["element"],
			"catalyst": c["catalyst"],
		})

	var rot_piece := {
		"name": active_piece["name"],
		"cells": rot_cells,
		"pos": Vector2i(target_x, -min_y),
	}

	if not check_piece_valid(grid, rot_piece, rot_piece["pos"]):
		return {"ok": false, "net_attack": 0, "piece_name": str(active_piece.get("name", "")), "piece_num": pieces_spawned}

	var drop_pos: Vector2i = rot_piece["pos"]
	var steps := 0
	while check_piece_valid(grid, rot_piece, drop_pos + Vector2i(0, 1)):
		drop_pos += Vector2i(0, 1)
		steps += 1
	rot_piece["pos"] = drop_pos
	active_piece = rot_piece
	score += steps * 2

	var piece_name := str(active_piece.get("name", ""))
	pieces_placed += 1
	var piece_num := pieces_spawned

	for c in active_piece["cells"]:
		var p: Vector2i = active_piece["pos"] + c["offset"]
		if in_bounds(p):
			grid[p.y][p.x] = {
				"element": c["element"],
				"catalyst": c["catalyst"],
			}
	events.append({"type": "sfx", "key": "lock"})
	events.append({"type": "shake", "strength": 3.5, "duration": 0.08})

	cascade_grid(grid, GameData.GravityDir.DOWN)
	var raw_attack := _resolve_board_reactions()
	var net_attack := _cancel_self_and_scale(raw_attack)
	return {
		"ok": true,
		"net_attack": net_attack,
		"piece_name": piece_name,
		"piece_num": piece_num,
	}


# Atomic lockstep Prism Nova: optionally targets a specific element (1..4); 0 = auto most frequent.
func execute_nova_and_resolve(target_element: int = 0) -> Dictionary:
	if is_game_over or prism_charge < GameData.MAX_PRISM_CHARGE:
		return {"ok": false, "net_attack": 0, "element": 0, "removed": 0}

	var counts: Dictionary = {}
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			var c = grid[y][x]
			if c != null:
				var e: int = int(c["element"])
				if e >= GameData.Element.SOLAR and e <= GameData.Element.VERDANT:
					counts[e] = counts.get(e, 0) + 1

	if counts.is_empty():
		return {"ok": false, "net_attack": 0, "element": 0, "removed": 0}

	var chosen_elem := 0
	if target_element != 0:
		if not counts.has(target_element):
			return {"ok": false, "net_attack": 0, "element": 0, "removed": 0}
		chosen_elem = target_element
	else:
		var max_count := -1
		for e in [GameData.Element.SOLAR, GameData.Element.FROST, GameData.Element.PULSE, GameData.Element.VERDANT]:
			var cnt: int = int(counts.get(e, 0))
			if cnt > max_count:
				max_count = cnt
				chosen_elem = e

	prism_charge = 0
	nova_activations += 1
	var removed := 0
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			if grid[y][x] != null and int(grid[y][x]["element"]) == chosen_elem:
				events.append({"type": "burst", "pos": Vector2i(x, y), "element": chosen_elem, "count": 10})
				grid[y][x] = null
				removed += 1

	var bonus := removed * 60 * level
	score += bonus
	status_text = "PRISM NOVA (%s)!" % str(GameData.ELEMENT_NAMES.get(chosen_elem, ""))
	status_color = Color(1.0, 1.0, 0.55)
	events.append({"type": "sfx", "key": "nova"})
	events.append({"type": "shake", "strength": 8.0, "duration": 0.18})
	events.append({"type": "popup", "pos": Vector2(5.0, 8.0), "text": "PRISM NOVA! +%d" % bonus, "color": Color(1.0, 1.0, 0.6)})

	cascade_grid(grid, GameData.GravityDir.DOWN)
	# Nova base attack = 1 + any cascade reaction attacks it triggers
	var raw_attack := _resolve_board_reactions(true) + 1
	var net_attack := _cancel_self_and_scale(raw_attack)
	return {
		"ok": true,
		"net_attack": net_attack,
		"element": chosen_elem,
		"removed": removed,
	}


func record_outgoing_attack(net_attack: int) -> void:
	if net_attack <= 0:
		return
	attacks_sent += net_attack
	events.append({"type": "attack", "amount": net_attack})


func record_clash_cancel(amount: int) -> void:
	if amount <= 0:
		return
	garbage_canceled_total += amount
	events.append({
		"type": "popup",
		"pos": Vector2(5.0, 5.0),
		"text": "CLASH -%d!" % amount,
		"color": Color(0.55, 0.90, 1.0),
	})


func update_difficulty_turn(new_turn: int) -> void:
	turn_count = maxi(0, new_turn)
	sim_elapsed = float(turn_count)
	if is_game_over:
		return

	if turn_count >= OVERDRIVE_START_TURN:
		var new_tier := 1 + int((turn_count - OVERDRIVE_START_TURN) / OVERDRIVE_STEP_TURN)
		if new_tier != difficulty_tier:
			difficulty_tier = new_tier
			attack_multiplier = minf(OVERDRIVE_MAX_MULT, 1.0 + float(difficulty_tier) * OVERDRIVE_STEP_MULT)
			max_garbage_per_lock = mini(CAP_MAX_GARBAGE_PER_LOCK, BASE_MAX_GARBAGE_PER_LOCK + difficulty_tier)
			events.append({
				"type": "popup",
				"pos": Vector2(5.0, 4.0),
				"text": "OVERDRIVE x%.2f!" % attack_multiplier,
				"color": Color(1.0, 0.72, 0.25),
			})

	if turn_count >= BEDROCK_START_TURN:
		var target_bedrock := mini(
			GameData.GRID_HEIGHT - 2,
			1 + int((turn_count - BEDROCK_START_TURN) / BEDROCK_INTERVAL_TURN)
		)
		while bedrock_rows < target_bedrock and not is_game_over:
			push_bedrock_row()


func update_difficulty(new_sim_elapsed: float) -> void:
	# Compatibility wrapper for callers passing float elapsed.
	update_difficulty_turn(int(new_sim_elapsed))


func next_overdrive_in_turns() -> int:
	if attack_multiplier >= OVERDRIVE_MAX_MULT:
		return -1
	if turn_count < OVERDRIVE_START_TURN:
		return OVERDRIVE_START_TURN - turn_count
	var next_tier := difficulty_tier + 1
	var target_turn := OVERDRIVE_START_TURN + (next_tier - 1) * OVERDRIVE_STEP_TURN
	return maxi(1, target_turn - turn_count)


func next_bedrock_in_turns() -> int:
	if bedrock_rows >= GameData.GRID_HEIGHT - 2:
		return -1
	if turn_count < BEDROCK_START_TURN:
		return BEDROCK_START_TURN - turn_count
	var target_turn := BEDROCK_START_TURN + bedrock_rows * BEDROCK_INTERVAL_TURN
	return maxi(1, target_turn - turn_count)


func push_bedrock_row() -> void:
	if is_game_over:
		return
	var topped_out := false
	for x in range(GameData.GRID_WIDTH):
		if grid[0][x] != null:
			topped_out = true
			break
	for y in range(1, GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			grid[y - 1][x] = grid[y][x]
	var bottom_y := GameData.GRID_HEIGHT - 1
	for x in range(GameData.GRID_WIDTH):
		grid[bottom_y][x] = {"element": GameData.Element.BEDROCK, "catalyst": false}
	bedrock_rows += 1
	if not active_piece.is_empty() and not is_piece_valid(active_piece, active_piece["pos"]):
		var lifted: Vector2i = active_piece["pos"] + Vector2i(0, -1)
		if is_piece_valid(active_piece, lifted):
			active_piece["pos"] = lifted
		else:
			topped_out = true
	status_text = "HURRY UP! BEDROCK %d" % bedrock_rows
	status_color = Color(1.0, 0.45, 0.30)
	events.append({"type": "shake", "strength": 6.0, "duration": 0.16})
	events.append({"type": "popup", "pos": Vector2(5.0, 12.0), "text": "BEDROCK +%d!" % bedrock_rows, "color": Color(1.0, 0.48, 0.30)})
	if topped_out:
		_trigger_game_over()


func _cancel_self_and_scale(raw_attack: int) -> int:
	if raw_attack <= 0:
		return 0
	var scaled_attack := int(ceil(float(raw_attack) * attack_multiplier))
	var net_attack := scaled_attack
	if pending_garbage > 0:
		var canceled := mini(net_attack, pending_garbage)
		_consume_incoming_garbage_front(canceled)
		garbage_canceled_total += canceled
		net_attack -= canceled
		if canceled > 0:
			events.append({
				"type": "popup",
				"pos": Vector2(5.0, 6.0),
				"text": "COUNTER -%d!" % canceled,
				"color": Color(0.45, 0.95, 0.85),
			})
	return net_attack


func _consume_incoming_garbage_front(amount: int) -> void:
	var rem := amount
	while rem > 0 and not incoming_garbage.is_empty():
		var wave: Dictionary = incoming_garbage[0]
		var wlines: int = int(wave["lines"])
		if wlines <= rem:
			rem -= wlines
			incoming_garbage.pop_front()
		else:
			wave["lines"] = wlines - rem
			rem = 0
	_recompute_pending_garbage()


func _recompute_pending_garbage() -> void:
	var total := 0
	for w in incoming_garbage:
		total += int(w["lines"])
	pending_garbage = total


func _emit_attack_with_cancellation(raw_attack: int) -> void:
	var net_attack := _cancel_self_and_scale(raw_attack)
	if net_attack > 0:
		record_outgoing_attack(net_attack)


func _lock_active_piece() -> void:
	pieces_placed += 1
	for c in active_piece["cells"]:
		var p: Vector2i = active_piece["pos"] + c["offset"]
		if in_bounds(p):
			grid[p.y][p.x] = {
				"element": c["element"],
				"catalyst": c["catalyst"],
			}
	events.append({"type": "sfx", "key": "lock"})
	cascade_grid(grid, GameData.GravityDir.DOWN)
	var attack := _resolve_board_reactions()
	_emit_attack_with_cancellation(attack)
	if pending_garbage > 0:
		apply_existing_garbage()
	if not is_game_over:
		spawn_next_piece()


func tick_shift_warning(_delta: float) -> bool:
	return false


func _is_playable_board_empty() -> bool:
	var playable_bottom := GameData.GRID_HEIGHT - bedrock_rows
	for y in range(playable_bottom):
		for x in range(GameData.GRID_WIDTH):
			if grid[y][x] != null:
				return false
	return true


func _resolve_board_reactions(from_nova: bool = false) -> int:
	var chain_depth := 0
	var total_attack := 0
	var total_lines_this_turn := 0
	var any_purged := false

	while true:
		var res := find_clears(grid, GameData.GravityDir.DOWN)
		var to_clear: Dictionary = res["to_clear"]
		var line_count: int = res["line_count"]
		var resonance_groups: int = res["resonance_groups"]
		var purged: bool = res["purged"]

		if purged:
			any_purged = true
			events.append({"type": "popup", "pos": Vector2(5.0, 5.5), "text": "PRISM PURGE!", "color": Color(1.0, 0.95, 0.45)})

		if to_clear.is_empty():
			break

		chain_depth += 1
		best_chain = maxi(best_chain, chain_depth)
		total_lines_this_turn += line_count
		lines_cleared += line_count
		var cleared_count := to_clear.size()
		total_clears += cleared_count

		var sum_pos := Vector2.ZERO
		for p in to_clear.keys():
			var cell = grid[p.y][p.x]
			if cell != null:
				events.append({"type": "burst", "pos": p, "element": cell["element"], "count": 7})
				grid[p.y][p.x] = null
			sum_pos += Vector2(p)

		var pts := (cleared_count * 25 + line_count * 120 + resonance_groups * 60) * chain_depth * level
		score += pts
		# Balanced strategic charge rate (~15-25 turns per Nova)
		prism_charge = mini(GameData.MAX_PRISM_CHARGE, prism_charge + cleared_count * 1 + chain_depth * 4)
		level = 1 + int(total_clears / 32)

		# Additive Pro Attack Formula (no elif swallowing!)
		var step_atk := 0
		if line_count == 2:
			step_atk += 1
		elif line_count == 3:
			step_atk += 3
		elif line_count >= 4:
			step_atk += 5
		if resonance_groups > 0:
			step_atk += resonance_groups
		if chain_depth >= 2:
			step_atk += chain_depth * 2 - 1
		if purged:
			step_atk += 2
		total_attack += step_atk

		var avg_pos := sum_pos / float(maxi(cleared_count, 1))
		if chain_depth > 1:
			status_text = "CHAIN x%d!" % chain_depth
			status_color = Color(1.0, 0.85, 0.35)
			events.append({"type": "popup", "pos": avg_pos, "text": "CHAIN x%d! +%d" % [chain_depth, pts], "color": Color(1.0, 0.85, 0.35)})
		elif line_count > 0:
			status_text = "LINE CLEAR!"
			status_color = Color(0.55, 0.95, 1.0)
			events.append({"type": "popup", "pos": avg_pos, "text": "LINE CLEAR! +%d" % pts, "color": Color(0.55, 0.95, 1.0)})
		else:
			status_text = "RESONANCE!"
			status_color = Color(0.95, 0.65, 1.0)
			events.append({"type": "popup", "pos": avg_pos, "text": "RESONANCE! +%d" % pts, "color": Color(0.95, 0.65, 1.0)})

		if line_count > 0 and chain_depth == 1:
			events.append({"type": "sfx", "key": "line"})
		else:
			events.append({"type": "combo", "depth": chain_depth})

		events.append({"type": "shake", "strength": 5.0 + float(chain_depth) * 1.4, "duration": 0.14})
		cascade_grid(grid, GameData.GravityDir.DOWN)

	# Turn-level pro bonuses: Combo (REN), Back-to-Back (B2B), Perfect Clear (All Clear)
	if chain_depth > 0:
		combo += 1
		max_combo = maxi(max_combo, combo)
		if combo >= 2:
			total_attack += mini(combo - 1, 4)

		var is_heavy := (total_lines_this_turn >= 2) or (chain_depth >= 2) or any_purged
		if is_heavy:
			if b2b > 0:
				total_attack += 1
			b2b += 1
			max_b2b = maxi(max_b2b, b2b)
		else:
			b2b = 0
	elif not from_nova:
		combo = 0

	# A direct Nova can remove the last block without starting a cascade.
	if (chain_depth > 0 or from_nova) and _is_playable_board_empty():
		perfect_clears += 1
		total_attack += 6
		score += 5000 * level
		events.append({
			"type": "popup",
			"pos": Vector2(5.0, 7.0),
			"text": "PERFECT CLEAR! +6",
			"color": Color(1.0, 0.95, 0.35),
		})

	return total_attack


func activate_prism_nova(target_element: int = 0) -> bool:
	var res := execute_nova_and_resolve(target_element)
	if not bool(res["ok"]):
		return false
	var net_atk := int(res["net_attack"])
	if net_atk > 0:
		record_outgoing_attack(net_atk)
	return true


func _next_deterministic_garbage_gap() -> int:
	# Clean wave gap column from isolated _garbage_rng; avoids repeating the exact same column back-to-back.
	var gap := _garbage_rng.randi() % GameData.GRID_WIDTH
	if gap == _last_garbage_gap:
		gap = (gap + 1 + (_garbage_rng.randi() % (GameData.GRID_WIDTH - 1))) % GameData.GRID_WIDTH
	_last_garbage_gap = gap
	return gap


func queue_garbage(amount: int, gap_override: int = -1) -> void:
	if is_game_over or amount <= 0:
		return
	var gap := gap_override if (gap_override >= 0 and gap_override < GameData.GRID_WIDTH) else _next_deterministic_garbage_gap()
	incoming_garbage.append({"lines": amount, "gap": gap})
	_recompute_pending_garbage()
	garbage_received_total += amount


func export_incoming_garbage() -> Array:
	var out: Array = []
	for w in incoming_garbage:
		out.append({"lines": int(w["lines"]), "gap": int(w["gap"])})
	return out


func apply_existing_garbage() -> void:
	var budget := mini(pending_garbage, max_garbage_per_lock)
	if budget <= 0:
		return

	var insert_y := GameData.GRID_HEIGHT - 1 - bedrock_rows
	if insert_y < 0:
		_trigger_game_over()
		return

	var added := 0
	var topped_out := false
	while budget > 0 and not incoming_garbage.is_empty():
		var wave: Dictionary = incoming_garbage[0]
		var wlines: int = int(wave["lines"])
		var gap: int = int(wave["gap"])
		var take := mini(budget, wlines)
		for _i in range(take):
			for x in range(GameData.GRID_WIDTH):
				if grid[0][x] != null:
					topped_out = true
					break
			for y in range(1, insert_y + 1):
				for x in range(GameData.GRID_WIDTH):
					grid[y - 1][x] = grid[y][x]
			for x in range(GameData.GRID_WIDTH):
				if x == gap:
					grid[insert_y][x] = null
				else:
					grid[insert_y][x] = {"element": GameData.Element.GARBAGE, "catalyst": false}
			added += 1
		budget -= take
		if take >= wlines:
			incoming_garbage.pop_front()
		else:
			wave["lines"] = wlines - take

	_recompute_pending_garbage()

	if added > 0:
		status_text = "GARBAGE +%d!" % added
		status_color = Color(1.0, 0.42, 0.42)
		events.append({"type": "shake", "strength": 5.0, "duration": 0.14})
		events.append({"type": "popup", "pos": Vector2(5.0, 14.0), "text": "INCOMING +%d!" % added, "color": Color(1.0, 0.42, 0.42)})

	if topped_out:
		_trigger_game_over()


func _trigger_game_over() -> void:
	is_game_over = true
	status_text = "GAME OVER"
	status_color = Color(1.0, 0.35, 0.35)
	events.append({"type": "sfx", "key": "gameover"})


func is_piece_valid(piece: Dictionary, origin: Vector2i) -> bool:
	return check_piece_valid(grid, piece, origin)


func compute_ghost_cells() -> Array:
	if active_piece.is_empty() or is_game_over:
		return []
	var test_pos: Vector2i = active_piece["pos"]
	while is_piece_valid(active_piece, test_pos + Vector2i(0, 1)):
		test_pos += Vector2i(0, 1)
	var result: Array = []
	for c in active_piece["cells"]:
		result.append({
			"pos": test_pos + c["offset"],
			"element": c["element"],
			"catalyst": c["catalyst"],
		})
	return result


func get_active_cells() -> Array:
	if active_piece.is_empty() or is_game_over:
		return []
	var act: Array = []
	for c in active_piece["cells"]:
		act.append({
			"pos": active_piece["pos"] + c["offset"],
			"element": c["element"],
			"catalyst": c["catalyst"],
		})
	return act


func export_grid_compact() -> Array:
	# 20x10 matrix: 0=empty, 1..4=element, 5=garbage, 6=bedrock, 11..14=element+catalyst
	var mat: Array = []
	for y in range(GameData.GRID_HEIGHT):
		var row: Array = []
		row.resize(GameData.GRID_WIDTH)
		for x in range(GameData.GRID_WIDTH):
			var c = grid[y][x]
			if c == null:
				row[x] = 0
			else:
				row[x] = int(c["element"]) + (10 if bool(c["catalyst"]) else 0)
		mat.append(row)
	return mat


static func export_piece_dict(piece: Dictionary) -> Dictionary:
	if piece.is_empty():
		return {}
	var cells_out: Array = []
	for c in piece["cells"]:
		var o: Vector2i = c["offset"]
		cells_out.append({
			"dx": o.x,
			"dy": o.y,
			"element": int(c["element"]),
			"catalyst": bool(c["catalyst"]),
		})
	return {
		"name": str(piece.get("name", "")),
		"cells": cells_out,
	}


static func in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.x < GameData.GRID_WIDTH and p.y >= 0 and p.y < GameData.GRID_HEIGHT


static func check_piece_valid(g: Array, piece: Dictionary, origin: Vector2i) -> bool:
	for c in piece["cells"]:
		var p: Vector2i = origin + c["offset"]
		if not in_bounds(p):
			return false
		if g[p.y][p.x] != null:
			return false
	return true


static func clone_grid(g: Array) -> Array:
	var copy: Array = []
	for y in range(GameData.GRID_HEIGHT):
		var row: Array = []
		row.resize(GameData.GRID_WIDTH)
		for x in range(GameData.GRID_WIDTH):
			var cell = g[y][x]
			if cell != null:
				row[x] = {"element": cell["element"], "catalyst": cell["catalyst"]}
		copy.append(row)
	return copy


static func cascade_grid(g: Array, _gdir: int = GameData.GravityDir.DOWN) -> void:
	# Fast O(W*H) column compaction downward
	for x in range(GameData.GRID_WIDTH):
		var write_y := GameData.GRID_HEIGHT - 1
		for y in range(GameData.GRID_HEIGHT - 1, -1, -1):
			if g[y][x] != null:
				if write_y != y:
					g[write_y][x] = g[y][x]
					g[y][x] = null
				write_y -= 1


static func find_clears(g: Array, _gdir: int = GameData.GravityDir.DOWN) -> Dictionary:
	var to_clear: Dictionary = {}
	var purge_elements: Dictionary = {}
	var line_count := 0
	var resonance_groups := 0

	# Track A: Full horizontal rows (rows containing indestructible BEDROCK cannot be cleared)
	for y in range(GameData.GRID_HEIGHT):
		var full := true
		for x in range(GameData.GRID_WIDTH):
			if g[y][x] == null or int(g[y][x]["element"]) == GameData.Element.BEDROCK:
				full = false
				break
		if full:
			line_count += 1
			for x in range(GameData.GRID_WIDTH):
				to_clear[Vector2i(x, y)] = true
				if g[y][x]["catalyst"]:
					purge_elements[g[y][x]["element"]] = true

	# Track B: 4+ orthogonally connected same-element resonance (neutral garbage never self-resonates,
	# but adjacent garbage blocks shatter when touched by a resonance clear)
	var visited: Dictionary = {}
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			var start := Vector2i(x, y)
			if g[y][x] == null or visited.has(start):
				continue
			var elem: int = g[y][x]["element"]
			if elem == GameData.Element.GARBAGE or elem == GameData.Element.BEDROCK:
				visited[start] = true
				continue
			var group: Array[Vector2i] = []
			var queue: Array[Vector2i] = [start]
			visited[start] = true
			while not queue.is_empty():
				var cur: Vector2i = queue.pop_front()
				group.append(cur)
				for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nxt: Vector2i = cur + dir
					if in_bounds(nxt) and not visited.has(nxt) and g[nxt.y][nxt.x] != null:
						if g[nxt.y][nxt.x]["element"] == elem:
							visited[nxt] = true
							queue.append(nxt)
			if group.size() >= GameData.RESONANCE_MIN_GROUP:
				resonance_groups += 1
				for p in group:
					to_clear[p] = true
					if g[p.y][p.x]["catalyst"]:
						purge_elements[elem] = true
					for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var adj: Vector2i = p + dir
						if in_bounds(adj) and g[adj.y][adj.x] != null and g[adj.y][adj.x]["element"] == GameData.Element.GARBAGE:
							to_clear[adj] = true

	var purged := false
	if not purge_elements.is_empty():
		purged = true
		for y in range(GameData.GRID_HEIGHT):
			for x in range(GameData.GRID_WIDTH):
				if g[y][x] != null and purge_elements.has(g[y][x]["element"]):
					to_clear[Vector2i(x, y)] = true

	return {
		"to_clear": to_clear,
		"line_count": line_count,
		"resonance_groups": resonance_groups,
		"purged": purged,
	}
