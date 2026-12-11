class_name TrackProps
extends RefCounted
## Trees, bushes and rocks beside the road. The same placement feeds both views: the top-down view
## draws a picture of each prop taken from straight above (assets/props2d), the 3D view draws the
## models (assets/models/props). Placement is seeded by the track's name, so every screen (TV,
## PC players) puts every tree in the same spot.

const INFO_PATH := "res://assets/props2d/props.json"
const ROCKS := ["rock1", "rock2", "rock3", "rock4", "rock5", "rock6", "rock7", "rock8", "rock9", "rock10", "rock11", "rock12"]
const TREES := ["pine", "oak", "bare"]
const FRAMES := 8                   ## headings a prop is placed at (tools/build_props.py FRAMES)

## Per scenery style: which trees and small things, how far apart, how far from the road they go
## (metres past the clear zone) and how patchy (0 = even cover, 1 = clumps with open fields between).
const STYLES := {
	"park": {
		"trees": {"oak": 5.0, "pine": 2.0, "bare": 1.0}, "tree_gap": 11.0, "tree_band": 90.0, "tree_cover": 0.6,
		"small": {"bush": 4.0, "bush2": 3.0, "flowerbush": 4.0, "boulder": 1.0, "stump": 0.6, "log": 0.5, "rocks": 3.0},
		"small_gap": 9.0, "small_band": 45.0, "patchy": 0.6, "max": 2500,
	},
	"woods": {
		"trees": {"oak": 4.0, "pine": 4.0, "bare": 0.7}, "tree_gap": 7.5, "tree_band": 55.0, "tree_cover": 0.75,
		"small": {"bush": 4.0, "bush2": 3.0, "flowerbush": 1.5, "stump": 1.0, "log": 1.0, "boulder": 0.8, "rocks": 2.4},
		"small_gap": 10.0, "small_band": 25.0, "patchy": 0.5, "max": 10000,
	},
	"pines": {
		"trees": {"pine": 8.0, "oak": 1.0, "bare": 1.0}, "tree_gap": 7.0, "tree_band": 70.0, "tree_cover": 0.8,
		"small": {"bush": 2.0, "bush2": 2.0, "stump": 1.0, "log": 0.8, "boulder": 1.5, "rockpile": 0.25, "rocks": 6.0},
		"small_gap": 9.0, "small_band": 30.0, "patchy": 0.45, "max": 8000,
	},
}

## How big each kind is placed (a random size between these, times its model's own size).
const SIZE_RANGE := {
	"pine": [0.75, 1.25], "oak": [0.8, 1.2], "bare": [0.8, 1.15], "rockpile": [0.7, 1.1],
	"rock": [0.6, 1.7], "boulder": [0.7, 1.4],
}

static var _info := {}


## Per kind: "size" (the top-down picture's width in metres) and "height" (metres).
static func info() -> Dictionary:
	if _info.is_empty() and FileAccess.file_exists(INFO_PATH):
		_info = JSON.parse_string(FileAccess.get_file_as_string(INFO_PATH))
	return _info


static func style_of(t: Track) -> String:
	if t.scenery != "":
		return t.scenery
	return "pines" if not t.terrain.is_empty() else "park"


## Everything placed beside track t: {"kinds": [names], "kind": PackedInt32Array, "pos":
## PackedVector2Array (metres), "rot": PackedFloat32Array (radians about the vertical, 3D sense),
## "scale": PackedFloat32Array}. Worked out once per track and kept on it.
static func for_track(t: Track) -> Dictionary:
	if t.has_meta("props"):
		return t.get_meta("props")
	var out := _place(t)
	t.set_meta("props", out)
	return out


static func _place(t: Track) -> Dictionary:
	var kinds: Array[String] = []
	var out := {"kinds": kinds, "kind": PackedInt32Array(), "pos": PackedVector2Array(),
		"rot": PackedFloat32Array(), "scale": PackedFloat32Array()}
	var style_name := style_of(t)
	if not STYLES.has(style_name) or t.sample_count() < 4 or info().is_empty():
		return out
	var st: Dictionary = STYLES[style_name]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(t.name + "/" + style_name)
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 1.0 / 140.0
	var n := t.sample_count()
	var hw := t.width * 0.5
	# the road (and walls) must stay clear: nothing nearer the centreline than this
	var edge := (hw + t.walls + 1.5) if t.walls > 0.0 else (hw + 4.0)
	# road samples in a grid, to check against every stretch of road (corners, other legs)
	const CELL := 40.0
	var grid := {}
	for j in range(0, n, 2):
		var key := Vector2i(floori(t.pts[j].x / CELL), floori(t.pts[j].y / CELL))
		if not grid.has(key):
			grid[key] = PackedInt32Array()
		grid[key].append(j)
	# taken spots, in a grid for spacing checks
	const SCELL := 8.0
	var taken := {}
	# inside the ground that's drawn: the terrain grid, or the flat field's outer barrier
	var area := t.bounds.grow(-3.0)
	if not t.terrain.is_empty():
		var T := t.terrain
		area = Rect2(float(T.x0), float(T.y0), (int(T.w) - 1) * float(T.cell), (int(T.h) - 1) * float(T.cell)).grow(-20.0)
	var limit := int(st.max)
	var radius_of := func(kind: String, s: float) -> float:
		return float(info()[kind].size) * 0.5 * s * (0.55 if TREES.has(kind) else 0.8)
	# trees first (they need the most room), then the small things in the gaps
	for layer in 2:
		var weights: Dictionary = st.trees if layer == 0 else st.small
		var gap: float = st.tree_gap if layer == 0 else st.small_gap
		var band: float = st.tree_band if layer == 0 else st.small_band
		var cover: float = float(st.get("tree_cover", 0.6)) if layer == 0 else 0.55
		var names: Array = []
		var cumw := PackedFloat32Array()
		var total := 0.0
		for k: String in weights:
			var group: Array = [k]
			if k == "rocks":                  # "rocks": that weight shared by all the grey rocks
				group = ROCKS.filter(func(r): return info().has(r))
			for g: String in group:
				if not info().has(g):
					continue
				names.append(g)
				total += float(weights[k]) / group.size()
				cumw.append(total)
		if names.is_empty():
			continue
		var step := maxi(1, int(round(gap / Track.STEP)))
		for i in range(0, n, step):
			for side: float in [1.0, -1.0]:
				var off := edge + rng.randf() * gap * 0.5
				while off < edge + band:
					var pick := rng.randf() * total
					var ki := 0
					while ki < cumw.size() - 1 and cumw[ki] < pick:
						ki += 1
					var kind: String = names[ki]
					var rr: Array = SIZE_RANGE.get("rock" if ROCKS.has(kind) else kind, [0.8, 1.2])
					var s := rng.randf_range(float(rr[0]), float(rr[1]))
					var along := rng.randf_range(-0.5, 0.5) * gap
					var p := t.pts[i] + t.normals[i] * side * off + Vector2(-t.normals[i].y, t.normals[i].x) * along
					# one of the headings the top-down pictures were taken at (lit after turning)
					var rot := float(rng.randi_range(0, FRAMES - 1)) * TAU / FRAMES
					var roll := rng.randf()
					off += gap * rng.randf_range(0.7, 1.3)
					# patches: thick in places, open in others; thinner further from the road
					var dens := cover * (1.0 - float(st.patchy) * (0.5 - 0.5 * noise.get_noise_2dv(p) * 1.8)) \
						* lerpf(1.0, 0.55, (off - edge) / band)
					if layer == 1:
						dens = 0.55 * (0.6 + 0.4 * noise.get_noise_2dv(p * 1.7 + Vector2(500, 0)))
					if roll > dens:
						continue
					if not area.has_point(p):
						continue
					var r: float = radius_of.call(kind, s)
					if _near_road(t, grid, CELL, p) < edge + r:
						continue
					if _crowded(taken, SCELL, p, r, out):
						continue
					var idx := kinds.find(kind)
					if idx < 0:
						kinds.append(kind)
						idx = kinds.size() - 1
					var key := Vector2i(floori(p.x / SCELL), floori(p.y / SCELL))
					if not taken.has(key):
						taken[key] = PackedInt32Array()
					taken[key].append(out.pos.size())
					out.kind.append(idx)
					out.pos.append(p)
					out.rot.append(rot)
					out.scale.append(s)
					_radii.append(r)
	_radii.clear()
	# too many for one screen to draw: thin them out evenly (not by stopping part way round)
	if out.pos.size() > limit:
		var keep := float(limit) / float((out.pos as PackedVector2Array).size())
		var thin := {"kinds": kinds, "kind": PackedInt32Array(), "pos": PackedVector2Array(),
			"rot": PackedFloat32Array(), "scale": PackedFloat32Array()}
		for id in out.pos.size():
			if rng.randf() < keep:
				for f: String in ["kind", "pos", "rot", "scale"]:
					thin[f].append(out[f][id])
		out = thin
	print("scenery: %s, %d props" % [style_name, out.pos.size()])
	return out


static var _radii := PackedFloat32Array()     # while placing: each placed prop's radius


static func _near_road(t: Track, grid: Dictionary, cell: float, p: Vector2) -> float:
	var c := Vector2i(floori(p.x / cell), floori(p.y / cell))
	var best := INF
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var key := Vector2i(c.x + dx, c.y + dy)
			if grid.has(key):
				for j: int in grid[key]:
					best = minf(best, p.distance_to(t.pts[j]))
	return best


static func _crowded(taken: Dictionary, cell: float, p: Vector2, r: float, out: Dictionary) -> bool:
	var c := Vector2i(floori(p.x / cell), floori(p.y / cell))
	var reach := int(ceil(12.0 / cell))
	for dx in range(-reach, reach + 1):
		for dy in range(-reach, reach + 1):
			var key := Vector2i(c.x + dx, c.y + dy)
			if taken.has(key):
				for j: int in taken[key]:
					if p.distance_to(out.pos[j]) < (r + _radii[j]) * 0.8:
						return true
	return false
