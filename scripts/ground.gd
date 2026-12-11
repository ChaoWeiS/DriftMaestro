extends Node2D
## Draws the current track: grass, asphalt, white edge lines, red/white kerbs
## on the corners, the chequered start line, grid boxes and the outer barrier.
## Drawn once per track with _draw, so it costs almost nothing in a browser.

const M := DriftCar.METRE
const GRASS := Color(0.2, 0.42, 0.22)
const ASPHALT := Color(0.42, 0.43, 0.45)
const KERB_MIN_CURVE := 1.0 / 70.0    # corners tighter than a 70 m radius get kerbs

var track: Track
var show_grid := true:
	set(v):
		show_grid = v
		redraw_all()
var walls := 0.0:         ## distance from centreline to the walls (0 = none drawn)
	set(v):
		walls = v
		redraw_all()

## The road is drawn in pieces of this many samples (~240 m), each its own canvas item,
## so the engine skips the pieces that are off screen (a 7.5 km mountain road is a lot to draw).
const CHUNK := 120
var _chunks: Array[Node2D] = []
var _overlay: Node2D
var _terrain_src = null
var _prop_cells: Array[Node2D] = []
static var _prop_tex := {}
const PROP_CELL := 200.0           # metres: scenery drawn in squares this big (off-screen ones skipped)


class PropCell extends Node2D:
	var ground
	var props := {}                   # the placement these ids index (not the track's latest)
	var ids := PackedInt32Array()
	var shadows := false              # this square's shadows (under every prop) or the props

	func _draw() -> void:
		ground.draw_props(self, props, ids, shadows)


class Piece extends Node2D:
	var ground
	var i0 := 0
	var i1 := 0
	var overlay := false

	func _draw() -> void:
		if overlay:
			ground.draw_overlay(self)
		else:
			ground.draw_road(self, i0, i1)


## Redraw the ground and every piece of road.
func redraw_all() -> void:
	queue_redraw()
	for c in _chunks:
		c.queue_redraw()
	for c in _prop_cells:
		c.queue_redraw()
	if _overlay:
		_overlay.queue_redraw()


func _rebuild_pieces() -> void:
	for c in _chunks:
		c.queue_free()
	_chunks.clear()
	if _overlay:
		_overlay.queue_free()
		_overlay = null
	for c in _prop_cells:
		c.visible = false
		c.queue_free()
	_prop_cells.clear()
	if track == null or track.sample_count() < 3:
		return
	var n := track.sample_count()
	for i0 in range(0, n, CHUNK):
		var c := Piece.new()
		c.ground = self
		c.i0 = i0
		c.i1 = mini(i0 + CHUNK, n)
		add_child(c)
		_chunks.append(c)
	_overlay = Piece.new()       # start/finish lines, grid boxes, brake boards: on top of the road
	_overlay.ground = self
	_overlay.overlay = true
	add_child(_overlay)
	_rebuild_props()


## Trees, bushes and rocks (TrackProps: the same spots as in the 3D view). Each is a picture of its
## 3D model from straight above, taken at its heading and then lit by the sun, so every lit side and
## shadow faces the same way as the cars' (car.gd SUN). Shadows go in a layer under all the props.
func _rebuild_props() -> void:
	for c in _prop_cells:
		c.visible = false
		c.queue_free()
	_prop_cells.clear()
	var P := TrackProps.for_track(track)
	var info := TrackProps.info()
	if P.pos.is_empty():
		return
	var cells := {}
	for id in P.pos.size():
		var p: Vector2 = P.pos[id]
		var key := Vector2i(floori(p.x / PROP_CELL), floori(p.y / PROP_CELL))
		if not cells.has(key):
			cells[key] = []
		cells[key].append(id)
	for shadows in [true, false]:
		for key in cells:
			var ids: Array = cells[key]
			# low things first, so tree tops cover the bushes under them
			ids.sort_custom(func(a: int, b: int) -> bool:
				return float(info[P.kinds[P.kind[a]]].height) * P.scale[a] < float(info[P.kinds[P.kind[b]]].height) * P.scale[b])
			var c := PropCell.new()
			c.ground = self
			c.props = P
			c.shadows = shadows
			c.ids = PackedInt32Array(ids)
			add_child(c)
			_prop_cells.append(c)


static func _prop_texture(name: String) -> Texture2D:
	if not _prop_tex.has(name):
		var p := "res://assets/props2d/%s.png" % name
		_prop_tex[name] = load(p) if ResourceLoader.exists(p) else null
	return _prop_tex[name]


func draw_props(ci: CanvasItem, P: Dictionary, ids: PackedInt32Array, shadows: bool) -> void:
	var info := TrackProps.info()
	for id in ids:
		var kind: String = P.kinds[P.kind[id]]
		var tex := _prop_texture(kind + ("_shadow" if shadows else ""))
		if tex == null:
			continue
		var d: Dictionary = info[kind]
		var frames := int(d.get("frames", 1))
		var frame := posmod(int(round(P.rot[id] / TAU * frames)), frames)
		var r: Array = d.shadow if shadows else d.body
		var s: float = P.scale[id]
		var fw := tex.get_width() / float(frames)
		var dst := Rect2((P.pos[id] + Vector2(r[0], r[1]) * s) * M, Vector2(r[2], r[3]) * s * M)
		ci.draw_texture_rect_region(tex, dst, Rect2(frame * fw, 0, fw, tex.get_height()))


## A four-cornered piece as two triangles: never fails, even where the inside
## of a tight corner folds over itself.
func _quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, col: Color, ci: CanvasItem = null) -> void:
	if ci == null:
		ci = self
	var cols := PackedColorArray([col, col, col])
	ci.draw_primitive(PackedVector2Array([a, b, c]), cols, PackedVector2Array())
	ci.draw_primitive(PackedVector2Array([a, c, d]), cols, PackedVector2Array())


var _terrain_tex: ImageTexture
var _contours := PackedVector2Array()   # pairs of points (line segments), metres


func set_track(t: Track) -> void:
	track = t
	if t == null or t.terrain != _terrain_src:
		_terrain_src = t.terrain if t else null
		_build_terrain()
	_rebuild_pieces()
	redraw_all()


## Mountain tracks: the ground's height as a shaded picture (light from the top left, higher
## ground a little lighter) and contour lines every 20 m.
func _build_terrain() -> void:
	_terrain_tex = null
	_contours.clear()
	if track == null or track.terrain.is_empty():
		return
	var T := track.terrain
	var w := int(T.w)
	var h := int(T.h)
	var cell := float(T.cell)
	var z: Array = T.z
	var zmin := INF
	var zmax := -INF
	for v in z:
		zmin = minf(zmin, float(v))
		zmax = maxf(zmax, float(v))
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var low := Color(0.13, 0.3, 0.16)
	var high := Color(0.36, 0.5, 0.27)
	for y in h:
		for x in w:
			var zc := float(z[y * w + x])
			var dzx := float(z[y * w + mini(x + 1, w - 1)]) - float(z[y * w + maxi(x - 1, 0)])
			var dzy := float(z[mini(y + 1, h - 1) * w + x]) - float(z[maxi(y - 1, 0) * w + x])
			var shade := clampf(1.0 + (dzx + dzy) / (2.0 * cell) * -2.5, 0.6, 1.35)   # lit from the top left
			var c := low.lerp(high, (zc - zmin) / maxf(1.0, zmax - zmin)) * shade
			img.set_pixel(x, y, Color(c, 1.0))
	_terrain_tex = ImageTexture.create_from_image(img)
	# contour lines every 20 m: marching squares, one short segment per cell crossing;
	# each cell only looks at the levels between its lowest and highest corner
	var origin := Vector2(float(T.x0), float(T.y0))
	for y in h - 1:
		for x in w - 1:
			var v := [float(z[y * w + x]), float(z[y * w + x + 1]), float(z[(y + 1) * w + x + 1]), float(z[(y + 1) * w + x])]
			var lo: float = minf(minf(v[0], v[1]), minf(v[2], v[3]))
			var hi: float = maxf(maxf(v[0], v[1]), maxf(v[2], v[3]))
			var level := ceilf(lo / 20.0) * 20.0
			while level < hi:
				var hits := PackedVector2Array()
				for e in 4:
					var a: float = v[e]
					var b: float = v[(e + 1) % 4]
					if (a < level) != (b < level):
						var f := (level - a) / (b - a)
						var c0 := Vector2(x + (1 if e == 1 or e == 2 else 0), y + (1 if e >= 2 else 0))
						var e1 := (e + 1) % 4
						var c1 := Vector2(x + (1 if e1 == 1 or e1 == 2 else 0), y + (1 if e1 >= 2 else 0))
						hits.append(origin + c0.lerp(c1, f) * cell)
				for k in range(0, hits.size() - 1, 2):
					_contours.append(hits[k])
					_contours.append(hits[k + 1])
				level += 20.0


func _draw() -> void:
	if track == null or track.sample_count() < 3:
		return
	var b := track.bounds
	draw_rect(Rect2(b.position * M, b.size * M).grow(600 * M), GRASS.darkened(0.12))
	draw_rect(Rect2(b.position * M, b.size * M), GRASS)
	if _terrain_tex:
		var T := track.terrain
		var cell := float(T.cell)
		# each pixel is the height at a grid point: centre the picture on the grid
		var origin := Vector2(float(T.x0), float(T.y0)) - Vector2(cell, cell) * 0.5
		draw_texture_rect(_terrain_tex, Rect2(origin * M, Vector2(int(T.w), int(T.h)) * cell * M), false)
		if _contours.size() >= 2:
			var scaled := PackedVector2Array()
			for q in _contours:
				scaled.append(q * M)
			draw_multiline(scaled, Color(0, 0, 0, 0.18), 0.35 * M)
	# outer barrier
	draw_rect(Rect2(b.position * M, b.size * M), Color(0.85, 0.87, 0.9), false, 0.8 * M)


## One piece of road: the segments starting at samples i0..i1-1.
func draw_road(ci: CanvasItem, i0: int, i1: int) -> void:
	if track == null:
		return
	var n := track.sample_count()
	var hw := track.width * 0.5
	var last := mini(i1, n - 1) if track.open else i1        # an open road has no segment back to the start
	if last <= i0:
		return

	# kerbs first (they stick out a little past the asphalt edge)
	for i in range(i0, last):
		var c := track.curvature[i]
		if absf(c) < KERB_MIN_CURVE:
			continue
		var j := (i + 1) % n
		var col := Color(0.85, 0.13, 0.13) if (i / 2) % 2 == 0 else Color(0.96, 0.96, 0.96)
		for s: float in [1.0, -1.0]:
			var o0: Vector2 = track.normals[i] * s
			var o1: Vector2 = track.normals[j] * s
			_quad((track.pts[i] + o0 * (hw - 0.2)) * M, (track.pts[j] + o1 * (hw - 0.2)) * M,
				(track.pts[j] + o1 * (hw + 1.1)) * M, (track.pts[i] + o0 * (hw + 1.1)) * M, col, ci)

	# asphalt
	for i in range(i0, last):
		var j := (i + 1) % n
		_quad((track.pts[i] + track.normals[i] * hw) * M, (track.pts[j] + track.normals[j] * hw) * M,
			(track.pts[j] - track.normals[j] * hw) * M, (track.pts[i] - track.normals[i] * hw) * M, ASPHALT, ci)

	# white edge lines
	var edge := Color(1, 1, 1, 0.85)
	for s: float in [1.0, -1.0]:
		var line := PackedVector2Array()
		for i in range(i0, last + 1):
			var k := i % n
			line.append((track.pts[k] + track.normals[k] * hw * s) * M)
		ci.draw_polyline(line, edge, 0.25 * M)

	# walls: grey concrete barriers as continuous runs, at each sample's own guardrail distance
	# (track.gd: shared where two stretches of road come close, left out where they'd fold)
	if walls > 0.0:
		for pass_i in 2:
			var w := (1.5 if pass_i == 0 else 1.0) * M
			var col := Color(0.16, 0.18, 0.2) if pass_i == 0 else Color(0.71, 0.73, 0.76)
			for ws: float in [1.0, -1.0]:
				var run := PackedVector2Array()
				for i in range(i0, last + 1):
					var k := i % n
					var lim := track.wall_limit(k, int(ws))
					if lim <= 0.0:
						if run.size() >= 2:
							ci.draw_polyline(run, col, w)
						run = PackedVector2Array()
						continue
					run.append((track.pts[k] + track.normals[k] * ws * lim) * M)
				if run.size() >= 2:
					ci.draw_polyline(run, col, w)


## On top of the road: start/finish lines, grid boxes, brake boards.
func draw_overlay(ci: CanvasItem) -> void:
	if track == null:
		return
	var hw := track.width * 0.5
	var lines := [track.start_dist()]
	if track.open:
		lines.append(track.finish_dist())
	for at: float in lines:
		var start := track.pose_at(at)
		var dir := start.x
		var side := Vector2(dir.y, -dir.x)
		var squares := maxi(4, int(track.width))
		var sq := track.width / squares
		for row in 2:
			for k in squares:
				var col := Color.WHITE if (k + row) % 2 == 0 else Color(0.08, 0.08, 0.08)
				var a := start.origin + side * (hw - k * sq) + dir * (row * sq)
				_quad(a * M, (a - side * sq) * M, (a - side * sq + dir * sq) * M, (a + dir * sq) * M, col, ci)
	if show_grid:
		for k in 10:
			var slot := track.grid_slot(k)
			var f := slot.x
			var s := Vector2(f.y, -f.x)
			var o := slot.origin
			var box := PackedVector2Array([
				(o + f * 2.6 + s * 1.3) * M, (o + f * 2.6 - s * 1.3) * M,
				(o - f * 2.6 - s * 1.3) * M, (o - f * 2.6 + s * 1.3) * M, (o + f * 2.6 + s * 1.3) * M])
			ci.draw_polyline(box, Color(1, 1, 1, 0.45), 0.15 * M)
	var font := ThemeDB.fallback_font
	for mk in track.markers:
		ci.draw_set_transform(mk.pos * M, mk.angle + PI / 2.0, Vector2.ONE)
		var board := Rect2(Vector2(-1.4, -0.9) * M, Vector2(2.8, 1.8) * M)
		ci.draw_rect(board.grow(0.15 * M), Color(0.1, 0.1, 0.12))
		ci.draw_rect(board, Color(0.97, 0.97, 0.97))
		var text := str(mk.dist)
		var fs := int(0.95 * M)
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		ci.draw_string(font, Vector2(-tw * 0.5, 0.34 * M), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.08, 0.08, 0.1))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
