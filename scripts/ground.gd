extends Node2D
## Draws the arena: asphalt pad, kerbs, a donut circle and some cones.
## Pure _draw calls, so it costs almost nothing in a browser.

const M := DriftCar.METRE
const ARENA := Rect2(0, 0, 160, 100)
const RING := Vector3(110, 50, 13)   # donut circle: centre x, y and radius (m)

var cones: PackedVector2Array = []


func _ready() -> void:
	var c := Vector2(RING.x, RING.y)
	for i in 20:
		var a := TAU * i / 20.0
		cones.append(c + Vector2(cos(a), sin(a)) * RING.z)
	cones.append(c)
	for i in 8:
		cones.append(Vector2(30 + i * 9.0, 72 + (3.0 if i % 2 == 0 else -3.0)))
	queue_redraw()


func _draw() -> void:
	# grass margin is the clear colour; asphalt pad
	draw_rect(Rect2(ARENA.position * M, ARENA.size * M), Color(0.42, 0.43, 0.45))
	# subtle tile grid so speed reads on screen
	var grid := Color(1, 1, 1, 0.045)
	for gx in range(0, int(ARENA.size.x) + 1, 10):
		draw_line(Vector2(gx, 0) * M, Vector2(gx, ARENA.size.y) * M, grid, 2.0)
	for gy in range(0, int(ARENA.size.y) + 1, 10):
		draw_line(Vector2(0, gy) * M, Vector2(ARENA.size.x, gy) * M, grid, 2.0)
	# red/white kerbs round the edge
	var step := 4.0
	var r := ARENA
	var x := 0.0
	var k := 0
	while x < r.size.x:
		var col := Color(0.85, 0.15, 0.15) if k % 2 == 0 else Color(0.95, 0.95, 0.95)
		draw_rect(Rect2(Vector2(x, -1.2) * M, Vector2(step, 1.2) * M), col)
		draw_rect(Rect2(Vector2(x, r.size.y) * M, Vector2(step, 1.2) * M), col)
		x += step
		k += 1
	var y := 0.0
	k = 0
	while y < r.size.y:
		var col := Color(0.85, 0.15, 0.15) if k % 2 == 0 else Color(0.95, 0.95, 0.95)
		draw_rect(Rect2(Vector2(-1.2, y) * M, Vector2(1.2, step) * M), col)
		draw_rect(Rect2(Vector2(r.size.x, y) * M, Vector2(1.2, step) * M), col)
		y += step
		k += 1
	# painted donut circle and start boxes
	draw_arc(Vector2(RING.x, RING.y) * M, RING.z * M, 0, TAU, 96, Color(1, 1, 1, 0.5), 0.25 * M)
	for i in 10:
		var p := Vector2(20 + (i % 5) * 9, 20 + (i / 5) * 8)
		draw_rect(Rect2((p - Vector2(2.6, 1.3)) * M, Vector2(5.2, 2.6) * M), Color(1, 1, 1, 0.35), false, 3.0)
	# cones (with a little shadow)
	for p in cones:
		draw_circle((p + Vector2(0.15, 0.2)) * M, 0.32 * M, Color(0, 0, 0, 0.3))
		draw_circle(p * M, 0.3 * M, Color(1.0, 0.45, 0.05))
		draw_circle(p * M, 0.12 * M, Color(1, 1, 1))
