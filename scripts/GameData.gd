class_name GameData
extends RefCounted

const GRID_SIZE: int = 10
const GRID_WIDTH: int = 10
const GRID_HEIGHT: int = 20
const RESONANCE_MIN_GROUP: int = 4
const MAX_PRISM_CHARGE: int = 100

enum Element {
	NONE = 0,
	SOLAR = 1,
	FROST = 2,
	PULSE = 3,
	VERDANT = 4,
	GARBAGE = 5,
	BEDROCK = 6,
}

enum GravityDir {
	DOWN = 0,
	LEFT = 1,
	UP = 2,
	RIGHT = 3,
}

const GRAVITY_VECTORS: Array[Vector2i] = [
	Vector2i(0, 1),   # DOWN
	Vector2i(-1, 0),  # LEFT
	Vector2i(0, -1),  # UP
	Vector2i(1, 0),   # RIGHT
]

const GRAVITY_NAMES: Array[String] = [
	"DOWN (↓)",
	"LEFT (←)",
	"UP (↑)",
	"RIGHT (→)",
]

const ELEMENT_NAMES: Dictionary = {
	Element.SOLAR: "Solar",
	Element.FROST: "Frost",
	Element.PULSE: "Pulse",
	Element.VERDANT: "Verdant",
	Element.GARBAGE: "Garbage",
	Element.BEDROCK: "Bedrock",
}

const ELEMENT_COLORS: Dictionary = {
	Element.SOLAR: Color(1.0, 0.70, 0.24),
	Element.FROST: Color(0.28, 0.78, 0.98),
	Element.PULSE: Color(0.98, 0.28, 0.56),
	Element.VERDANT: Color(0.28, 0.88, 0.52),
	Element.GARBAGE: Color(0.44, 0.48, 0.56),
	Element.BEDROCK: Color(0.22, 0.23, 0.28),
}

const ELEMENT_BORDER_COLORS: Dictionary = {
	Element.SOLAR: Color(1.0, 0.90, 0.55),
	Element.FROST: Color(0.70, 0.94, 1.0),
	Element.PULSE: Color(1.0, 0.68, 0.82),
	Element.VERDANT: Color(0.68, 1.0, 0.80),
	Element.GARBAGE: Color(0.66, 0.70, 0.78),
	Element.BEDROCK: Color(0.42, 0.44, 0.52),
}

# Chimera polyominoes: each entry defines local Vector2i offsets around (0, 0).
# A single piece carries two distinct elements across its cells to fuel combos.
const SHAPES: Array = [
	{
		"name": "Duo",
		"cells": [Vector2i(0, 0), Vector2i(1, 0)],
	},
	{
		"name": "Tri-I",
		"cells": [Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0)],
	},
	{
		"name": "Tri-L",
		"cells": [Vector2i(0, -1), Vector2i(0, 0), Vector2i(1, 0)],
	},
	{
		"name": "T-Quad",
		"cells": [Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)],
	},
	{
		"name": "L-Quad",
		"cells": [Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, -1)],
	},
	{
		"name": "J-Quad",
		"cells": [Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, -1)],
	},
	{
		"name": "Z-Quad",
		"cells": [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(0, 0), Vector2i(1, 0)],
	},
	{
		"name": "O-Quad",
		"cells": [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)],
	},
	{
		"name": "Prism-Cross",
		"cells": [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)],
	},
]


static func rotate_offset_cw(v: Vector2i) -> Vector2i:
	return Vector2i(-v.y, v.x)


static func rotate_offset_ccw(v: Vector2i) -> Vector2i:
	return Vector2i(v.y, -v.x)


static func gravity_vector(dir: int) -> Vector2i:
	return GRAVITY_VECTORS[posmod(dir, 4)]


static func lateral_axis(dir: int) -> Vector2i:
	# Perpendicular unit vector for left/right steering relative to screen
	match posmod(dir, 4):
		GravityDir.DOWN, GravityDir.UP:
			return Vector2i(1, 0)
		_:
			return Vector2i(0, 1)
