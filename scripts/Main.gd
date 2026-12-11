extends Control

const BASE_FALL_INTERVAL: float = 0.72
const MIN_FALL_INTERVAL: float = 0.16

@onready var audio: AudioSynth = $AudioSynth

var board_view: BoardView
var next_preview: PiecePreview
var hold_preview: PiecePreview

var score_label: Label
var high_score_label: Label
var level_label: Label
var chain_label: Label
var gravity_label: Label
var shift_label: Label
var nova_bar: ProgressBar
var nova_status_label: Label
var overlay_panel: PanelContainer
var overlay_title: Label
var overlay_subtitle: Label
var mute_button: Button

var grid: Array = []
var active_piece: Dictionary = {}
var next_piece: Dictionary = {}
var hold_piece: Dictionary = {}
var can_hold: bool = true
var can_shift_gravity: bool = true
# Auto gravity challenge: a random 90-270 degree shift every few locked pieces.
const SHIFT_INTERVAL: int = 4          # lock pieces between automatic gravity shifts
var pieces_until_shift: int = SHIFT_INTERVAL
var shift_warning_active: bool = false
var shift_warning_timer: float = 0.0
var pending_shift_delta: int = 1

var gravity_dir: int = GameData.GravityDir.DOWN
var piece_counter: int = 0
var score: int = 0
var high_score: int = 0
var level: int = 1
var total_clears: int = 0
var best_chain: int = 0
var prism_charge: int = 0

var fall_timer: float = 0.0
var is_paused: bool = false
var is_game_over: bool = false


func _ready() -> void:
	randomize()
	_build_ui()
	_start_new_game()


func _process(delta: float) -> void:
	if is_paused or is_game_over or active_piece.is_empty():
		return

	# Automatic gravity-shift challenge countdown
	if shift_warning_active:
		shift_warning_timer -= delta
		if shift_warning_timer <= 0.0:
			shift_warning_active = false
			_apply_gravity_shift(pending_shift_delta)
		return

	fall_timer += delta
	var interval := maxf(MIN_FALL_INTERVAL, BASE_FALL_INTERVAL - float(level - 1) * 0.045)
	if fall_timer >= interval:
		fall_timer = 0.0
		_step_gravity()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed:
		return

	var code := key_event.keycode
	var is_repeat := key_event.echo

	if code == KEY_M and not is_repeat:
		_toggle_mute()
		return

	if code == KEY_R and not is_repeat:
		_start_new_game()
		return

	if (code == KEY_P or code == KEY_ESCAPE) and not is_repeat:
		if not is_game_over:
			_toggle_pause()
		return

	if is_game_over:
		if (code == KEY_ENTER or code == KEY_SPACE) and not is_repeat:
			_start_new_game()
		return

	if is_paused:
		return

	# Gravity shift is now automatic (a random challenge), no manual Q/E.

	# Piece rotation
	if code == KEY_Z or code == KEY_J:
		if not is_repeat:
			_rotate_active_piece(-1)
		return
	if code == KEY_X or code == KEY_K:
		if not is_repeat:
			_rotate_active_piece(1)
		return

	# Hold & Prism Nova
	if (code == KEY_C or code == KEY_SHIFT) and not is_repeat:
		_hold_active_piece()
		return
	if code == KEY_F and not is_repeat:
		_activate_prism_nova()
		return

	# Hard drop
	# Hard drop: Space and Down arrow both slam the piece along gravity
	if (code == KEY_SPACE or code == KEY_DOWN) and not is_repeat:
		_hard_drop()
		return

	# Directional movement & soft drop (screen-relative)
	var dir_vec := Vector2i.ZERO
	if code == KEY_LEFT or code == KEY_A:
		dir_vec = Vector2i(-1, 0)
	elif code == KEY_RIGHT or code == KEY_D:
		dir_vec = Vector2i(1, 0)
	elif code == KEY_UP or code == KEY_W:
		dir_vec = Vector2i(0, -1)
	elif code == KEY_S:
		dir_vec = Vector2i(0, 1)  # S keeps soft drop; Down is hard drop now

	if dir_vec != Vector2i.ZERO:
		var gvec := GameData.gravity_vector(gravity_dir)
		if dir_vec == gvec:
			_step_gravity(true)
			fall_timer = 0.0
		elif dir_vec == -gvec:
			# Pressing opposite gravity rotates CW when DOWN, or ignored otherwise
			if gravity_dir == GameData.GravityDir.DOWN and not is_repeat:
				_rotate_active_piece(1)
		else:
			_try_move_active(dir_vec)


func _start_new_game() -> void:
	grid.clear()
	for y in range(GameData.GRID_SIZE):
		var row: Array = []
		row.resize(GameData.GRID_SIZE)
		grid.append(row)

	gravity_dir = GameData.GravityDir.DOWN
	piece_counter = 0
	score = 0
	level = 1
	total_clears = 0
	best_chain = 0
	prism_charge = 0
	can_hold = true
	can_shift_gravity = true
	pieces_until_shift = SHIFT_INTERVAL
	shift_warning_active = false
	shift_warning_timer = 0.0
	is_paused = false
	is_game_over = false
	fall_timer = 0.0
	hold_piece = {}
	hold_preview.set_piece({})

	next_piece = _generate_piece()
	_spawn_next_piece()
	overlay_panel.visible = false
	_sync_views()


func _generate_piece() -> Dictionary:
	piece_counter += 1
	var shape_def: Dictionary = GameData.SHAPES[randi() % GameData.SHAPES.size()]
	var raw_cells: Array = shape_def["cells"]

	var elems := [
		GameData.Element.SOLAR,
		GameData.Element.FROST,
		GameData.Element.PULSE,
		GameData.Element.VERDANT,
	]
	elems.shuffle()
	var primary: int = elems[0]
	var secondary: int = elems[1]

	var has_catalyst := (piece_counter % 5 == 0)
	var cat_index := randi() % raw_cells.size() if has_catalyst else -1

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


func _spawn_next_piece() -> void:
	active_piece = next_piece
	next_piece = _generate_piece()
	next_preview.set_piece(next_piece)
	can_hold = true
	can_shift_gravity = true
	_place_piece_at_spawn(active_piece)

	if not _is_piece_valid(active_piece, active_piece["pos"]):
		_trigger_game_over()
		return

	_sync_views()


func _place_piece_at_spawn(piece: Dictionary) -> void:
	var cells: Array = piece["cells"]
	var min_x := 999
	var max_x := -999
	var min_y := 999
	var max_y := -999
	for c in cells:
		var o: Vector2i = c["offset"]
		min_x = mini(min_x, o.x)
		max_x = maxi(max_x, o.x)
		min_y = mini(min_y, o.y)
		max_y = maxi(max_y, o.y)

	var center_idx := int(GameData.GRID_SIZE / 2) - 1
	match gravity_dir:
		GameData.GravityDir.DOWN:
			piece["pos"] = Vector2i(center_idx, -min_y)
		GameData.GravityDir.UP:
			piece["pos"] = Vector2i(center_idx, GameData.GRID_SIZE - 1 - max_y)
		GameData.GravityDir.LEFT:
			piece["pos"] = Vector2i(GameData.GRID_SIZE - 1 - max_x, center_idx)
		GameData.GravityDir.RIGHT:
			piece["pos"] = Vector2i(-min_x, center_idx)


func _try_move_active(delta: Vector2i) -> bool:
	var target: Vector2i = active_piece["pos"] + delta
	if _is_piece_valid(active_piece, target):
		active_piece["pos"] = target
		audio.play_sfx("move")
		_sync_views()
		return true
	return false


func _rotate_active_piece(dir: int) -> void:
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
		if _is_piece_valid(candidate, test_pos):
			candidate["pos"] = test_pos
			active_piece = candidate
			audio.play_sfx("rotate")
			_sync_views()
			return


func _step_gravity(is_soft_drop: bool = false) -> void:
	var gvec := GameData.gravity_vector(gravity_dir)
	var target: Vector2i = active_piece["pos"] + gvec
	if _is_piece_valid(active_piece, target):
		active_piece["pos"] = target
		if is_soft_drop:
			score += 1
		_sync_views()
	else:
		_lock_active_piece()


func _hard_drop() -> void:
	var gvec := GameData.gravity_vector(gravity_dir)
	var steps := 0
	while _is_piece_valid(active_piece, active_piece["pos"] + gvec):
		active_piece["pos"] += gvec
		steps += 1
	score += steps * 2
	board_view.trigger_shake(4.5, 0.10)
	_lock_active_piece()


func _lock_active_piece() -> void:
	for c in active_piece["cells"]:
		var p: Vector2i = active_piece["pos"] + c["offset"]
		if _in_bounds(p):
			grid[p.y][p.x] = {
				"element": c["element"],
				"catalyst": c["catalyst"],
			}
	audio.play_sfx("lock")
	_cascade_settled_blocks()
	_resolve_board_reactions()
	_schedule_gravity_challenge()
	_spawn_next_piece()


func _hold_active_piece() -> void:
	if not can_hold:
		return
	can_hold = false
	var current_copy := {
		"name": active_piece["name"],
		"cells": active_piece["cells"].duplicate(true),
		"pos": Vector2i.ZERO,
	}
	if hold_piece.is_empty():
		hold_piece = current_copy
		hold_preview.set_piece(hold_piece)
		_spawn_next_piece()
		can_hold = false
	else:
		var swap := hold_piece
		hold_piece = current_copy
		hold_preview.set_piece(hold_piece)
		active_piece = swap
		_place_piece_at_spawn(active_piece)
		if not _is_piece_valid(active_piece, active_piece["pos"]):
			_trigger_game_over()
			return
		_sync_views()
	audio.play_sfx("rotate")


func _schedule_gravity_challenge() -> void:
	pieces_until_shift -= 1
	if pieces_until_shift <= 0 and not shift_warning_active:
		# Random challenge: shift 1..3 steps (90/180/270 degrees), never zero.
		pending_shift_delta = randi_range(1, 3)
		shift_warning_active = true
		shift_warning_timer = 2.0
		board_view.trigger_shake(4.0, 0.12)
		board_view.spawn_popup(Vector2(5.0, 4.0), "! GRAVITY SHIFT !", Color(1.0, 0.45, 0.35))
		audio.play_sfx("gravity")


func _apply_gravity_shift(delta_dir: int) -> void:
	gravity_dir = posmod(gravity_dir + delta_dir, 4)
	pieces_until_shift = SHIFT_INTERVAL
	audio.play_sfx("gravity")
	board_view.trigger_shake(6.0, 0.16)
	board_view.spawn_popup(Vector2(5.0, 5.0), "GRAVITY: " + GameData.GRAVITY_NAMES[gravity_dir], Color(0.55, 0.90, 1.0))
	_cascade_settled_blocks()
	_resolve_board_reactions()
	# Keep the active piece valid after the field flips.
	if not _is_piece_valid(active_piece, active_piece["pos"]):
		var opposite := -GameData.gravity_vector(gravity_dir)
		var nudged := false
		for step in range(1, GameData.GRID_SIZE):
			var test_pos: Vector2i = active_piece["pos"] + opposite * step
			if _is_piece_valid(active_piece, test_pos):
				active_piece["pos"] = test_pos
				nudged = true
				break
		if not nudged:
			_place_piece_at_spawn(active_piece)
			if not _is_piece_valid(active_piece, active_piece["pos"]):
				_trigger_game_over()
				return
	_sync_views()


func _cascade_settled_blocks() -> void:
	var gvec := GameData.gravity_vector(gravity_dir)
	var moved := true
	while moved:
		moved = false
		var y_range := range(GameData.GRID_SIZE - 1, -1, -1) if gvec.y > 0 else range(GameData.GRID_SIZE)
		var x_range := range(GameData.GRID_SIZE - 1, -1, -1) if gvec.x > 0 else range(GameData.GRID_SIZE)
		for y in y_range:
			for x in x_range:
				if grid[y][x] == null:
					continue
				var nx: int = x + gvec.x
				var ny: int = y + gvec.y
				if nx >= 0 and nx < GameData.GRID_SIZE and ny >= 0 and ny < GameData.GRID_SIZE:
					if grid[ny][nx] == null:
						grid[ny][nx] = grid[y][x]
						grid[y][x] = null
						moved = true


func _resolve_board_reactions() -> void:
	var chain_depth := 0
	while true:
		var to_clear: Dictionary = {}  # Vector2i -> true
		var purge_elements: Dictionary = {}  # int -> true
		var line_count := 0
		var resonance_groups := 0

		# 1. Polarity Line Clear (rows when vertical gravity, cols when horizontal gravity)
		var check_rows := (gravity_dir == GameData.GravityDir.DOWN or gravity_dir == GameData.GravityDir.UP)
		if check_rows:
			for y in range(GameData.GRID_SIZE):
				var full := true
				for x in range(GameData.GRID_SIZE):
					if grid[y][x] == null:
						full = false
						break
				if full:
					line_count += 1
					for x in range(GameData.GRID_SIZE):
						to_clear[Vector2i(x, y)] = true
						if grid[y][x]["catalyst"]:
							purge_elements[grid[y][x]["element"]] = true
		else:
			for x in range(GameData.GRID_SIZE):
				var full := true
				for y in range(GameData.GRID_SIZE):
					if grid[y][x] == null:
						full = false
						break
				if full:
					line_count += 1
					for y in range(GameData.GRID_SIZE):
						to_clear[Vector2i(x, y)] = true
						if grid[y][x]["catalyst"]:
							purge_elements[grid[y][x]["element"]] = true

		# 2. 4+ Elemental Resonance Clusters (orthogonal BFS)
		var visited: Dictionary = {}
		for y in range(GameData.GRID_SIZE):
			for x in range(GameData.GRID_SIZE):
				var start := Vector2i(x, y)
				if grid[y][x] == null or visited.has(start):
					continue
				var elem: int = grid[y][x]["element"]
				var group: Array[Vector2i] = []
				var queue: Array[Vector2i] = [start]
				visited[start] = true
				while not queue.is_empty():
					var cur: Vector2i = queue.pop_front()
					group.append(cur)
					for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nxt: Vector2i = cur + dir
						if _in_bounds(nxt) and not visited.has(nxt) and grid[nxt.y][nxt.x] != null:
							if grid[nxt.y][nxt.x]["element"] == elem:
								visited[nxt] = true
								queue.append(nxt)
				if group.size() >= GameData.RESONANCE_MIN_GROUP:
					resonance_groups += 1
					for p in group:
						to_clear[p] = true
						if grid[p.y][p.x]["catalyst"]:
							purge_elements[elem] = true

		# 3. Prism Catalyst Elemental Purge
		if not purge_elements.is_empty():
			for y in range(GameData.GRID_SIZE):
				for x in range(GameData.GRID_SIZE):
					if grid[y][x] != null and purge_elements.has(grid[y][x]["element"]):
						to_clear[Vector2i(x, y)] = true
			board_view.spawn_popup(Vector2(5.0, 3.5), "PRISM PURGE!", Color(1.0, 0.95, 0.45))

		if to_clear.is_empty():
			break

		chain_depth += 1
		best_chain = maxi(best_chain, chain_depth)
		var cleared_count := to_clear.size()
		total_clears += cleared_count

		var sum_pos := Vector2.ZERO
		for p in to_clear.keys():
			var cell = grid[p.y][p.x]
			if cell != null:
				board_view.spawn_burst(p, cell["element"], 8)
				grid[p.y][p.x] = null
			sum_pos += Vector2(p)

		var pts := (cleared_count * 25 + line_count * 120 + resonance_groups * 60) * chain_depth * level
		score += pts
		high_score = maxi(high_score, score)
		prism_charge = mini(GameData.MAX_PRISM_CHARGE, prism_charge + cleared_count * 3 + chain_depth * 8)
		level = 1 + int(total_clears / 28)

		var avg_pos := sum_pos / float(maxi(cleared_count, 1))
		if chain_depth > 1:
			board_view.spawn_popup(avg_pos, "CHAIN x%d! +%d" % [chain_depth, pts], Color(1.0, 0.85, 0.35))
		elif line_count > 0:
			board_view.spawn_popup(avg_pos, "LINE CLEAR! +%d" % pts, Color(0.55, 0.95, 1.0))
		else:
			board_view.spawn_popup(avg_pos, "RESONANCE! +%d" % pts, Color(0.95, 0.65, 1.0))

		if line_count > 0 and chain_depth == 1:
			audio.play_sfx("line")
		else:
			audio.play_combo(chain_depth)

		board_view.trigger_shake(6.0 + float(chain_depth) * 1.5, 0.16)
		_cascade_settled_blocks()

	_sync_views()


func _activate_prism_nova() -> void:
	if prism_charge < GameData.MAX_PRISM_CHARGE:
		return

	# Find the most abundant element on the board
	var counts: Dictionary = {}
	for y in range(GameData.GRID_SIZE):
		for x in range(GameData.GRID_SIZE):
			var c = grid[y][x]
			if c != null:
				var e: int = c["element"]
				counts[e] = counts.get(e, 0) + 1

	if counts.is_empty():
		return

	var target_elem := GameData.Element.SOLAR
	var max_count := -1
	for e in counts.keys():
		if counts[e] > max_count:
			max_count = counts[e]
			target_elem = e

	prism_charge = 0
	var removed := 0
	for y in range(GameData.GRID_SIZE):
		for x in range(GameData.GRID_SIZE):
			if grid[y][x] != null and grid[y][x]["element"] == target_elem:
				board_view.spawn_burst(Vector2i(x, y), target_elem, 12)
				grid[y][x] = null
				removed += 1

	var bonus := removed * 60 * level
	score += bonus
	high_score = maxi(high_score, score)
	audio.play_sfx("nova")
	board_view.trigger_shake(10.0, 0.25)
	board_view.spawn_popup(Vector2(5.0, 4.5), "PRISM NOVA! +%d" % bonus, Color(1.0, 1.0, 0.6))

	_cascade_settled_blocks()
	_resolve_board_reactions()
	_sync_views()


func _is_piece_valid(piece: Dictionary, origin: Vector2i) -> bool:
	for c in piece["cells"]:
		var p: Vector2i = origin + c["offset"]
		if not _in_bounds(p):
			return false
		if grid[p.y][p.x] != null:
			return false
	return true


func _compute_ghost_cells() -> Array:
	if active_piece.is_empty():
		return []
	var gvec := GameData.gravity_vector(gravity_dir)
	var test_pos: Vector2i = active_piece["pos"]
	while _is_piece_valid(active_piece, test_pos + gvec):
		test_pos += gvec
	var result: Array = []
	for c in active_piece["cells"]:
		result.append({
			"pos": test_pos + c["offset"],
			"element": c["element"],
			"catalyst": c["catalyst"],
		})
	return result


func _sync_views() -> void:
	board_view.grid = grid
	board_view.gravity_dir = gravity_dir

	var act: Array = []
	if not active_piece.is_empty() and not is_game_over:
		for c in active_piece["cells"]:
			act.append({
				"pos": active_piece["pos"] + c["offset"],
				"element": c["element"],
				"catalyst": c["catalyst"],
			})
	board_view.active_cells = act
	board_view.ghost_cells = [] if is_game_over else _compute_ghost_cells()
	board_view.queue_redraw()

	score_label.text = str(score)
	high_score_label.text = str(high_score)
	level_label.text = str(level)
	chain_label.text = "x%d" % best_chain
	gravity_label.text = GameData.GRAVITY_NAMES[gravity_dir]
	if shift_warning_active:
		shift_label.text = "! SHIFT INCOMING !"
		shift_label.modulate = Color(1.0, 0.4, 0.35)
	else:
		shift_label.text = "NEXT SHIFT IN %d PIECES" % maxi(pieces_until_shift, 0)
		shift_label.modulate = Color(0.95, 0.75, 0.35)

	nova_bar.value = prism_charge
	if prism_charge >= GameData.MAX_PRISM_CHARGE:
		nova_status_label.text = "READY! PRESS [F]"
		nova_status_label.modulate = Color(1.0, 0.92, 0.42)
	else:
		nova_status_label.text = "%d%%" % prism_charge
		nova_status_label.modulate = Color(0.75, 0.82, 0.95)


func _toggle_pause() -> void:
	is_paused = not is_paused
	overlay_panel.visible = is_paused
	overlay_title.text = "PAUSED"
	overlay_subtitle.text = "Press [P] or [Esc] to resume\nPress [R] to restart"


func _trigger_game_over() -> void:
	is_game_over = true
	audio.play_sfx("gameover")
	overlay_panel.visible = true
	overlay_title.text = "GAME OVER"
	overlay_subtitle.text = "Score: %d  |  Best Chain: x%d\nPress [Enter] or [R] to play again" % [score, best_chain]
	_sync_views()


func _toggle_mute() -> void:
	audio.muted = not audio.muted
	audio.set_music_muted(audio.muted)
	mute_button.text = "SFX: OFF [M]" if audio.muted else "SFX: ON [M]"


func _in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.x < GameData.GRID_SIZE and p.y >= 0 and p.y < GameData.GRID_SIZE


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.065, 0.105, 1.0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_theme_constant_override("separation", 28)
	margin.add_child(hbox)

	# Left Column: Hold, Gravity Status, Controls
	var left_col := VBoxContainer.new()
	left_col.custom_minimum_size = Vector2(210, 0)
	left_col.add_theme_constant_override("separation", 14)
	hbox.add_child(left_col)

	var title := Label.new()
	title.text = "PRISM SHIFT"
	title.add_theme_font_size_override("font_size", 26)
	title.modulate = Color(0.55, 0.88, 1.0)
	left_col.add_child(title)

	var sub := Label.new()
	sub.text = "4-Way Gravity & Resonance"
	sub.add_theme_font_size_override("font_size", 13)
	sub.modulate = Color(0.65, 0.72, 0.88)
	left_col.add_child(sub)

	left_col.add_child(_make_section_label("HOLD [C / Shift]"))
	hold_preview = PiecePreview.new()
	left_col.add_child(hold_preview)

	left_col.add_child(_make_section_label("GRAVITY FIELD"))
	gravity_label = Label.new()
	gravity_label.add_theme_font_size_override("font_size", 20)
	gravity_label.modulate = Color(0.45, 0.88, 1.0)
	left_col.add_child(gravity_label)

	shift_label = Label.new()
	shift_label.add_theme_font_size_override("font_size", 13)
	left_col.add_child(shift_label)

	var controls := Label.new()
	controls.text = "CONTROLS\nArrows/WASD : Move & Drop\nZ / X : Rotate Piece\nAUTO : Gravity shifts randomly\nSpace : Hard Drop\nC / Shift : Hold\nF : Prism Nova (100%)\nP : Pause  |  R : Restart"
	controls.add_theme_font_size_override("font_size", 13)
	controls.modulate = Color(0.72, 0.78, 0.90)
	left_col.add_child(controls)

	mute_button = Button.new()
	mute_button.text = "SFX: ON [M]"
	mute_button.pressed.connect(_toggle_mute)
	left_col.add_child(mute_button)

	# Center Column: 10x10 Arena
	var board_wrap := CenterContainer.new()
	hbox.add_child(board_wrap)

	board_view = BoardView.new()
	board_wrap.add_child(board_view)

	# Right Column: Next, Score, Level, Best Chain, Prism Nova
	var right_col := VBoxContainer.new()
	right_col.custom_minimum_size = Vector2(210, 0)
	right_col.add_theme_constant_override("separation", 12)
	hbox.add_child(right_col)

	right_col.add_child(_make_section_label("NEXT PIECE"))
	next_preview = PiecePreview.new()
	right_col.add_child(next_preview)

	right_col.add_child(_make_section_label("SCORE"))
	score_label = _make_value_label("0")
	right_col.add_child(score_label)

	right_col.add_child(_make_section_label("HIGH SCORE"))
	high_score_label = _make_value_label("0")
	right_col.add_child(high_score_label)

	right_col.add_child(_make_section_label("LEVEL"))
	level_label = _make_value_label("1")
	right_col.add_child(level_label)

	right_col.add_child(_make_section_label("BEST CHAIN"))
	chain_label = _make_value_label("x0")
	right_col.add_child(chain_label)

	right_col.add_child(_make_section_label("PRISM NOVA"))
	nova_bar = ProgressBar.new()
	nova_bar.max_value = GameData.MAX_PRISM_CHARGE
	nova_bar.value = 0
	nova_bar.show_percentage = false
	nova_bar.custom_minimum_size = Vector2(0, 18)
	right_col.add_child(nova_bar)

	nova_status_label = Label.new()
	nova_status_label.text = "0%"
	nova_status_label.add_theme_font_size_override("font_size", 14)
	right_col.add_child(nova_status_label)

	var rules_tip := Label.new()
	rules_tip.text = "TIP: Match 4+ same-color\nblocks or fill a line.\n★ Catalyst purges all\nblocks of its color!"
	rules_tip.add_theme_font_size_override("font_size", 13)
	rules_tip.modulate = Color(0.76, 0.82, 0.94)
	right_col.add_child(rules_tip)

	# Pause / Game Over Overlay
	overlay_panel = PanelContainer.new()
	overlay_panel.visible = false
	overlay_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	overlay_panel.custom_minimum_size = Vector2(360, 170)
	add_child(overlay_panel)

	var ov_box := VBoxContainer.new()
	ov_box.alignment = BoxContainer.ALIGNMENT_CENTER
	ov_box.add_theme_constant_override("separation", 12)
	overlay_panel.add_child(ov_box)

	overlay_title = Label.new()
	overlay_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	overlay_title.add_theme_font_size_override("font_size", 32)
	ov_box.add_child(overlay_title)

	overlay_subtitle = Label.new()
	overlay_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	overlay_subtitle.add_theme_font_size_override("font_size", 15)
	ov_box.add_child(overlay_subtitle)


func _make_section_label(text_val: String) -> Label:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.modulate = Color(0.58, 0.66, 0.82)
	return lbl


func _make_value_label(text_val: String) -> Label:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.add_theme_font_size_override("font_size", 24)
	lbl.modulate = Color(0.95, 0.97, 1.0)
	return lbl
