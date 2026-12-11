class_name PiecePreview
extends Control

const CELL_PX: float = 24.0

var piece_data: Dictionary = {}


func _ready() -> void:
	custom_minimum_size = Vector2(130, 100)


func set_piece(data: Dictionary) -> void:
	piece_data = data
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.06, 0.08, 0.13, 0.9), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.24, 0.30, 0.48, 0.8), false, 1.5)

	if piece_data.is_empty():
		return

	var cells: Array = piece_data.get("cells", [])
	if cells.is_empty():
		return

	var min_x := 999
	var max_x := -999
	var min_y := 999
	var max_y := -999
	for c in cells:
		var p: Vector2i = c["offset"]
		min_x = mini(min_x, p.x)
		max_x = maxi(max_x, p.x)
		min_y = mini(min_y, p.y)
		max_y = maxi(max_y, p.y)

	var span := Vector2(float(max_x - min_x + 1), float(max_y - min_y + 1)) * CELL_PX
	var origin := (size - span) * 0.5 - Vector2(float(min_x), float(min_y)) * CELL_PX

	for c in cells:
		var p: Vector2i = c["offset"]
		var elem: int = c["element"]
		var is_cat: bool = c["catalyst"]
		var rect := Rect2(origin + Vector2(p) * CELL_PX + Vector2(2, 2), Vector2(CELL_PX - 4, CELL_PX - 4))
		var base_col: Color = GameData.ELEMENT_COLORS.get(elem, Color.WHITE)
		var border_col: Color = GameData.ELEMENT_BORDER_COLORS.get(elem, Color.WHITE)
		draw_rect(rect, base_col, true)
		draw_rect(rect, border_col, false, 1.5)
		if is_cat:
			draw_circle(rect.get_center(), 4.0, Color.WHITE)
