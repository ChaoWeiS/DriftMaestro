class_name View3D
extends Node3D
## The TV's 3D view (3d branch). The race still runs in 2D (car.gd, game.gd, the network, the
## phones are untouched); this draws it in 3D: every frame it reads each car's 2D pose and places
## a 3D model there, builds the road, kerbs, walls and ground from the track, and points a tilted
## camera at whatever the 2D broadcast camera is framing. The 2D ground and car sprites are hidden
## while it shows.
##
## Axes: 2D (x, y) in metres -> 3D (X, Z); height (track altitude) -> Y. Looking down, 3D looks
## like the 2D view (screen right = +X, screen down = +Z).

const M := DriftCar.METRE
const MODELS_DIR := "res://assets/models/cars/"
const PAINT_SHADER := preload("res://shaders/car_paint_3d.gdshader")
const PITCH_DEG := 52.0            ## camera tilt below the horizon
const FOV := 38.0
const CLOSER := 0.72                ## 3D camera a bit closer in than the 2D framing (cars read better)

var game: Node2D
var cam2d: Camera2D
var track: Track
var camera: Camera3D
var sun: DirectionalLight3D
var _world: Node3D                  # road, ground and walls of the current track
var _walls_built := -1.0
var _cars := {}                     # DriftCar -> {root, body, wheels, base, spin, hint, body_id, label}
static var _model_cache := {}


func setup(p_game: Node2D, p_cam2d: Camera2D) -> void:
	game = p_game
	cam2d = p_cam2d


func _ready() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.36, 0.55, 0.82)
	sm.sky_horizon_color = Color(0.72, 0.8, 0.88)
	sm.ground_horizon_color = Color(0.5, 0.58, 0.5)
	sm.ground_bottom_color = Color(0.2, 0.3, 0.2)
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.72)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.light_energy = 1.0
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	add_child(sun)
	# the same sun as the 2D lighting (car.gd SUN: x, y on the ground, z up)
	var s := DriftCar.SUN
	var to_sun := Vector3(s.x, s.z, s.y).normalized()
	sun.look_at_from_position(to_sun, Vector3.ZERO, Vector3.UP)

	camera = Camera3D.new()
	camera.fov = FOV
	camera.far = 4000.0
	add_child(camera)


func _process(_dt: float) -> void:
	if game == null:
		return
	var active := cam2d != null and cam2d.is_current() and game.track != null
	visible = active
	camera.current = active
	_show_2d(not active)
	if not active:
		return
	var walls_now: float = game.call("active_walls")
	if game.track != track or walls_now != _walls_built:
		_walls_built = walls_now
		_build_track(game.track)
	_sync_cars()
	_follow_camera()


## The 2D drawings the 3D view replaces.
func _show_2d(on: bool) -> void:
	for n: Node in [game.get("ground"), game.get("skid_layer"), game.get("cars_root")]:
		if n is CanvasItem:
			(n as CanvasItem).visible = on


# ------------------------------------------------------------------ camera

func _follow_camera() -> void:
	var vp := get_viewport().get_visible_rect().size
	var z := maxf(cam2d.zoom.x, 0.0001)
	var target2 := cam2d.get_screen_center_position() / M
	var view_h := vp.y / z / M                         # metres the 2D camera shows top to bottom
	var d := view_h * 0.5 / tan(deg_to_rad(FOV * 0.5)) * CLOSER
	var ground_y := _height_at(target2, -1)
	var pitch := deg_to_rad(PITCH_DEG)
	var target := Vector3(target2.x, ground_y, target2.y)
	camera.position = target + Vector3(0.0, sin(pitch), cos(pitch)) * d
	camera.rotation = Vector3(-pitch, 0.0, 0.0)
	camera.far = maxf(600.0, d * 4.0)
	sun.directional_shadow_max_distance = clampf(d * 2.0, 80.0, 600.0)


func _height_at(p: Vector2, hint: int) -> float:
	if track == null or track.alt.is_empty():
		return 0.0
	var i := track.nearest(p, hint, 60) if hint >= 0 else track.nearest(p)
	return track.alt[i]


# ------------------------------------------------------------------ cars

func _sync_cars() -> void:
	var cars_root: Node = game.get("cars_root")
	var seen := {}
	for c in cars_root.get_children():
		if not (c is DriftCar):
			continue
		var car := c as DriftCar
		seen[car] = true
		var e: Dictionary = _cars.get(car, {})
		if e.is_empty() or e.body_id != car.body_id:
			if not e.is_empty():
				for ps in e.smoke:
					(ps as Node).queue_free()
				(e.root as Node).queue_free()
			e = _make_car(car)
			_cars[car] = e
		_place_car(car, e)
	for car in _cars.keys():
		if not seen.has(car):
			for ps in _cars[car].smoke:
				(ps as Node).queue_free()
			(_cars[car].root as Node).queue_free()
			_cars.erase(car)


static func _model_scene(body: String) -> PackedScene:
	if not _model_cache.has(body):
		var p := MODELS_DIR + body + "/model.glb"
		_model_cache[body] = load(p) if ResourceLoader.exists(p) else load(MODELS_DIR + "gt/model.glb")
	return _model_cache[body]


func _make_car(car: DriftCar) -> Dictionary:
	var body := car.body_id if ResourceLoader.exists(MODELS_DIR + car.body_id + "/model.glb") else "gt"
	var root := Node3D.new()
	add_child(root)
	var model := _model_scene(body).instantiate() as Node3D
	root.add_child(model)
	var info := {}
	var jp := MODELS_DIR + body + "/model.json"
	if FileAccess.file_exists(jp):
		info = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var paint_tex: Texture2D = load(MODELS_DIR + body + "/paint_uv.png") if ResourceLoader.exists(MODELS_DIR + body + "/paint_uv.png") else null
	var wheels := {}
	var parts: Array[Node3D] = []          # what leans with the body
	var mats: Array[ShaderMaterial] = []
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for s in mi.mesh.get_surface_count():
			var sm := mi.get_active_material(s)
			if sm is BaseMaterial3D and (sm as BaseMaterial3D).albedo_texture != null and paint_tex != null:
				var bm := sm as BaseMaterial3D
				var shm := ShaderMaterial.new()
				shm.shader = PAINT_SHADER
				shm.set_shader_parameter("albedo_tex", bm.albedo_texture)
				shm.set_shader_parameter("rm_tex", bm.roughness_texture)
				shm.set_shader_parameter("has_rm", 1.0 if bm.roughness_texture else 0.0)
				shm.set_shader_parameter("normal_tex", bm.normal_texture)
				shm.set_shader_parameter("has_normal", 1.0 if bm.normal_enabled and bm.normal_texture else 0.0)
				shm.set_shader_parameter("paint_uv", paint_tex)
				shm.set_shader_parameter("paint_luma", float(info.get("paint_luma", 0.5)))
				mi.set_surface_override_material(s, shm)
				mats.append(shm)
		if mi.name.begins_with("Wheel_"):
			wheels[String(mi.name).substr(6)] = {"node": mi, "base": mi.transform}
		else:
			parts.append(mi)
	var label := Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = 0.0007
	label.font_size = 32
	label.outline_size = 12
	label.position = Vector3(0, 2.2, 0)
	root.add_child(label)
	var smoke: Array[CPUParticles3D] = []
	for key in ["RL", "RR"]:
		if wheels.has(key):
			var ps := _make_smoke()
			add_child(ps)                   # world space: puffs stay where they were made
			smoke.append(ps)
	var e := {"smoke": smoke, "root": root, "model": model, "parts": parts, "part_base": parts.map(func(p): return p.transform),
		"wheels": wheels, "spin": 0.0, "hint": -1, "body_id": car.body_id, "label": label, "mats": mats}
	return e


func _place_car(car: DriftCar, e: Dictionary) -> void:
	var p2 := car.position / M
	var hint: int = e.hint
	var i := track.nearest(p2, hint, 60) if hint >= 0 else track.nearest(p2)
	e.hint = i
	var root := e.root as Node3D
	var y := track.alt[i] if not track.alt.is_empty() else 0.0
	# slope along the car (uphill: nose up)
	var nrm := track.normals[i]
	var travel := Vector2(-nrm.y, nrm.x)
	var along := car.forward().dot(travel)
	var climb := atan(track.grade[i] * along) if not track.grade.is_empty() else 0.0
	root.position = Vector3(p2.x, y, p2.y)
	# model nose is +Z; 2D heading theta points along (cos, sin) -> (X, Z)
	root.basis = Basis(Vector3.UP, PI * 0.5 - car.rotation) * Basis(Vector3.RIGHT, -climb)
	# body lean / dive / squat, about a point near the axles' height (wheels stay planted)
	var roll: float = car.get("_roll")
	var pitch: float = car.get("_pitch")
	var lean := Basis.from_euler(Vector3(pitch * 1.4, 0.0, roll * 1.4))
	var pivot := Vector3(0, 0.35, 0)
	var parts: Array = e.parts
	for k in parts.size():
		var base: Transform3D = e.part_base[k]
		(parts[k] as Node3D).transform = Transform3D(lean, pivot - lean * pivot) * base
	# wheels: front ones steer, all roll
	var dt := get_process_delta_time()
	var v_long := car.velocity.dot(car.forward())
	e.spin = fmod(float(e.spin) + v_long / maxf(car.wheel_radius, 0.2) * dt, TAU)
	for key in e.wheels:
		var w: Dictionary = e.wheels[key]
		var steer := car.steer_angle if String(key).begins_with("F") else 0.0
		var base: Transform3D = w.base
		(w.node as Node3D).transform = Transform3D(Basis(Vector3.UP, steer) * Basis(Vector3.RIGHT, e.spin) * base.basis, base.origin)
	# tyre smoke at the rear wheels while sliding (same rule as the 2D view)
	var sliding := car.is_sliding() and car.speed > 5.0
	var rear := ["RL", "RR"]
	for k in (e.smoke as Array).size():
		var ps := e.smoke[k] as CPUParticles3D
		var wn := e.wheels[rear[k]].node as Node3D
		ps.global_position = wn.global_position + Vector3(0, -0.15, 0)
		ps.emitting = sliding
	for m: ShaderMaterial in e.mats:
		m.set_shader_parameter("paint_color", car.paint_color)
	var label := e.label as Label3D
	label.text = car.player_name
	label.modulate = car.paint_color.lightened(0.35)
	label.visible = game.get("players").size() > 1


static var _smoke_mat: StandardMaterial3D


func _make_smoke() -> CPUParticles3D:
	var ps := CPUParticles3D.new()
	ps.emitting = false
	ps.amount = 70
	ps.lifetime = 1.4
	ps.local_coords = false
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	if _smoke_mat == null:
		_smoke_mat = StandardMaterial3D.new()
		_smoke_mat.albedo_texture = DriftCar._puff_texture()
		_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_smoke_mat.vertex_color_use_as_albedo = true
		_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_smoke_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = _smoke_mat
	ps.mesh = q
	ps.direction = Vector3(0, 1, 0)
	ps.spread = 60.0
	ps.gravity = Vector3(0, 0.6, 0)
	ps.initial_velocity_min = 0.6
	ps.initial_velocity_max = 1.8
	ps.damping_min = 0.5
	ps.damping_max = 1.0
	ps.scale_amount_min = 1.3
	ps.scale_amount_max = 1.9
	var grow := Curve.new()
	grow.max_value = 4.0
	grow.add_point(Vector2(0, 1.0))
	grow.add_point(Vector2(1, 4.0))
	ps.scale_amount_curve = grow
	var fade := Gradient.new()
	fade.set_color(0, Color(0.95, 0.95, 0.97, 0.75))
	fade.set_color(1, Color(0.92, 0.92, 0.92, 0.0))
	ps.color_ramp = fade
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return ps


# ------------------------------------------------------------------ track

func _build_track(t: Track) -> void:
	track = t
	for c in _cars.values():
		c.hint = -1
	if _world:
		_world.queue_free()
	_world = Node3D.new()
	add_child(_world)
	var n := t.sample_count()
	if n < 3:
		return
	var segs := n - 1 if t.open else n
	var hw := t.width * 0.5
	var lift := 0.03

	var road := SurfaceTool.new()
	road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := SurfaceTool.new()       # kerbs, edge lines, start line: vertex coloured
	paint.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in segs:
		var j := (i + 1) % n
		var a0 := _v(t, i, hw, lift); var a1 := _v(t, i, -hw, lift)
		var b0 := _v(t, j, hw, lift); var b1 := _v(t, j, -hw, lift)
		var u0 := t.cum[i] / 8.0
		var u1 := u0 + t.pts[i].distance_to(t.pts[j]) / 8.0
		_quad(road, a0, b0, b1, a1, Color.WHITE, [Vector2(0, u0), Vector2(0, u1), Vector2(1, u1), Vector2(1, u0)])
		# white edge lines
		for s: float in [1.0, -1.0]:
			_quad(paint, _v(t, i, s * (hw - 0.05), lift + 0.01), _v(t, j, s * (hw - 0.05), lift + 0.01),
				_v(t, j, s * (hw - 0.3), lift + 0.01), _v(t, i, s * (hw - 0.3), lift + 0.01), Color(0.92, 0.92, 0.92))
		# kerbs on tight corners
		if absf(t.curvature[i]) >= 1.0 / 70.0:
			var col := Color(0.8, 0.12, 0.12) if (i / 2) % 2 == 0 else Color(0.95, 0.95, 0.95)
			for s: float in [1.0, -1.0]:
				_quad(paint, _v(t, i, s * (hw + 1.1), lift + 0.04), _v(t, j, s * (hw + 1.1), lift + 0.04),
					_v(t, j, s * (hw - 0.2), lift + 0.02), _v(t, i, s * (hw - 0.2), lift + 0.02), col)

	# start (and finish) lines: chequered
	var lines := [t.start_dist()]
	if t.open:
		lines.append(t.finish_dist())
	for at: float in lines:
		var pose := t.pose_at(at)
		var dir := pose.x
		var side := Vector2(dir.y, -dir.x)
		var squares := maxi(4, int(t.width))
		var sq := t.width / squares
		var y := _height_at(pose.origin, -1) + lift + 0.02
		for row in 2:
			for k in squares:
				var col := Color.WHITE if (k + row) % 2 == 0 else Color(0.07, 0.07, 0.07)
				var a := pose.origin + side * (hw - k * sq) + dir * (row * sq)
				_quad(paint, _g(a, y), _g(a + dir * sq, y), _g(a - side * sq + dir * sq, y), _g(a - side * sq, y), col)

	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_color = Color(0.3, 0.31, 0.33)
	asphalt.albedo_texture = _asphalt_texture()
	asphalt.roughness = 0.92
	asphalt.uv1_scale = Vector3(1, 1, 1)
	_add_mesh(road, asphalt, false)
	var vc := StandardMaterial3D.new()
	vc.vertex_color_use_as_albedo = true
	vc.roughness = 0.8
	_add_mesh(paint, vc, false)

	# walls: concrete barriers along each run of samples that has one
	if game.call("active_walls") > 0.0:
		var wall := SurfaceTool.new()
		wall.begin(Mesh.PRIMITIVE_TRIANGLES)
		for ws: float in [1.0, -1.0]:
			for i in segs:
				var j := (i + 1) % n
				var li := t.wall_limit(i, int(ws)); var lj := t.wall_limit(j, int(ws))
				if li <= 0.0 or lj <= 0.0:
					continue
				var h := 0.85
				var thick := 0.45
				var ai := _v(t, i, ws * li, 0.0); var aj := _v(t, j, ws * lj, 0.0)
				var oi := _v(t, i, ws * (li + thick), 0.0); var oj := _v(t, j, ws * (lj + thick), 0.0)
				var up := Vector3(0, h, 0)
				var c := Color(0.72, 0.73, 0.75)
				_quad(wall, ai, aj, aj + up, ai + up, c)            # road-facing side
				_quad(wall, ai + up, aj + up, oj + up, oi + up, c.lightened(0.1))   # top
				_quad(wall, oi + up, oj + up, oj, oi, c.darkened(0.15))
		var wm := StandardMaterial3D.new()
		wm.vertex_color_use_as_albedo = true
		wm.roughness = 0.85
		wm.cull_mode = BaseMaterial3D.CULL_DISABLED
		_add_mesh(wall, wm, true)

	_build_ground(t)


func _build_ground(t: Track) -> void:
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(0.26, 0.47, 0.24)
	grass.albedo_texture = _grass_texture()
	grass.uv1_scale = Vector3(1, 1, 1)
	grass.uv1_world_triplanar = true
	grass.uv1_triplanar = true
	grass.uv1_scale = Vector3(0.05, 0.05, 0.05)
	grass.roughness = 1.0
	var b := t.bounds
	var low := 1e9
	for a in t.alt:
		low = minf(low, a)
	if t.alt.is_empty():
		low = 0.0
	if not t.terrain.is_empty():
		var T := t.terrain
		var w := int(T.w); var h := int(T.h); var cell := float(T.cell)
		var zs: Array = T.z
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for gy in h - 1:
			for gx in w - 1:
				var p := func(ix: int, iy: int) -> Vector3:
					return Vector3(float(T.x0) + ix * cell, float(zs[iy * w + ix]) - 0.6, float(T.y0) + iy * cell)
				_quad(st, p.call(gx, gy), p.call(gx + 1, gy), p.call(gx + 1, gy + 1), p.call(gx, gy + 1), Color.WHITE)
		_add_mesh(st, grass, false, true)
		low -= 40.0
	# a wide flat field under everything (the whole ground on a flat track)
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	var size := maxf(b.size.x, b.size.y) + 2400.0
	pm.size = Vector2(size, size)
	plane.mesh = pm
	plane.material_override = grass
	plane.position = Vector3(b.get_center().x, low - 0.02, b.get_center().y)
	_world.add_child(plane)


func _add_mesh(st: SurfaceTool, mat: Material, shadows: bool, smooth := false) -> void:
	if smooth:
		st.index()
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world.add_child(mi)


## Point `off` metres to the left of sample i (negative = right), at the road's height + lift.
func _v(t: Track, i: int, off: float, lift: float) -> Vector3:
	var p := t.pts[i] + t.normals[i] * off
	return Vector3(p.x, (t.alt[i] if not t.alt.is_empty() else 0.0) + lift, p.y)


func _g(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


## Two triangles, wound so the face points up / towards the road with Godot's clockwise front faces.
func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, uv: Array = []) -> void:
	var vs := [a, b, c, a, c, d]
	var idx := [0, 1, 2, 0, 2, 3]
	# Godot's front faces are clockwise as seen from the front: make flat pieces face up
	var nrm := (b - a).cross(c - a)
	if nrm.y > 0.0:
		vs = [a, c, b, a, d, c]
		idx = [0, 2, 1, 0, 3, 2]
	for k in 6:
		st.set_color(col)
		if not uv.is_empty():
			st.set_uv(uv[idx[k]])
		st.add_vertex(vs[k])


static var _asphalt_tex: Texture2D
static var _grass_tex: Texture2D


static func _asphalt_texture() -> Texture2D:
	if _asphalt_tex == null:
		_asphalt_tex = _noise_texture(0.85, 1.12, 0.9)
	return _asphalt_tex


static func _grass_texture() -> Texture2D:
	if _grass_tex == null:
		_grass_tex = _noise_texture(0.8, 1.15, 0.08)
	return _grass_tex


## A small seamless speckle so big flat surfaces don't look like plastic.
static func _noise_texture(lo: float, hi: float, freq: float) -> Texture2D:
	var nt := NoiseTexture2D.new()
	nt.width = 256; nt.height = 256
	nt.seamless = true
	nt.generate_mipmaps = true
	var fn := FastNoiseLite.new()
	fn.frequency = freq
	fn.fractal_octaves = 3
	nt.noise = fn
	var g := Gradient.new()
	g.set_color(0, Color(lo, lo, lo))
	g.set_color(1, Color(hi, hi, hi))
	nt.color_ramp = g
	return nt
