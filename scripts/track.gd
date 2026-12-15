extends RefCounted
class_name Track
## A closed racing track: a smooth loop (Catmull-Rom spline) through a few
## control points, with one width. Everything is in metres.
##
## File format (tracks/*.json, or user://tracks/*.json from the editor):
##   {"name": "Hairpin Circuit", "width": 18, "walls": 6, "points": [[x, y], ...]}
## "walls" (optional) puts a barrier that many metres beyond each edge.
## The start/finish line is at the first point; cars race towards the second.
## tools/track_preview.py draws the same curve for checking a layout.

const STEP := 2.0                 # metres between samples along the centreline
const BUILTIN_DIR := "res://tracks"
const USER_DIR := "user://tracks"

var name := "Track"
var width := 14.0
## Walls this many metres beyond each edge of the road (0 = no walls, grass forever).
var walls := 0.0
var control := PackedVector2Array()
var path := ""                    # file it came from ("" = unsaved)

var pts := PackedVector2Array()   # centreline samples (closed loop)
var normals := PackedVector2Array()  # unit vector to the left of travel at each sample
var curvature := PackedFloat32Array()  # 1/radius at each sample (+ = turning left)
var cum := PackedFloat32Array()   # distance from the start line at each sample
var length := 0.0
var bounds := Rect2()
## Brake marker boards (200/150/100/50 m before each corner), each
## {"pos": Vector2, "angle": travel direction, "dist": 200}
var markers: Array = []

# point-to-point (mountain) roads: start line a little way in, finish line before the end
var open := false
var fixed_laps := 0                   # >0: always this many laps (very long loops)
const OPEN_START := 90.0        # metres from the road's start to the start line (room for the grid)
const OPEN_END := 3.0           # finish line right at the tip of the road
var heights := PackedFloat32Array()   # height (m) at each control point; empty = flat
var alt := PackedFloat32Array()       # height at each sample
var grade := PackedFloat32Array()     # rise per metre forward at each sample (+ = uphill)
var terrain := {}                     # coarse ground-height grid around the road, for drawing
var scenery := ""                     # trees and rocks: "park", "woods", "pines", "none" ("" = by track)
## Guardrail distance from the centreline at each sample, left and right (0 = no guardrail there).
## Usually width/2 + walls; where another stretch of road comes close it moves to the halfway
## line (one shared rail), and it's left out where it would fold back over a tight corner.
var wall_left := PackedFloat32Array()
var wall_right := PackedFloat32Array()

const CORNER_CURVE := 1.0 / 45.0        # corners tighter than a 45 m radius get brake boards
const MARKER_DISTS := [200, 150, 100, 50]


# ---------------------------------------------------------------- loading / saving
static func list_files() -> Array[String]:
	var out: Array[String] = []
	for dir in [BUILTIN_DIR, USER_DIR]:
		var d := DirAccess.open(dir)
		if d == null:
			continue
		var names := Array(d.get_files())
		names.sort()
		for f: String in names:
			# exported games list resources with a .remap suffix
			f = f.trim_suffix(".remap").trim_suffix(".import")
			if f.ends_with(".json") and not out.has(dir + "/" + f):
				out.append(dir + "/" + f)
	return out


static func load_file(file: String) -> Track:
	var text := FileAccess.get_file_as_string(file)
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("Track: can't read %s" % file)
		return null
	var t := from_dict(data)
	if t:
		t.path = file
	return t


static func from_dict(data: Dictionary) -> Track:
	var raw = data.get("points", [])
	if typeof(raw) != TYPE_ARRAY or raw.size() < 4:
		return null
	var t := Track.new()
	t.name = String(data.get("name", "Track"))
	t.width = clampf(float(data.get("width", 14.0)), 6.0, 40.0)
	t.walls = clampf(float(data.get("walls", 0.0)), 0.0, 40.0)
	var c := PackedVector2Array()
	for p in raw:
		c.append(Vector2(float(p[0]), float(p[1])))
	t.control = c
	t.open = bool(data.get("open", false))
	t.fixed_laps = int(data.get("laps", 0))
	var zs = data.get("z", [])
	if typeof(zs) == TYPE_ARRAY and zs.size() == c.size():
		for z in zs:
			t.heights.append(float(z))
	var ter = data.get("terrain", {})
	if typeof(ter) == TYPE_DICTIONARY:
		t.terrain = ter
	t.scenery = String(data.get("scenery", ""))
	t.rebuild()
	return t


func to_dict() -> Dictionary:
	var arr := []
	for p in control:
		arr.append([snappedf(p.x, 0.1), snappedf(p.y, 0.1)])
	var d := {"name": name, "width": width, "points": arr}
	if walls > 0.0:
		d["walls"] = walls
	if open:
		d["open"] = true
	if fixed_laps > 0:
		d["laps"] = fixed_laps
	if heights.size() == control.size():
		d["z"] = Array(heights)
	if not terrain.is_empty():
		d["terrain"] = terrain
	if scenery != "":
		d["scenery"] = scenery
	return d


func save_user() -> String:
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var slug := name.to_lower().strip_edges().replace(" ", "_")
	var clean := ""
	for ch in slug:
		if ch in "abcdefghijklmnopqrstuvwxyz0123456789_-":
			clean += ch
	if clean == "":
		clean = "track"
	path = "%s/%s.json" % [USER_DIR, clean]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(to_dict(), " "))
	return path


func is_builtin() -> bool:
	return path.begins_with(BUILTIN_DIR)


# ---------------------------------------------------------------- geometry
static func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 \
			+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


## Sample index k steps from i: wraps on a loop, stops at the ends of an open road.
func _at(i: int, k: int) -> int:
	var m := pts.size()
	return clampi(i + k, 0, m - 1) if open else posmod(i + k, m)


func rebuild() -> void:
	if has_meta("props"):
		remove_meta("props")            # scenery is placed again for the new shape
	pts.clear()
	alt.clear()
	var n := control.size()
	var has_z := heights.size() == n
	var segs := n - 1 if open else n
	for i in segs:
		var p0 := control[clampi(i - 1, 0, n - 1)] if open else control[(i - 1 + n) % n]
		var p1 := control[i]
		var p2 := control[(i + 1) % n]
		var p3 := control[mini(i + 2, n - 1)] if open else control[(i + 2) % n]
		var steps := maxi(2, ceili(p1.distance_to(p2) / STEP))
		for k in steps:
			pts.append(_catmull(p0, p1, p2, p3, float(k) / steps))
			alt.append(lerpf(heights[i], heights[(i + 1) % n], float(k) / steps) if has_z else 0.0)
	if open:
		pts.append(control[n - 1])
		alt.append(heights[n - 1] if has_z else 0.0)
	var m := pts.size()
	normals.resize(m)
	curvature.resize(m)
	cum.resize(m)
	grade.resize(m)
	length = 0.0
	for i in m:
		var a := pts[_at(i, -1)]
		var b := pts[i]
		var c := pts[_at(i, 1)]
		var tangent := (c - a).normalized()
		normals[i] = Vector2(tangent.y, -tangent.x)      # left of travel (y points down)
		cum[i] = length
		var seg_len := b.distance_to(c)
		if not (open and i == m - 1):
			length += seg_len
		grade[i] = (alt[_at(i, 1)] - alt[_at(i, -1)]) / maxf(a.distance_to(c), 0.01)
		# curvature from the turn between neighbouring segments
		var a2 := pts[_at(i, -3)]
		var c2 := pts[_at(i, 3)]
		var d1 := (b - a2).normalized()
		var d2 := (c2 - b).normalized()
		var turn := atan2(d1.cross(d2), d1.dot(d2))
		curvature[i] = -turn / maxf(a2.distance_to(c2) * 0.5, 0.01)
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	bounds = r.grow(width * 0.5 + 30.0)
	_place_markers()
	_compute_walls()


func _compute_walls() -> void:
	var m := pts.size()
	wall_left.resize(m)
	wall_right.resize(m)
	wall_left.fill(0.0)
	wall_right.fill(0.0)
	if walls <= 0.0 or m < 4:
		return
	var wd := width * 0.5 + walls
	var hw := width * 0.5
	var cell := maxf(wd, 10.0)
	var grid := {}
	for j in m:
		var key := Vector2i(floori(pts[j].x / cell), floori(pts[j].y / cell))
		if not grid.has(key):
			grid[key] = PackedInt32Array()
		grid[key].append(j)
	var far := 2.5 * wd + 10.0
	for side: float in [1.0, -1.0]:
		var lim := PackedFloat32Array()
		lim.resize(m)
		for i in m:
			var p := pts[i] + normals[i] * side * wd
			var c := Vector2i(floori(p.x / cell), floori(p.y / cell))
			var near_other := INF
			var near_any := INF
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					var key := Vector2i(c.x + dx, c.y + dy)
					if not grid.has(key):
						continue
					for j: int in grid[key]:
						var d := p.distance_to(pts[j])
						near_any = minf(near_any, d)
						var apart := absf(cum[i] - cum[j])
						if not open:
							apart = minf(apart, length - apart)
						if apart > far:
							near_other = minf(near_other, d)
			var l := wd
			if near_other < wd:
				l = (wd + near_other) * 0.5          # another stretch close by: share the halfway line
			if l < hw + 0.5:
				l = 0.0                              # the roads touch: no rail
			elif near_any < l - 0.3 and near_other >= wd:
				# inside a tight corner the rail would fold over itself: bring it in closer to
				# the road (down to just past the kerb) instead of leaving a gap
				var fit := 0.0
				var tl := l - 0.5
				while tl >= hw + 0.6:
					if _nearest_centre(pts[i] + normals[i] * side * tl, grid, cell) >= tl - 0.3:
						fit = tl
						break
					tl -= 0.5
				l = fit
			lim[i] = l
		# take the smallest over 5 samples so the rail doesn't flicker in and out
		var out := PackedFloat32Array()
		out.resize(m)
		for i in m:
			var v := INF
			for k in range(-2, 3):
				v = minf(v, lim[_at(i, k)])
			out[i] = v
		# no pieces that run backwards (or sideways) against the road
		var bad := PackedByteArray()
		bad.resize(m)
		for i in m:
			var j := _at(i, 1)
			var a := pts[i] + normals[i] * side * out[i]
			var b := pts[j] + normals[j] * side * out[j]
			var t := pts[j] - pts[_at(i, -1)]
			var s := b - a
			if s.dot(t) <= 0.25 * s.length() * t.length() and not (open and i == m - 1):
				bad[i] = 1
				bad[j] = 1
		for i in m:
			if bad[i] == 1:
				out[i] = 0.0
		if side > 0.0:
			wall_left = out
		else:
			wall_right = out


## Distance from p to the nearest centreline sample (via the grid built in _compute_walls).
func _nearest_centre(p: Vector2, grid: Dictionary, cell: float) -> float:
	var c := Vector2i(floori(p.x / cell), floori(p.y / cell))
	var best := INF
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var key := Vector2i(c.x + dx, c.y + dy)
			if grid.has(key):
				for j: int in grid[key]:
					best = minf(best, p.distance_to(pts[j]))
	return best


## Guardrail distance at sample i on one side (+1 = left of travel, -1 = right); 0 = none.
func wall_limit(i: int, side: int) -> float:
	if wall_left.size() != pts.size():
		return 0.0
	return wall_left[i] if side > 0 else wall_right[i]


## Guardrail distances for sending to phones, matching compact_points (every other sample).
func compact_walls(side: int) -> Array:
	var src := wall_left if side > 0 else wall_right
	var out := []
	for i in range(0, src.size(), 2):
		out.append(snappedf(src[i], 0.1))
	return out


## Where the start line is, in metres along the road (0 on a loop).
func start_dist() -> float:
	return OPEN_START if open else 0.0


## Where the finish line is (the start line again, a lap later, on a loop).
func finish_dist() -> float:
	return length - OPEN_END if open else length


## 0 at the start line, 1 at the finish (open roads), for sample i.
func progress(i: int) -> float:
	return (cum[i] - start_dist()) / maxf(1.0, finish_dist() - start_dist())


## Altitude at a world position (metres), from the terrain grid; 0 off the grid.
func terrain_height(p: Vector2) -> float:
	if terrain.is_empty():
		return 0.0
	var cell := float(terrain.cell)
	var gx := (p.x - float(terrain.x0)) / cell
	var gy := (p.y - float(terrain.y0)) / cell
	var w := int(terrain.w)
	var h := int(terrain.h)
	var zs: Array = terrain.z
	var ix := clampi(int(gx), 0, w - 2)
	var iy := clampi(int(gy), 0, h - 2)
	var fx := clampf(gx - ix, 0.0, 1.0)
	var fy := clampf(gy - iy, 0.0, 1.0)
	var z0 := lerpf(float(zs[iy * w + ix]), float(zs[iy * w + ix + 1]), fx)
	var z1 := lerpf(float(zs[(iy + 1) * w + ix]), float(zs[(iy + 1) * w + ix + 1]), fx)
	return lerpf(z0, z1, fy)


## 200/150/100/50 boards before each corner, on the outside of the approach,
## only as many as fit on the straight before it.
func _place_markers() -> void:
	markers.clear()
	var m := pts.size()
	var sharp := []
	sharp.resize(m)
	for i in m:
		sharp[i] = absf(curvature[i]) > CORNER_CURVE
	for e in m:
		if not sharp[e]:
			continue
		var entry := true
		if open and e < 8:
			continue
		for k in range(1, 8):
			if sharp[posmod(e - k, m)]:
				entry = false
				break
		if not entry:
			continue
		# length of straight before this corner
		var back := 0.0
		var k := e
		while back < 260.0:
			if open and k == 0:
				break
			k = posmod(k - 1, m)
			if sharp[k]:
				break
			back += pts[k].distance_to(pts[(k + 1) % m])
		# outside of the corner: a left-hander puts the boards on the right
		var side := -1.0 if curvature[e] > 0.0 else 1.0
		for d: int in MARKER_DISTS:
			if back < d + 10.0:
				continue
			var pose := pose_at(cum[e] - d)
			var left := Vector2(pose.x.y, -pose.x.x)
			markers.append({
				"pos": pose.origin + left * side * (width * 0.5 + 2.8),
				"angle": pose.get_rotation(),
				"dist": d,
			})


func sample_count() -> int:
	return pts.size()


## Closest centreline segment to `pos`, searching only near `hint` (a sample
## index from last time) so a figure-8 crossing doesn't make cars jump. Use
## hint = -1 to search the whole track.
func nearest(pos: Vector2, hint: int = -1, window: int = 40) -> int:
	var m := pts.size()
	var best := 0
	var best_d := INF
	var from := 0
	var count := m
	if hint >= 0:
		from = hint - window
		count = window * 2 + 1
	for k in count:
		var i := posmod(from + k, m)
		if open and (from + k < 0 or from + k > m - 2):
			continue
		var d := _seg_dist2(pos, i)
		if d < best_d:
			best_d = d
			best = i
	return best


func _seg_dist2(pos: Vector2, i: int) -> float:
	if open:
		i = mini(i, pts.size() - 2)
	var a := pts[i]
	var b := pts[(i + 1) % pts.size()]
	return pos.distance_squared_to(Geometry2D.get_closest_point_to_segment(pos, a, b))


func distance_from_centre(pos: Vector2, i: int) -> float:
	return sqrt(_seg_dist2(pos, i))


## Road height at pos, segment i..i+1 (from nearest()): eased between the two samples, so a car
## or camera moving along the road rises and falls smoothly instead of in sample-sized steps.
func alt_at(pos: Vector2, i: int) -> float:
	if alt.is_empty():
		return 0.0
	return _lerp_samples(alt, pos, i)


## Rise per metre forward at pos (segment i..i+1), eased the same way.
func grade_at(pos: Vector2, i: int) -> float:
	if grade.is_empty():
		return 0.0
	return _lerp_samples(grade, pos, i)


func _lerp_samples(v: PackedFloat32Array, pos: Vector2, i: int) -> float:
	var m := pts.size()
	if open:
		i = mini(i, m - 2)
	var j := (i + 1) % m
	var ab := pts[j] - pts[i]
	var l2 := ab.length_squared()
	var f := clampf((pos - pts[i]).dot(ab) / l2, 0.0, 1.0) if l2 > 0.0 else 0.0
	return lerpf(v[i], v[j], f)


## Closest point on the centreline segment i..i+1.
func closest_on_centre(pos: Vector2, i: int) -> Vector2:
	if open:
		i = mini(i, pts.size() - 2)
	return Geometry2D.get_closest_point_to_segment(pos, pts[i], pts[(i + 1) % pts.size()])


## Distance from the centreline to the walls (0 if the track has none).
func wall_distance() -> float:
	return width * 0.5 + walls if walls > 0.0 else 0.0


## Position and heading at a distance along the track (negative = behind the start line).
func pose_at(dist: float) -> Transform2D:
	dist = clampf(dist, 0.0, length - 0.01) if open else fposmod(dist, length)
	var i := cum.bsearch(dist) - 1
	i = clampi(i, 0, pts.size() - 1)
	var j := (i + 1) % pts.size()
	var seg := pts[i].distance_to(pts[j])
	var t := 0.0 if seg <= 0.0 else (dist - cum[i]) / seg
	var p := pts[i].lerp(pts[j], clampf(t, 0.0, 1.0))
	var dir := (pts[j] - pts[i]).normalized()
	return Transform2D(dir.angle(), p)


## Starting grid: two columns behind the start line.
func grid_slot(k: int) -> Transform2D:
	var row := k / 2
	var side := -1.0 if k % 2 == 0 else 1.0
	var pose := pose_at(start_dist() - 8.0 - row * 7.5)
	var left := Vector2(pose.x.y, -pose.x.x)
	return Transform2D(pose.get_rotation(), pose.origin + left * side * minf(3.4, width * 0.25))


## Brake boards for sending to phones: [x, y, angle, dist] each.
func compact_markers() -> Array:
	var out := []
	for mk in markers:
		out.append([snappedf(mk.pos.x, 0.1), snappedf(mk.pos.y, 0.1), snappedf(mk.angle, 0.01), mk.dist])
	return out


## Sample points for sending to phones: every other sample, rounded.
## Heights for sending to phones: one per sent point (every other sample), whole metres x10.
func compact_heights() -> Array:
	var out := []
	for i in range(0, alt.size(), 2):
		out.append(roundi(alt[i] * 10.0))
	return out


func compact_points() -> Array:
	var out := []
	for i in range(0, pts.size(), 2):
		out.append(snappedf(pts[i].x, 0.1))
		out.append(snappedf(pts[i].y, 0.1))
	return out
