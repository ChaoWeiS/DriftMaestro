extends Node2D
## Draws the current track: grass, asphalt, white edge lines, red/white kerbs
## on the corners, the chequered start line, grid boxes and the outer barrier.
## Drawn once per track with _draw, so it costs almost nothing in a browser.

const M := DriftCar.METRE
const GRASS := Color(0.2, 0.42, 0.22)
const ASPHALT := Color(0.42, 0.43, 0.45)
const KERB_MIN_CURVE := 1.0 / 70.0    # corners tighter than a 70 m radius get kerbs

var track: Track
var show_grid := true
var walls := 0.0          ## distance from centreline to the walls (0 = none drawn)


## A four-cornered piece as two triangles: never fails, even where the inside
## of a tight corner folds over itself.
func _quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, col: Color) -> void:
	var cols := PackedColorArray([col, col, col])
	draw_primitive(PackedVector2Array([a, b, c]), cols, PackedVector2Array())
	draw_primitive(PackedVector2Array([a, c, d]), cols, PackedVector2Array())


func set_track(t: Track) -> void:
	track = t
	queue_redraw()


func _draw() -> void:
	if track == null or track.sample_count() < 3:
		return
	var b := track.bounds
	draw_rect(Rect2(b.position * M, b.size * M).grow(600 * M), GRASS.darkened(0.12))
	draw_rect(Rect2(b.position * M, b.size * M), GRASS)

	var n := track.sample_count()
	var hw := track.width * 0.5
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	left.resize(n)
	right.resize(n)
	for i in n:
		left[i] = (track.pts[i] + track.normals[i] * hw) * M
		right[i] = (track.pts[i] - track.normals[i] * hw) * M

	# kerbs first (they stick out a little past the asphalt edge)
	for i in n:
		var c := track.curvature[i]
		if absf(c) < KERB_MIN_CURVE:
			continue
		var j := (i + 1) % n
		var col := Color(0.85, 0.13, 0.13) if (i / 2) % 2 == 0 else Color(0.96, 0.96, 0.96)
		for s: float in [1.0, -1.0]:
			var o0: Vector2 = track.normals[i] * s
			var o1: Vector2 = track.normals[j] * s
			_quad((track.pts[i] + o0 * (hw - 0.2)) * M, (track.pts[j] + o1 * (hw - 0.2)) * M,
				(track.pts[j] + o1 * (hw + 1.1)) * M, (track.pts[i] + o0 * (hw + 1.1)) * M, col)

	# asphalt as one strip of quads
	for i in n:
		var j := (i + 1) % n
		_quad(left[i], left[j], right[j], right[i], ASPHALT)

	# white edge lines
	var edge := Color(1, 1, 1, 0.85)
	var lw := 0.25 * M
	left.append(left[0])
	right.append(right[0])
	draw_polyline(left, edge, lw)
	draw_polyline(right, edge, lw)

	# chequered start/finish line
	var start := track.pose_at(0.0)
	var dir := start.x
	var side := Vector2(dir.y, -dir.x)
	var squares := maxi(4, int(track.width))
	var sq := track.width / squares
	for row in 2:
		for k in squares:
			var col := Color.WHITE if (k + row) % 2 == 0 else Color(0.08, 0.08, 0.08)
			var a := start.origin + side * (hw - k * sq) + dir * (row * sq)
			_quad(a * M, (a - side * sq) * M, (a - side * sq + dir * sq) * M, (a + dir * sq) * M, col)

	# grid boxes
	if show_grid:
		for k in 10:
			var slot := track.grid_slot(k)
			var f := slot.x
			var s := Vector2(f.y, -f.x)
			var o := slot.origin
			var box := PackedVector2Array([
				(o + f * 2.6 + s * 1.3) * M, (o + f * 2.6 - s * 1.3) * M,
				(o - f * 2.6 - s * 1.3) * M, (o - f * 2.6 + s * 1.3) * M, (o + f * 2.6 + s * 1.3) * M])
			draw_polyline(box, Color(1, 1, 1, 0.45), 0.15 * M)

	# walls: grey concrete barriers along both sides (kerbs are the red/white ones)
	if walls > 0.0:
		for pass_i in 2:
			var w := (1.5 if pass_i == 0 else 1.0) * M
			var col := Color(0.16, 0.18, 0.2) if pass_i == 0 else Color(0.71, 0.73, 0.76)
			for ws: float in [1.0, -1.0]:
				for i in n:
					var j := (i + 1) % n
					# skip the inside of corners tighter than the wall offset (it would fold over itself)
					if track.curvature[i] * ws * walls > 0.85 or track.curvature[j] * ws * walls > 0.85:
						continue
					var a := (track.pts[i] + track.normals[i] * ws * walls) * M
					var b2 := (track.pts[j] + track.normals[j] * ws * walls) * M
					draw_line(a, b2, col, w)
					draw_circle(a, w * 0.5, col)

	# brake marker boards, readable by drivers heading into the corner
	var font := ThemeDB.fallback_font
	for mk in track.markers:
		draw_set_transform(mk.pos * M, mk.angle + PI / 2.0, Vector2.ONE)
		var board := Rect2(Vector2(-1.4, -0.9) * M, Vector2(2.8, 1.8) * M)
		draw_rect(board.grow(0.15 * M), Color(0.1, 0.1, 0.12))
		draw_rect(board, Color(0.97, 0.97, 0.97))
		var text := str(mk.dist)
		var fs := int(0.95 * M)
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(-tw * 0.5, 0.34 * M), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.08, 0.08, 0.1))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# outer barrier
	draw_rect(Rect2(b.position * M, b.size * M), Color(0.85, 0.87, 0.9), false, 0.8 * M)
