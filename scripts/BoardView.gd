class_name BoardView
extends Control

const CELL_SIZE: float = 52.0
const MARGIN: float = 28.0

var grid_width: int = GameData.GRID_SIZE
var grid_height: int = GameData.GRID_SIZE
var cell_size: float = CELL_SIZE
var margin: float = MARGIN
var show_gravity_indicator: bool = true

var grid: Array = []
var active_cells: Array = []  # Array of { "pos": Vector2i, "element": int, "catalyst": bool }
var ghost_cells: Array = []   # Array of { "pos": Vector2i, "element": int, "catalyst": bool }
var gravity_dir: int = GameData.GravityDir.DOWN

var _particles: Array = []
var _popups: Array = []
var _shake_time: float = 0.0
var _shake_strength: float = 0.0
var _pulse_time: float = 0.0
var _flash_cells: Dictionary = {}  # Vector2i -> float timer


func _ready() -> void:
	_update_min_size()


func configure_grid(w: int, h: int, p_cell_size: float = CELL_SIZE, p_margin: float = MARGIN, p_show_gravity: bool = true) -> void:
	grid_width = maxi(1, w)
	grid_height = maxi(1, h)
	cell_size = maxf(8.0, p_cell_size)
	margin = maxf(4.0, p_margin)
	show_gravity_indicator = p_show_gravity
	_update_min_size()
	queue_redraw()


func _update_min_size() -> void:
	custom_minimum_size = Vector2(
		float(grid_width) * cell_size + margin * 2.0,
		float(grid_height) * cell_size + margin * 2.0
	)


func _process(delta: float) -> void:
	_pulse_time += delta * 4.5
	var needs_redraw := true

	if _shake_time > 0.0:
		_shake_time = maxf(0.0, _shake_time - delta)

	for key in _flash_cells.keys():
		_flash_cells[key] -= delta
		if _flash_cells[key] <= 0.0:
			_flash_cells.erase(key)

	for i in range(_particles.size() - 1, -1, -1):
		var p: Dictionary = _particles[i]
		p["life"] -= delta
		if p["life"] <= 0.0:
			_particles.remove_at(i)
		else:
			p["pos"] += p["vel"] * delta
			p["vel"] *= 0.94

	for i in range(_popups.size() - 1, -1, -1):
		var pop: Dictionary = _popups[i]
		pop["life"] -= delta
		if pop["life"] <= 0.0:
			_popups.remove_at(i)
		else:
			pop["pos"].y -= 36.0 * delta

	if needs_redraw:
		queue_redraw()


func trigger_shake(strength: float = 6.0, duration: float = 0.16) -> void:
	_shake_strength = maxf(_shake_strength, strength)
	_shake_time = maxf(_shake_time, duration)


func spawn_burst(grid_pos: Vector2i, element: int, count: int = 10) -> void:
	var origin := Vector2(margin, margin) + (Vector2(grid_pos) + Vector2(0.5, 0.5)) * cell_size
	var col: Color = GameData.ELEMENT_COLORS.get(element, Color.WHITE)
	for i in range(count):
		var angle := randf() * TAU
		var speed := randf_range(70.0, 220.0)
		_particles.append({
			"pos": origin,
			"vel": Vector2(cos(angle), sin(angle)) * speed,
			"color": col.lightened(0.25),
			"size": randf_range(3.0, 6.5),
			"life": randf_range(0.28, 0.55),
			"max_life": 0.55,
		})
	_flash_cells[grid_pos] = 0.18


func spawn_popup(grid_pos: Vector2, text: String, color: Color = Color.WHITE) -> void:
	var origin := Vector2(margin, margin) + grid_pos * cell_size
	_popups.append({
		"pos": origin,
		"text": text,
		"color": color,
		"life": 0.95,
		"max_life": 0.95,
	})


func _draw() -> void:
	var shake_offset := Vector2.ZERO
	if _shake_time > 0.0:
		shake_offset = Vector2(
			randf_range(-_shake_strength, _shake_strength),
			randf_range(-_shake_strength, _shake_strength)
		) * (_shake_time / 0.16)

	var board_origin := Vector2(margin, margin) + shake_offset
	var board_w := float(grid_width) * cell_size
	var board_h := float(grid_height) * cell_size
	var board_rect := Rect2(board_origin, Vector2(board_w, board_h))

	# Outer frame & subtle background
	draw_rect(board_rect.grow(5.0), Color(0.08, 0.10, 0.16, 0.95), true)
	draw_rect(board_rect, Color(0.045, 0.055, 0.095, 1.0), true)

	# Grid lines
	for x in range(grid_width + 1):
		var ox := float(x) * cell_size
		draw_line(
			board_origin + Vector2(ox, 0.0),
			board_origin + Vector2(ox, board_h),
			Color(0.14, 0.17, 0.26, 0.65),
			1.0
		)
	for y in range(grid_height + 1):
		var oy := float(y) * cell_size
		draw_line(
			board_origin + Vector2(0.0, oy),
			board_origin + Vector2(board_w, oy),
			Color(0.14, 0.17, 0.26, 0.65),
			1.0
		)

	# Danger line near top on tall boards
	if grid_height >= 16:
		var danger_y := 4.0 * cell_size
		draw_line(
			board_origin + Vector2(0.0, danger_y),
			board_origin + Vector2(board_w, danger_y),
			Color(1.0, 0.35, 0.35, 0.28),
			1.5
		)

	# Gravity floor indicator bar + chevrons
	if show_gravity_indicator:
		_draw_gravity_indicator(board_origin, board_w, board_h)

	# Ghost piece
	var gpad := maxf(2.0, cell_size * 0.08)
	for cell in ghost_cells:
		var pos: Vector2i = cell["pos"]
		var elem: int = cell["element"]
		if _in_bounds(pos):
			var r := Rect2(board_origin + Vector2(pos) * cell_size + Vector2(gpad, gpad), Vector2(cell_size - gpad * 2.0, cell_size - gpad * 2.0))
			var col: Color = GameData.ELEMENT_COLORS.get(elem, Color.WHITE)
			draw_rect(r, Color(col.r, col.g, col.b, 0.13), true)
			draw_rect(r, Color(col.r, col.g, col.b, 0.55), false, 1.5)

	# Settled blocks
	if grid.size() == grid_height:
		for y in range(grid_height):
			var row: Array = grid[y]
			if row.size() != grid_width:
				continue
			for x in range(grid_width):
				var cell = row[x]
				if cell != null:
					_draw_block(board_origin, Vector2i(x, y), cell["element"], cell["catalyst"], false)

	# Active falling piece
	for cell in active_cells:
		var pos: Vector2i = cell["pos"]
		if _in_bounds(pos):
			_draw_block(board_origin, pos, cell["element"], cell["catalyst"], true)

	# Flash overlays
	for pos in _flash_cells.keys():
		var t: float = clampf(_flash_cells[pos] / 0.18, 0.0, 1.0)
		var r := Rect2(board_origin + Vector2(pos) * cell_size, Vector2(cell_size, cell_size))
		draw_rect(r, Color(1.0, 1.0, 1.0, t * 0.65), true)

	# Particles
	for p in _particles:
		var alpha: float = clampf(p["life"] / p["max_life"], 0.0, 1.0)
		var c: Color = p["color"]
		c.a = alpha
		draw_circle(p["pos"] + shake_offset, p["size"] * alpha, c)

	# Floating popups
	var font := ThemeDB.fallback_font
	for pop in _popups:
		var alpha: float = clampf(pop["life"] / pop["max_life"], 0.0, 1.0)
		var c: Color = pop["color"]
		c.a = alpha
		draw_string(font, pop["pos"] + shake_offset, pop["text"], HORIZONTAL_ALIGNMENT_CENTER, -1, 18, c)

	# Crisp outer border
	draw_rect(board_rect, Color(0.32, 0.40, 0.62, 0.9), false, 2.0)


func _draw_block(board_origin: Vector2, pos: Vector2i, elem: int, is_catalyst: bool, is_active: bool) -> void:
	var scale_k := cell_size / CELL_SIZE
	var pad := maxf(1.5, 3.0 * scale_k)
	var rect := Rect2(
		board_origin + Vector2(pos) * cell_size + Vector2(pad, pad),
		Vector2(cell_size - pad * 2.0, cell_size - pad * 2.0)
	)
	var base_col: Color = GameData.ELEMENT_COLORS.get(elem, Color.WHITE)
	var border_col: Color = GameData.ELEMENT_BORDER_COLORS.get(elem, Color.WHITE)

	if is_active:
		base_col = base_col.lightened(0.12)

	draw_rect(rect, base_col, true)
	draw_rect(rect.grow(-maxf(2.0, 4.0 * scale_k)), base_col.darkened(0.22), true)
	draw_rect(rect, border_col, false, maxf(1.2, 2.0 * scale_k))

	var center := rect.get_center()
	_draw_element_glyph(center, elem, border_col, scale_k)

	if is_catalyst:
		var pulse := 0.75 + 0.25 * sin(_pulse_time * 1.5)
		var star_r := 11.0 * scale_k * pulse
		var pts := PackedVector2Array([
			center + Vector2(0, -star_r),
			center + Vector2(star_r * 0.32, -star_r * 0.32),
			center + Vector2(star_r, 0),
			center + Vector2(star_r * 0.32, star_r * 0.32),
			center + Vector2(0, star_r),
			center + Vector2(-star_r * 0.32, star_r * 0.32),
			center + Vector2(-star_r, 0),
			center + Vector2(-star_r * 0.32, -star_r * 0.32),
		])
		draw_colored_polygon(pts, Color(1.0, 1.0, 1.0, 0.95))


func _draw_element_glyph(center: Vector2, elem: int, col: Color, scale_k: float = 1.0) -> void:
	var gcol := Color(col.r, col.g, col.b, 0.85)
	var lw := maxf(1.2, 2.0 * scale_k)
	match elem:
		GameData.Element.SOLAR:
			var r := 7.5 * scale_k
			var pts := PackedVector2Array([
				center + Vector2(0, -r),
				center + Vector2(r, 0),
				center + Vector2(0, r),
				center + Vector2(-r, 0),
			])
			draw_polyline(pts + PackedVector2Array([pts[0]]), gcol, lw)
		GameData.Element.FROST:
			var r := 7.0 * scale_k
			draw_line(center + Vector2(-r, 0), center + Vector2(r, 0), gcol, lw)
			draw_line(center + Vector2(0, -r), center + Vector2(0, r), gcol, lw)
			draw_circle(center, maxf(1.3, 2.5 * scale_k), gcol)
		GameData.Element.PULSE:
			draw_arc(center, 7.0 * scale_k, 0.0, TAU, 18, gcol, lw)
			draw_circle(center, maxf(1.3, 2.5 * scale_k), gcol)
		GameData.Element.VERDANT:
			var r := 7.0 * scale_k
			var pts := PackedVector2Array([
				center + Vector2(0, -r),
				center + Vector2(r, r * 0.75),
				center + Vector2(-r, r * 0.75),
			])
			draw_polyline(pts + PackedVector2Array([pts[0]]), gcol, lw)


func _draw_gravity_indicator(board_origin: Vector2, board_w: float, board_h: float) -> void:
	var glow := 0.65 + 0.35 * sin(_pulse_time)
	var bar_col := Color(0.45, 0.85, 1.0, 0.85 * glow)
	var mid := board_origin + Vector2(board_w * 0.5, board_h * 0.5)

	match gravity_dir:
		GameData.GravityDir.DOWN:
			draw_line(board_origin + Vector2(0, board_h + 4), board_origin + Vector2(board_w, board_h + 4), bar_col, 4.0)
			_draw_arrow(Vector2(mid.x, board_origin.y + board_h + 15.0), Vector2.DOWN, bar_col)
		GameData.GravityDir.LEFT:
			draw_line(board_origin + Vector2(-4, 0), board_origin + Vector2(-4, board_h), bar_col, 4.0)
			_draw_arrow(Vector2(board_origin.x - 15.0, mid.y), Vector2.LEFT, bar_col)
		GameData.GravityDir.UP:
			draw_line(board_origin + Vector2(0, -4), board_origin + Vector2(board_w, -4), bar_col, 4.0)
			_draw_arrow(Vector2(mid.x, board_origin.y - 15.0), Vector2.UP, bar_col)
		GameData.GravityDir.RIGHT:
			draw_line(board_origin + Vector2(board_w + 4, 0), board_origin + Vector2(board_w + 4, board_h), bar_col, 4.0)
			_draw_arrow(Vector2(board_origin.x + board_w + 15.0, mid.y), Vector2.RIGHT, bar_col)


func _draw_arrow(tip_center: Vector2, dir: Vector2, col: Color) -> void:
	var perp := Vector2(-dir.y, dir.x)
	var pts := PackedVector2Array([
		tip_center + dir * 7.0,
		tip_center - dir * 5.0 + perp * 9.0,
		tip_center - dir * 5.0 - perp * 9.0,
	])
	draw_colored_polygon(pts, col)


func _in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.x < grid_width and p.y >= 0 and p.y < grid_height
