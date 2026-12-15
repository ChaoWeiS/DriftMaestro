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
var chase: DriftCar = null          ## PC driver: follow this car from behind instead of the 2D framing
var light := false                  ## a phone driving (pc_client.gd): shorter shadows and view, for speed
var cam_mode := 0                   ## with chase: see CHASE_VIEWS
var _chase_dir := Vector2.RIGHT
var _cockpit: Cockpit
var _cars := {}                     # DriftCar -> {root, body, wheels, base, spin, hint, body_id, label}
static var _model_cache := {}

const LIFT := 0.12                  ## the road's surface above the track's height
const VERGE := 3.5                  ## grass verge each side: from the road edge down to the ground
const PROPS_SCENE := "res://assets/models/props/props.gltf"
const SUSPENSION_LEAN := 0.35       ## the body's lean per radian of the car's _roll / _pitch
const MAX_SPIN_STEP := 0.3          ## radians a wheel may turn per frame (more strobes)
var _grass: StandardMaterial3D
var _tg := {}                       # the terrain mesh's fine height grid (for ground heights)
var _flat_y := 0.0                  # the flat field's height (under / around everything)
static var _prop_meshes := {}       # "<kind>_near" / "<kind>_far" -> Mesh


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

	_cockpit = Cockpit.new()
	add_child(_cockpit)
	camera = Camera3D.new()
	camera.fov = FOV
	camera.far = 4000.0
	add_child(camera)


func _process(_dt: float) -> void:
	if game == null:
		return
	var active: bool = game.track != null and ((chase != null and (cam2d == null or not game.get("editing_now"))) or (cam2d != null and cam2d.is_current()))
	visible = active
	camera.current = active
	if not active and _cockpit:
		_cockpit.hide_all()
	_show_2d(not active)
	if not active:
		return
	var walls_now: float = game.call("active_walls")
	if game.track != track or walls_now != _walls_built:
		_walls_built = walls_now
		_build_track(game.track)
	_sync_cars()
	_sync_skids()
	if chase != null and _cars.has(chase) and cam_mode < CHASE_VIEWS.size():
		_follow_chase(_dt)
	elif _spectating():
		_follow_spectator(_dt)
	else:
		_follow_camera()


## The 2D drawings the 3D view replaces.
func _show_2d(on: bool) -> void:
	for n: Node in [game.get("ground"), game.get("skid_layer"), game.get("cars_root")]:
		if n is CanvasItem:
			(n as CanvasItem).visible = on


# ------------------------------------------------------------------ camera

func _follow_camera() -> void:
	camera.fov = FOV
	if _cockpit:
		_cockpit.hide_all()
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
	camera.near = clampf(d * 0.2, 0.1, 400.0)
	sun.directional_shadow_max_distance = clampf(d * 2.0, 80.0, 600.0)


# ------------------------------------------------------------------ spectator shots (TV, racing)

var _spec_key := ""
var _spec_dir := Vector2.RIGHT
var _spec_eye := Vector3.ZERO
var _spec_look := Vector3.ZERO
var _spec_off := Vector3.ZERO           # the camera's place around the car (eased)
var _spec_look_off := Vector3.ZERO


## The director (game.director) has a car or two in a tracking shot (not an overhead one).
func _spectating() -> bool:
	var d = game.get("director")
	if d == null or game.get("mode") != "multi" or cam2d.get("manual"):
		return false
	if String(d.shot.kind) == "all" or String(d.shot.angle) == "top":
		return false
	for c: DriftCar in d.subject_cars():
		if not _cars.has(c):
			return false
	return not d.subject_cars().is_empty()


## A camera that rides along with the chosen car(s): behind, in front looking back, alongside, or
## circling slowly. A cut (new shot) jumps straight there; within a shot it turns smoothly with the car.
func _follow_spectator(dt: float) -> void:
	var d = game.director
	var cars: Array[DriftCar] = d.subject_cars()
	var shot: Dictionary = d.shot
	if _cockpit:
		_cockpit.hide_all()
	var centre := Vector3.ZERO
	var vel := Vector2.ZERO
	for c in cars:
		centre += (_cars[c].root as Node3D).position
		vel += c.velocity
	centre /= cars.size()
	var spread := 0.0
	if cars.size() > 1:
		spread = (_cars[cars[0]].root as Node3D).position.distance_to((_cars[cars[1]].root as Node3D).position)
	var key := "%s|%s|%s" % [shot.kind, str(shot.ids), shot.angle]
	var cut := key != _spec_key
	_spec_key = key
	var dir := cars[0].forward()
	if vel.length() > 3.0:
		dir = (vel.normalized() + dir).normalized()      # between where it points and where it goes
	_spec_dir = dir if cut else Vector2.from_angle(lerp_angle(_spec_dir.angle(), dir.angle(), 1.0 - exp(-2.5 * dt)))
	var k := (0.8 if bool(shot.close) else 1.0) * (1.0 + spread / 14.0)
	var fwd := Vector3(_spec_dir.x, 0.0, _spec_dir.y)
	var side := Vector3(-fwd.z, 0.0, fwd.x)
	var up := Vector3.UP
	var eye := centre
	var look := centre + up * 0.8
	match String(shot.angle):
		"chase":
			eye = centre - fwd * 9.0 * k + up * 3.0 * k
			look = centre + fwd * 5.0 + up * 0.8
		"front":
			eye = centre + fwd * 11.0 * k + up * 2.0 * k
		"side":
			eye = centre + side * 10.0 * k + fwd * 1.5 + up * 2.2 * k
		"orbit":
			var a := float(shot.t) * 0.4
			eye = centre + fwd.rotated(Vector3.UP, a) * 12.0 * k + up * 3.5 * k
	var p2 := Vector2(eye.x, eye.z)
	eye.y = maxf(eye.y, _ground_y(p2) + 1.0)
	if track and not track.alt.is_empty():
		eye.y = maxf(eye.y, _height_at(p2, -1) + 1.0)
	# The camera rides with the car (it moves by however far the car moved, so a fast car stays
	# where the shot put it), and only its place around the car eases towards the wanted one: a
	# hill rising under the camera or the car twitching in a slide moves it smoothly, not in jumps.
	var off := eye - centre
	var look_off := look - centre
	if cut:
		_spec_off = off
		_spec_look_off = look_off
	else:
		_spec_off = _spec_off.lerp(off, 1.0 - exp(-3.0 * dt))
		_spec_look_off = _spec_look_off.lerp(look_off, 1.0 - exp(-5.0 * dt))
	_spec_eye = centre + _spec_off
	_spec_eye.y = maxf(_spec_eye.y, _ground_y(Vector2(_spec_eye.x, _spec_eye.z)) + 0.4)   # never inside a hill
	_spec_look = centre + _spec_look_off
	camera.fov = 50.0
	camera.near = 0.1
	camera.far = 3000.0
	sun.directional_shadow_max_distance = 140.0
	camera.look_at_from_position(_spec_eye, _spec_look)


## Your own car's views (PC driver, or single player). C / gamepad Y cycles through:
##   behind      locked behind the car, turning with it (default): the whole rear of the car and
##               some road below it in view
##   drift view  swings towards where the car is actually going, so a slide stays in view
##   far behind  further back and higher, locked like the first
##   cockpit     the driver's seat, just for fun
##   high above  looking down on the car
const COCKPIT_LEAN := 0.2             ## metres the driver leans in from the seat: nearer the windscreen, more road
const CHASE_VIEWS := [
	# name, back, up, look ahead (m), follow sharpness, swing towards the slide, field of view
	["behind", 7.4, 2.3, 7.0, 14.0, false, 52.0],
	["drift view", 7.4, 2.4, 7.0, 4.0, true, 52.0],
	["far behind", 11.5, 4.0, 10.0, 12.0, false, 48.0],
	["cockpit", 0.0, 0.0, 0.0, 0.0, false, 108.0],     # across the screen (the others: top to bottom)
	["high above", 22.0, 30.0, 4.0, 6.0, false, 40.0],
]


var _chase_y := 0.0
var _chase_slope := 0.0
var _chase_cut := true                  # snap (no easing) on the next frame: a new car or view
var _chase_key := ""


func view_name() -> String:
	return String(CHASE_VIEWS[cam_mode][0]) if cam_mode < CHASE_VIEWS.size() else "TV view"


func _follow_chase(dt: float) -> void:
	var car := chase
	var root := _cars[car].root as Node3D
	var v: Array = CHASE_VIEWS[cam_mode % CHASE_VIEWS.size()]
	camera.fov = float(v[6])
	camera.far = 900.0 if light else 3000.0
	sun.directional_shadow_max_distance = 45.0 if light else 120.0
	if String(v[0]) == "cockpit":
		# the driver's head, in the seat behind the steering wheel (each model's own: model.json)
		var local_eye: Vector3 = _cars[car].cockpit + Vector3(0, 0, COCKPIT_LEAN)
		_cockpit.show_for(root, _cars[car].mirrors)
		var eye := root.global_transform * local_eye
		camera.global_transform = Transform3D(root.global_transform.basis * Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, deg_to_rad(-5.0)), eye)
		camera.near = 0.03
		# the angle is across the screen: both door mirrors in view on any screen, and a wide phone
		# doesn't spend its height on the roof lining and the dash
		camera.keep_aspect = Camera3D.KEEP_WIDTH
		_chase_dir = car.forward()
		return
	_cockpit.hide_all()
	camera.near = 0.1
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	var dir := car.forward()
	if bool(v[5]) and car.velocity.length() > 4.0:
		dir = (dir + car.velocity.normalized()).normalized()
	var a := lerp_angle(_chase_dir.angle(), dir.angle(), 1.0 - exp(-float(v[4]) * dt))
	_chase_dir = Vector2.from_angle(a)
	var back := Vector3(_chase_dir.x, 0, _chase_dir.y)
	var ck := "%d|%d" % [car.get_instance_id(), cam_mode]
	if ck != _chase_key:
		_chase_key = ck
		_chase_cut = true
	# Height: from the road under the car (not the car body, which bounces), and the camera sits
	# on the road's slope behind it: uphill it drops back down the hill, over a crest it rises with
	# it. Eased, so the small steps between the road's samples never reach the picture.
	var p2 := Vector2(root.position.x, root.position.z)
	var hint: int = _cars[car].get("hint", -1)
	var i := track.nearest(p2, hint, 60) if hint >= 0 else track.nearest(p2)
	var road_y := track.alt_at(p2, i) + LIFT
	var nrm := track.normals[i]
	var along := Vector2(back.x, back.z).dot(Vector2(-nrm.y, nrm.x))      # +1: looking up the road
	var slope := clampf(track.grade_at(p2, i) * along, -0.35, 0.35)
	var k := 1.0 - exp(-6.0 * dt)
	if _chase_cut:
		k = 1.0
	_chase_y = lerpf(_chase_y, road_y, k)
	_chase_slope = lerpf(_chase_slope, slope, k)
	_chase_cut = false
	var at := Vector3(root.position.x, _chase_y + 0.9, root.position.z)
	var eye := at - back * float(v[1]) + Vector3(0, float(v[2]) - float(v[1]) * _chase_slope, 0)
	eye.y = maxf(eye.y, _ground_y(Vector2(eye.x, eye.z)) + 0.6)            # never inside a hill
	camera.position = eye
	camera.look_at(at + back * float(v[3]) + Vector3(0, float(v[3]) * _chase_slope, 0), Vector3.UP)


## Height of whatever is under a point near sample i: road surface, verge slope or ground.
func _surface_y(p: Vector2, i: int) -> float:
	var road := track.alt_at(p, i) + LIFT
	var hw := track.width * 0.5
	var lat := track.distance_from_centre(p, i)
	if lat <= hw:
		return road
	var side := signf((p - track.pts[i]).dot(track.normals[i]))
	var vw := _verge_width(track, i, side)
	var y := _ground_y(p)
	if vw > 0.3 and lat < hw + vw:
		y = maxf(y, lerpf(road - 0.03, _verge_low(track, i), (lat - hw) / vw))
	return y


## The ground's height at a point (the terrain mesh, or the flat field).
func _ground_y(p: Vector2) -> float:
	if _tg.is_empty():
		return _flat_y
	var fc: float = _tg.fc
	var fw: int = _tg.fw
	var fh: int = _tg.fh
	var gx := (p.x - float(_tg.x0)) / fc
	var gy := (p.y - float(_tg.y0)) / fc
	if gx < 0.0 or gy < 0.0 or gx > fw - 1 or gy > fh - 1:
		return _flat_y
	var hg: PackedFloat32Array = _tg.hgt
	var ix := mini(int(gx), fw - 2); var iy := mini(int(gy), fh - 2)
	var fx := gx - ix; var fy := gy - iy
	var a := lerpf(hg[iy * fw + ix], hg[iy * fw + ix + 1], fx)
	var b := lerpf(hg[(iy + 1) * fw + ix], hg[(iy + 1) * fw + ix + 1], fx)
	return lerpf(a, b, fy)


## How wide the verge is at sample i on one side: narrower on the inside of tight corners, so it
## never folds over the road.
func _verge_width(t: Track, i: int, side: float) -> float:
	var c := t.curvature[i]
	if c * side > 0.0:
		return clampf(1.0 / absf(c) - t.width * 0.5 - 0.5, 0.0, VERGE)
	return VERGE


## The verge's outer edge height: tucked just under the ground there.
func _verge_low(t: Track, i: int) -> float:
	if t.terrain.is_empty():
		return _flat_y - 0.03
	return (t.alt[i] if not t.alt.is_empty() else 0.0) - 0.38


func _height_at(p: Vector2, hint: int) -> float:
	if track == null or track.alt.is_empty():
		return 0.0
	var i := track.nearest(p, hint, 60) if hint >= 0 else track.nearest(p)
	return track.alt_at(p, i)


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
		# (a stand-in car is swapped for the real model once CarModels has it)
		if e.is_empty() or e.body_id != car.body_id or (e.get("stand_in", false) and CarModels.scene(car.body_id) != null):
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


## A car's 3D model file: model.glb, or model.gltf (+ its .bin and textures).
static func model_path(body: String) -> String:
	return CarModels.path_for(body)


## A plain car in the player's paint, while the real model is still downloading (CarModels).
static func _stand_in() -> Node3D:
	var root := Node3D.new()
	var paint := StandardMaterial3D.new()
	paint.roughness = 0.35
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.09, 0.11)
	dark.roughness = 0.6
	var parts := [["Body", Vector3(1.78, 0.62, 4.4), Vector3(0, 0.62, 0), paint],
		["Cabin", Vector3(1.5, 0.5, 2.1), Vector3(0, 1.15, -0.25), dark]]
	for p in parts:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = p[1]
		mi.mesh = bm
		mi.name = p[0]
		mi.position = p[2]
		mi.material_override = p[3]
		root.add_child(mi)
	for w in [["FL", 1.0, 1.0], ["FR", -1.0, 1.0], ["RL", 1.0, -1.0], ["RR", -1.0, -1.0]]:
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.33
		cm.bottom_radius = 0.33
		cm.height = 0.26
		mi.mesh = cm
		mi.name = "Wheel_" + w[0]
		mi.position = Vector3(0.8 * w[1], 0.33, 1.35 * w[2])
		mi.rotation = Vector3(0, 0, PI / 2)
		mi.material_override = dark
		root.add_child(mi)
	root.set_meta("paint", paint)
	return root


static var _paint_two_sided: Shader


## The car paint shader, or a copy of it that draws both sides of every face.
static func _paint_shader(two_sided: bool) -> Shader:
	if not two_sided:
		return PAINT_SHADER
	if _paint_two_sided == null:
		_paint_two_sided = Shader.new()
		_paint_two_sided.code = PAINT_SHADER.code.replace("shader_type spatial;", "shader_type spatial;\nrender_mode cull_disabled;")
	return _paint_two_sided


func _make_car(car: DriftCar) -> Dictionary:
	var body := car.body_id if model_path(car.body_id) != "" else "ae86"
	var root := Node3D.new()
	add_child(root)
	var scene := CarModels.scene(body)
	var model: Node3D = scene.instantiate() as Node3D if scene else _stand_in()
	root.add_child(model)
	var info := {}
	var jp := MODELS_DIR + body + "/model.json"
	if FileAccess.file_exists(jp):
		info = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var paint_tex: Texture2D = load(MODELS_DIR + body + "/paint_uv.png") if ResourceLoader.exists(MODELS_DIR + body + "/paint_uv.png") else null
	var wheels := {}
	var parts: Array[Node3D] = []          # what leans with the body
	# older models (the GT) share one texture between body and wheels; the converted ones have
	# a texture per part, and only the body's is painted
	var single_texture := bool(info.get("single_texture", false))
	# a few models have faces pointing inwards (seen from outside they'd be missing): both sides
	var two_sided := bool(info.get("double_sided", false))
	var mats: Array[ShaderMaterial] = []
	var extra_paint: Array[BaseMaterial3D] = []
	var mirror_nodes := {}
	var steer_part := -1                   # the steering wheel's place in parts (tools/toon_cockpit.py)
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for s in mi.mesh.get_surface_count():
			var sm := mi.get_active_material(s)
			if sm is BaseMaterial3D and (sm as BaseMaterial3D).albedo_texture != null and paint_tex != null \
					and (not mi.name.begins_with("Wheel_") or single_texture):
				var bm := sm as BaseMaterial3D
				var shm := ShaderMaterial.new()
				shm.shader = _paint_shader(two_sided)
				shm.set_shader_parameter("albedo_tex", bm.albedo_texture)
				shm.set_shader_parameter("rm_tex", bm.roughness_texture)
				shm.set_shader_parameter("has_rm", 1.0 if bm.roughness_texture else 0.0)
				shm.set_shader_parameter("normal_tex", bm.normal_texture)
				shm.set_shader_parameter("has_normal", 1.0 if bm.normal_enabled and bm.normal_texture else 0.0)
				shm.set_shader_parameter("paint_uv", paint_tex)
				shm.set_shader_parameter("paint_luma", float(info.get("paint_luma", 0.5)))
				mi.set_surface_override_material(s, shm)
				mats.append(shm)
			elif sm is BaseMaterial3D and String(sm.resource_name) == "paint":
				# a part added over the source model (tools/car_details.py): in the car's colour
				var pm := (sm as BaseMaterial3D).duplicate() as BaseMaterial3D
				mi.set_surface_override_material(s, pm)
				extra_paint.append(pm)
			elif two_sided and sm is BaseMaterial3D:
				var dm := (sm as BaseMaterial3D).duplicate() as BaseMaterial3D
				dm.cull_mode = BaseMaterial3D.CULL_DISABLED
				mi.set_surface_override_material(s, dm)
		if mi.name.begins_with("Mirror_"):
			mirror_nodes[String(mi.name).substr(7)] = mi       # the glass (tools/toon_cockpit.py)
		if mi.name.begins_with("Wheel_"):
			var key := String(mi.name).substr(6)
			if not wheels.has(key):
				wheels[key] = {}
			wheels[key].node = mi
			wheels[key].base = mi.transform
		elif mi.name.begins_with("Brake_"):
			# brake callipers: turn with the wheel's steering, never spin (tools/fix_wheels.py)
			var key := String(mi.name).substr(6)
			if not wheels.has(key):
				wheels[key] = {}
			wheels[key].brake = mi
			wheels[key].brake_base = mi.transform
		else:
			if mi.name == "SteeringWheel":
				steer_part = parts.size()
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
	var smoke: Array[GPUParticles3D] = []
	for key in ["RL", "RR"]:
		if wheels.has(key):
			var ps := _make_smoke()
			add_child(ps)                   # world space: puffs stay where they were made
			smoke.append(ps)
	var e := {"smoke": smoke, "root": root, "model": model, "parts": parts, "part_base": parts.map(func(p): return p.transform),
		"wheels": wheels, "spin": 0.0, "hint": -1, "body_id": car.body_id, "label": label, "mats": mats,
		"stand_in": scene == null, "flat_paint": (model.get_meta("paint") if model.has_meta("paint") else null), "extra_paint": extra_paint,
		"cockpit": _vec(info.get("cockpit"), Vector3(0.36, 1.3, -0.6)),
		"steer_part": steer_part, "steer_axis": _vec((info.get("steering", {}) as Dictionary).get("axis"), Vector3(0, 0.4, -0.9)).normalized(), "mirrors": _mirror_spots(info.get("mirrors", {}), mirror_nodes)}
	return e


## The driver's eye point and mirrors from model.json (tools/toon_cockpit.py), Godot's axes.
static func _vec(a, fallback: Vector3) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2])) if a is Array and a.size() == 3 else fallback


static func _mirror_spots(info: Dictionary, nodes: Dictionary) -> Dictionary:
	var out := {}
	for k in nodes:
		if not info.has(k):
			continue
		var m: Dictionary = info[k]
		out[k] = {"node": nodes[k], "centre": _vec(m.get("centre"), Vector3.ZERO),
			"normal": _vec(m.get("normal"), Vector3.BACK).normalized(), "size": m.get("size", [0.16, 0.1])}
	return out


func _place_car(car: DriftCar, e: Dictionary) -> void:
	var p2 := car.position / M
	var hint: int = e.hint
	var i := track.nearest(p2, hint, 60) if hint >= 0 else track.nearest(p2)
	e.hint = i
	var root := e.root as Node3D
	var ya := track.alt_at(p2, i)
	# wheels on whatever is under them: the road, the verge, the grass (eased, so a step is a bump)
	var off := _surface_y(p2, i) - ya
	var prev: float = e.get("yoff", off)
	e.yoff = lerpf(prev, off, minf(1.0, get_process_delta_time() * 14.0))
	var y := ya + float(e.yoff)
	# slope along the car (uphill: nose up)
	var nrm := track.normals[i]
	var travel := Vector2(-nrm.y, nrm.x)
	var along := car.forward().dot(travel)
	var climb := atan(track.grade_at(p2, i) * along)
	root.position = Vector3(p2.x, y, p2.y)
	# model nose is +Z; 2D heading theta points along (cos, sin) -> (X, Z)
	root.basis = Basis(Vector3.UP, PI * 0.5 - car.rotation) * Basis(Vector3.RIGHT, -climb)
	# body lean / dive / squat, about a point near the axles' height (wheels stay planted)
	var roll: float = car.get("_roll")
	var pitch: float = car.get("_pitch")
	# stiff suspension: at most ~2 deg of roll, ~1.6 of dive / squat (more and the wing tops
	# drop below the tyres in a hard corner)
	var lean := Basis.from_euler(Vector3(pitch * SUSPENSION_LEAN, 0.0, roll * SUSPENSION_LEAN))
	var pivot := Vector3(0, 0.35, 0)
	var parts: Array = e.parts
	for k in parts.size():
		var base: Transform3D = e.part_base[k]
		if k == int(e.steer_part):
			# the steering wheel turns with the front wheels: full lock = 3/4 of a turn (as the
			# phone's wheel), anticlockwise for left
			var turn := car.steer_angle / deg_to_rad(car.max_steer_deg) * deg_to_rad(270.0)
			base = Transform3D(Basis(e.steer_axis as Vector3, turn) * base.basis, base.origin)
		(parts[k] as Node3D).transform = Transform3D(lean, pivot - lean * pivot) * base
	# wheels: front ones steer, all roll
	var dt := get_process_delta_time()
	var v_long := car.velocity.dot(car.forward())
	# A wheel turning more than a few spokes' worth between frames strobes (it looks like it wobbles,
	# stops or runs backwards): above that it turns at the fastest rate that still reads as spinning.
	var step := v_long / maxf(car.wheel_radius, 0.2) * dt
	step = clampf(step, -MAX_SPIN_STEP, MAX_SPIN_STEP)
	e.spin = fmod(float(e.spin) + step, TAU)
	if not car.handbrake:                  # the handbrake locks the rear wheels: they stop turning
		e.spin_r = fmod(float(e.get("spin_r", 0.0)) + step, TAU)
	for key in e.wheels:
		var w: Dictionary = e.wheels[key]
		var steer := car.steer_angle if String(key).begins_with("F") else 0.0
		if w.has("brake"):
			var bb: Transform3D = w.brake_base
			(w.brake as Node3D).transform = Transform3D(Basis(Vector3.UP, steer) * bb.basis, bb.origin)
		if not w.has("node"):
			continue
		var base: Transform3D = w.base
		var spin: float = e.spin if String(key).begins_with("F") else float(e.get("spin_r", 0.0))
		(w.node as Node3D).transform = Transform3D(Basis(Vector3.UP, steer) * Basis(Vector3.RIGHT, spin) * base.basis, base.origin)
	# tyre smoke at the rear wheels while sliding (same rule as the 2D view)
	var sliding := car.is_sliding() and car.speed > 5.0
	var rear := ["RL", "RR"]
	for k in (e.smoke as Array).size():
		var ps := e.smoke[k] as GPUParticles3D
		var wn := e.wheels[rear[k]].node as Node3D
		ps.global_position = wn.global_position + Vector3(0, -0.15, 0)
		ps.emitting = sliding
	for m: ShaderMaterial in e.mats:
		m.set_shader_parameter("paint_color", car.paint_color)
	if e.get("flat_paint") != null:
		(e.flat_paint as StandardMaterial3D).albedo_color = car.paint_color
	for pm: BaseMaterial3D in e.get("extra_paint", []):
		pm.albedo_color = car.paint_color
	var label := e.label as Label3D
	label.text = car.player_name
	if e.get("stand_in", false):
		var st := CarModels.status
		label.text += "\n(car %s)" % (("downloading %d%%" % roundi(CarModels.progress * 100.0)) if st == "downloading" else (st if st != "" else "loading"))
	label.modulate = car.paint_color.lightened(0.35)
	label.visible = game.get("players").size() > 1 and car != chase   # not over your own car


# ---------------------------------------------------------------- skid marks
# The cars lay their marks as lines in the 2D skid layer (hidden under the 3D view); each line
# becomes a thin dark strip lying on the road. Only lines whose point count changed are rebuilt.
const SKID_HALF := 0.11             ## half a tyre's width, metres
const SKID_LIFT := 0.025            ## above the surface (no flicker with the road)
var _skids := {}                    # Line2D -> {mi, n, ys, hint}
var _skid_root: Node3D
static var _skid_mat: StandardMaterial3D

func _sync_skids() -> void:
	var layer := game.get("skid_layer") as Node2D
	if layer == null or track == null:
		return
	if _skid_root == null:
		_skid_root = Node3D.new()
		add_child(_skid_root)
	if _skid_mat == null:
		_skid_mat = StandardMaterial3D.new()
		_skid_mat.albedo_color = Color(0.03, 0.03, 0.03, 0.55)
		_skid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_skid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_skid_mat.roughness = 1.0
	var seen := {}
	for c in layer.get_children():
		var line := c as Line2D
		if line == null or line.is_queued_for_deletion():
			continue
		seen[line] = true
		var e: Dictionary = _skids.get(line, {})
		if e.is_empty():
			var mi := MeshInstance3D.new()
			mi.mesh = ImmediateMesh.new()
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = _skid_mat
			_skid_root.add_child(mi)
			e = {mi = mi, n = 0, ys = PackedFloat32Array(), hint = -1}
			_skids[line] = e
		var n := line.get_point_count()
		if n != int(e.n):
			_build_skid(line, e)
	for k in _skids.keys():
		if not seen.has(k):
			(_skids[k].mi as Node).queue_free()
			_skids.erase(k)


func _build_skid(line: Line2D, e: Dictionary) -> void:
	var n := line.get_point_count()
	e.n = n
	var im := (e.mi as MeshInstance3D).mesh as ImmediateMesh
	im.clear_surfaces()
	if n < 2:
		return
	var pts := PackedVector2Array()
	pts.resize(n)
	for k in n:
		pts[k] = line.get_point_position(k) / M
	var ys: PackedFloat32Array = e.ys
	while ys.size() < n:                 # heights of the new points only (the old ones stay put)
		var p := pts[ys.size()]
		var h: int = e.hint
		var i := track.nearest(p, h, 60) if h >= 0 else track.nearest(p)
		e.hint = i
		ys.append(_surface_y(p, i) + SKID_LIFT)
	e.ys = ys
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var last := Vector2.ZERO
	for k in n:
		var t := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
		if last != Vector2.ZERO and (t == Vector2.ZERO or t.dot(last) < 0.5):
			t = last                         # a kink or a back-step: keep the strip from twisting
		last = t
		var side := Vector2(-t.y, t.x) * SKID_HALF
		im.surface_set_normal(Vector3.UP)
		im.surface_add_vertex(_g(pts[k] + side, ys[k]))
		im.surface_set_normal(Vector3.UP)
		im.surface_add_vertex(_g(pts[k] - side, ys[k]))
	im.surface_end()


static var _smoke_mat: StandardMaterial3D
static var _smoke_proc: ParticleProcessMaterial


## Tyre smoke for one rear wheel. GPU particles: the CPU ones drew their newest puffs as big
## black discs in the Compatibility renderer.
func _make_smoke() -> GPUParticles3D:
	var ps := GPUParticles3D.new()
	ps.emitting = false
	ps.amount = 70
	ps.lifetime = 1.4
	ps.local_coords = false
	ps.visibility_aabb = AABB(Vector3(-30, -5, -30), Vector3(60, 20, 60))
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
		var pm := ParticleProcessMaterial.new()
		pm.direction = Vector3(0, 1, 0)
		pm.spread = 60.0
		pm.gravity = Vector3(0, 0.6, 0)
		pm.initial_velocity_min = 0.6
		pm.initial_velocity_max = 1.8
		pm.damping_min = 0.5
		pm.damping_max = 1.0
		pm.scale_min = 1.3
		pm.scale_max = 1.9
		var grow := Curve.new()
		grow.max_value = 4.0
		grow.add_point(Vector2(0, 1.0))
		grow.add_point(Vector2(1, 4.0))
		var gt := CurveTexture.new()
		gt.curve = grow
		pm.scale_curve = gt
		var fade := Gradient.new()
		fade.set_color(0, Color(0.95, 0.95, 0.97, 0.75))
		fade.set_color(1, Color(0.92, 0.92, 0.92, 0.0))
		var ft := GradientTexture1D.new()
		ft.gradient = fade
		pm.color_ramp = ft
		_smoke_proc = pm
	q.material = _smoke_mat
	ps.draw_pass_1 = q
	ps.process_material = _smoke_proc
	ps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return ps


# ------------------------------------------------------------------ track

static var _chequer_tex: ImageTexture


## An arch over the start / finish line: two posts and a chequered banner, so the line is easy to
## spot from every camera (the paint on the road alone is a thin strip from far away).
func _start_gantry(pose: Transform2D, hw: float, y: float, both: bool, finish: bool) -> void:
	if _chequer_tex == null:
		var img := Image.create(64, 16, false, Image.FORMAT_RGB8)
		for py in 16:
			for px in 64:
				var on := ((px / 8) + (py / 8)) % 2 == 0
				img.set_pixel(px, py, Color(0.95, 0.95, 0.95) if on else Color(0.06, 0.06, 0.06))
		_chequer_tex = ImageTexture.create_from_image(img)
	var root := Node3D.new()
	add_child(root)
	var fwd := Vector3(pose.x.x, 0, pose.x.y)
	var o := _g(pose.origin, y)
	root.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), o)
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.85, 0.86, 0.88)
	post_mat.roughness = 0.6
	var span := hw + 1.4
	var height := 5.2
	for sx: float in [-1.0, 1.0]:
		var post := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.35, height, 0.35)
		post.mesh = pb
		post.material_override = post_mat
		post.position = Vector3(sx * span, height / 2.0, 0)
		root.add_child(post)
	var banner := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(span * 2.0 + 0.35, 1.1, 0.3)
	banner.mesh = bb
	banner.material_override = post_mat
	banner.position = Vector3(0, height - 0.55, 0)
	root.add_child(banner)
	# the chequers on both faces of the banner (squares about 0.5 m)
	var w := span * 2.0
	var cm := StandardMaterial3D.new()
	cm.albedo_texture = _chequer_tex
	cm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	cm.uv1_scale = Vector3(w / 0.5 / 8.0, 1.0, 1.0)
	cm.roughness = 0.7
	for face: float in [1.0, -1.0]:
		var c := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(w, 1.0)
		c.mesh = qm
		c.material_override = cm
		c.position = Vector3(0, height - 0.55, face * 0.16)
		c.rotation.y = 0.0 if face > 0 else PI
		root.add_child(c)
	var label := Label3D.new()
	label.text = "START / FINISH" if both else ("FINISH" if finish else "START")
	label.font_size = 96
	label.pixel_size = 0.01
	label.outline_size = 18
	label.modulate = Color(1.0, 0.85, 0.2)
	label.position = Vector3(0, height + 0.45, 0)
	label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	root.add_child(label)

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
	var lift := LIFT                       # road above the ground; lines and kerbs above the road
	_tg = {}
	_grass = _make_grass()
	var low := 1e9
	for a in t.alt:
		low = minf(low, a)
	if t.alt.is_empty():
		low = 0.0
	if not t.terrain.is_empty():
		low -= 40.0
	_flat_y = low - 0.02
	var verge := SurfaceTool.new()       # grass from the road edge down to the ground
	verge.begin(Mesh.PRIMITIVE_TRIANGLES)

	var road := SurfaceTool.new()
	road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := SurfaceTool.new()       # kerbs, edge lines, start line: vertex coloured
	paint.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := SurfaceTool.new()       # the road's and kerbs' sides, down into the ground
	sides.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in segs:
		var j := (i + 1) % n
		var a0 := _v(t, i, hw, lift); var a1 := _v(t, i, -hw, lift)
		var b0 := _v(t, j, hw, lift); var b1 := _v(t, j, -hw, lift)
		var u0 := t.cum[i] / 8.0
		var u1 := u0 + t.pts[i].distance_to(t.pts[j]) / 8.0
		_quad(road, a0, b0, b1, a1, Color.WHITE, [Vector2(0, u0), Vector2(0, u1), Vector2(1, u1), Vector2(1, u0)])
		# white edge lines
		for s: float in [1.0, -1.0]:
			_quad(paint, _v(t, i, s * (hw - 0.05), lift + 0.03), _v(t, j, s * (hw - 0.05), lift + 0.03),
				_v(t, j, s * (hw - 0.3), lift + 0.03), _v(t, i, s * (hw - 0.3), lift + 0.03), Color(0.92, 0.92, 0.92))
			# the road's side, down into the ground (no floating slab when seen at an angle)
			_quad(sides, _v(t, i, s * hw, lift), _v(t, j, s * hw, lift), _v(t, j, s * hw, -1.5), _v(t, i, s * hw, -1.5), Color(0.25, 0.26, 0.28))
			# the verge: grass from just under the road edge sloping down to the ground, so the
			# road doesn't stand on the grass like a slab (and a car leaving it rolls down, not off)
			var vi := _verge_width(t, i, s)
			var vj := _verge_width(t, j, s)
			if vi > 0.3 and vj > 0.3:
				var ei := _v(t, i, s * hw, lift - 0.03); var ej := _v(t, j, s * hw, lift - 0.03)
				var oi := _v(t, i, s * (hw + vi), 0.0); var oj := _v(t, j, s * (hw + vj), 0.0)
				oi.y = _verge_low(t, i); oj.y = _verge_low(t, j)
				_quad(verge, ei, ej, oj, oi, Color.WHITE)
				var dn := Vector3(0, -1.5, 0)
				_quad(verge, oi, oj, oj + dn, oi + dn, Color.WHITE)        # skirt where the ground falls away
		# kerbs on tight corners
		if absf(t.curvature[i]) >= 1.0 / 70.0:
			var col := Color(0.8, 0.12, 0.12) if (i / 2) % 2 == 0 else Color(0.95, 0.95, 0.95)
			for s: float in [1.0, -1.0]:
				_quad(paint, _v(t, i, s * (hw + 1.1), lift + 0.06), _v(t, j, s * (hw + 1.1), lift + 0.06),
					_v(t, j, s * (hw - 0.2), lift + 0.05), _v(t, i, s * (hw - 0.2), lift + 0.05), col)
				_quad(sides, _v(t, i, s * (hw + 1.1), lift + 0.06), _v(t, j, s * (hw + 1.1), lift + 0.06),
					_v(t, j, s * (hw + 1.1), -1.5), _v(t, i, s * (hw + 1.1), -1.5), col.darkened(0.25))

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
		var y := _height_at(pose.origin, -1) + lift + 0.04
		for row in 2:
			for k in squares:
				var col := Color.WHITE if (k + row) % 2 == 0 else Color(0.07, 0.07, 0.07)
				var a := pose.origin + side * (hw - k * sq) + dir * (row * sq)
				_quad(paint, _g(a, y), _g(a + dir * sq, y), _g(a - side * sq + dir * sq, y), _g(a - side * sq, y), col)
		_start_gantry(pose, hw, y, at == t.start_dist() and not t.open, lines.size() > 1 and at != t.start_dist())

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
	var sm := StandardMaterial3D.new()
	sm.vertex_color_use_as_albedo = true
	sm.roughness = 0.9
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_add_mesh(sides, sm, false)
	var vm := _grass.duplicate() as StandardMaterial3D
	vm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_add_mesh(verge, vm, false)

	# walls: concrete barriers, from below the ground up to 0.9 m above the road. Short gaps (the
	# tip of a hairpin, a spot where two roads nearly touch) are bridged with a straight piece.
	if game.call("active_walls") > 0.0:
		var wall := SurfaceTool.new()
		wall.begin(Mesh.PRIMITIVE_TRIANGLES)
		for ws: float in [1.0, -1.0]:
			var line := _wall_line(t, ws)
			for i in segs:
				var j := (i + 1) % n
				if line[i] == null or line[j] == null:
					continue
				var pi: Vector3 = line[i]; var pj: Vector3 = line[j]
				if pi.distance_to(pj) < 0.01:
					continue
				var dir := (pj - pi); dir.y = 0.0
				var out := Vector3(dir.z, 0, -dir.x).normalized()        # sideways, along the ground
				if out.dot(Vector3(pi.x - t.pts[i].x, 0, pi.z - t.pts[i].y)) < 0.0:
					out = -out                                           # away from the road
				var thick := out * 0.45
				var up := Vector3(0, 0.9 + lift, 0)
				var down := Vector3(0, -1.6, 0)
				var c := Color(0.72, 0.73, 0.75)
				_quad(wall, pi + down, pj + down, pj + up, pi + up, c)                       # road-facing side
				_quad(wall, pi + up, pj + up, pj + thick + up, pi + thick + up, c.lightened(0.1))   # top
				_quad(wall, pi + thick + up, pj + thick + up, pj + thick + down, pi + thick + down, c.darkened(0.15))
		var wm := StandardMaterial3D.new()
		wm.vertex_color_use_as_albedo = true
		wm.roughness = 0.85
		wm.cull_mode = BaseMaterial3D.CULL_DISABLED
		_add_mesh(wall, wm, true)

	_build_ground(t)
	_build_props(t)


## Where the wall runs on one side: a point per sample (null = no wall), with short gaps filled
## by a straight line between the rail ends either side.
func _wall_line(t: Track, ws: float) -> Array:
	var n := t.sample_count()
	var line := []
	line.resize(n)
	for i in n:
		var l := t.wall_limit(i, int(ws))
		line[i] = _v(t, i, ws * l, 0.0) if l > 0.0 else null
	const MAX_GAP := 16           # samples (~30 m)
	var i := 0
	var guard := 0
	while i < n and guard < n * 2:
		guard += 1
		if line[i] != null:
			i += 1
			continue
		var g0 := i
		while i < n and line[i] == null:
			i += 1
		var a := g0 - 1
		var b := i
		if t.open and (a < 0 or b >= n):
			continue
		if not t.open:
			a = posmod(a, n); b = b % n
		var gap := i - g0
		if gap > MAX_GAP or line[a] == null or line[b] == null:
			continue
		var pa: Vector3 = line[a]; var pb: Vector3 = line[b]
		if pa.distance_to(pb) > 30.0:
			continue
		for k in gap:
			line[(g0 + k) % n] = pa.lerp(pb, float(k + 1) / float(gap + 1))
	return line


func _make_grass() -> StandardMaterial3D:
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(0.26, 0.47, 0.24)
	grass.albedo_texture = _grass_texture()
	grass.uv1_world_triplanar = true
	grass.uv1_triplanar = true
	grass.uv1_scale = Vector3(0.05, 0.05, 0.05)
	grass.roughness = 1.0
	return grass


func _build_ground(t: Track) -> void:
	var grass := _grass
	var b := t.bounds
	if not t.terrain.is_empty():
		_build_terrain(t, grass)
	# a wide flat field under everything (the whole ground on a flat track)
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	var size := maxf(b.size.x, b.size.y) + 2400.0
	pm.size = Vector2(size, size)
	plane.mesh = pm
	plane.material_override = grass
	plane.position = Vector3(b.get_center().x, _flat_y, b.get_center().y)
	_world.add_child(plane)


## Hills that fit the road: the track's coarse height grid, made finer (about 7 m) near the road,
## where the ground sits just under the asphalt and blends out into the hills over ~45 m. Cells
## far from any road stay coarse.
func _build_terrain(t: Track, mat: Material) -> void:
	var T := t.terrain
	var w := int(T.w); var h := int(T.h); var cell := float(T.cell)
	var x0 := float(T.x0); var y0 := float(T.y0)
	var zs: Array = T.z
	# fine squares per coarse square, each way: ~7 m squares near the road (a phone: ~14 m, a quarter
	# of the work and the triangles; building this is most of the wait for a hill track there)
	var k := maxi(1, int(round(cell / (14.0 if light else 7.0))))
	var fc := cell / k
	var fw := (w - 1) * k + 1
	var fh := (h - 1) * k + 1
	const REACH := 45.0
	var hw := t.width * 0.5
	# distance to the nearest road (and that road's height) at every fine grid point near a road
	var dist := PackedFloat32Array(); dist.resize(fw * fh); dist.fill(1e9)
	var ralt := PackedFloat32Array(); ralt.resize(fw * fh)
	var near := PackedByteArray(); near.resize((w - 1) * (h - 1))
	var rc := int(ceil(REACH / fc)) + 1
	for i in range(0, t.sample_count(), 2):
		var p := t.pts[i]
		var cx := int(round((p.x - x0) / fc)); var cy := int(round((p.y - y0) / fc))
		for iy in range(maxi(0, cy - rc), mini(fh, cy + rc + 1)):
			for ix in range(maxi(0, cx - rc), mini(fw, cx + rc + 1)):
				var d := Vector2(x0 + ix * fc - p.x, y0 + iy * fc - p.y).length()
				var idx := iy * fw + ix
				if d < dist[idx]:
					dist[idx] = d
					ralt[idx] = t.alt[i]
				if d < REACH:
					# the (up to four) coarse squares this fine point is a corner of (no arrays made here:
					# this runs a million times on the long tracks)
					var qy0 := mini(iy / k, h - 2); var qy1 := maxi(0, (iy - 1) / k)
					var qx0 := mini(ix / k, w - 2); var qx1 := maxi(0, (ix - 1) / k)
					near[qy0 * (w - 1) + qx0] = 1; near[qy0 * (w - 1) + qx1] = 1
					near[qy1 * (w - 1) + qx0] = 1; near[qy1 * (w - 1) + qx1] = 1
	# height at a fine grid point: the hills, pulled down/up to just under the nearest road
	var hgt := PackedFloat32Array(); hgt.resize(fw * fh)
	for iy in fh:
		for ix in fw:
			var gx := float(ix) / k; var gy := float(iy) / k
			var ax := mini(int(gx), w - 2); var ay := mini(int(gy), h - 2)
			var fx := gx - ax; var fy := gy - ay
			var z00 := float(zs[ay * w + ax]); var z10 := float(zs[ay * w + ax + 1])
			var z01 := float(zs[(ay + 1) * w + ax]); var z11 := float(zs[(ay + 1) * w + ax + 1])
			var base := lerpf(lerpf(z00, z10, fx), lerpf(z01, z11, fx), fy)
			var idx := iy * fw + ix
			var d := dist[idx]
			if d < REACH:
				base = lerpf(ralt[idx] - 0.35, base, smoothstep(hw + 3.0, REACH, d))
			hgt[idx] = base
	# mesh: shared vertices on the fine grid, only those that are used
	var vid := PackedInt32Array(); vid.resize(fw * fh); vid.fill(-1)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var tris := PackedInt32Array()
	var vert := func(ix: int, iy: int) -> int:
		var idx := iy * fw + ix
		if vid[idx] < 0:
			vid[idx] = verts.size()
			verts.append(Vector3(x0 + ix * fc, hgt[idx], y0 + iy * fc))
			var hl := hgt[iy * fw + maxi(ix - 1, 0)]; var hr := hgt[iy * fw + mini(ix + 1, fw - 1)]
			var hu := hgt[maxi(iy - 1, 0) * fw + ix]; var hd := hgt[mini(iy + 1, fh - 1) * fw + ix]
			norms.append(Vector3((hl - hr) / (2.0 * fc), 1.0, (hu - hd) / (2.0 * fc)).normalized())
		return vid[idx]
	var skirt := SurfaceTool.new()
	skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	for cy in h - 1:
		for cx in w - 1:
			if near[cy * (w - 1) + cx] == 0:
				var a: int = vert.call(cx * k, cy * k); var b: int = vert.call((cx + 1) * k, cy * k)
				var c: int = vert.call((cx + 1) * k, (cy + 1) * k); var d: int = vert.call(cx * k, (cy + 1) * k)
				tris.append_array([a, b, c, a, c, d])
				continue
			for sy in k:
				for sx in k:
					var ix := cx * k + sx; var iy := cy * k + sy
					var a: int = vert.call(ix, iy); var b: int = vert.call(ix + 1, iy)
					var c: int = vert.call(ix + 1, iy + 1); var d: int = vert.call(ix, iy + 1)
					tris.append_array([a, b, c, a, c, d])
			# skirts where a fine square meets a coarse one (hides the hairline cracks between them)
			for side in 4:
				var ox: int = [0, 1, 0, -1][side]; var oy: int = [-1, 0, 1, 0][side]
				var nx: int = cx + ox; var ny: int = cy + oy
				if nx >= 0 and ny >= 0 and nx < w - 1 and ny < h - 1 and near[ny * (w - 1) + nx] == 1:
					continue
				for sgm in k:
					var p0: Vector2i; var p1: Vector2i
					match side:
						0: p0 = Vector2i(cx * k + sgm, cy * k); p1 = p0 + Vector2i(1, 0)
						1: p0 = Vector2i((cx + 1) * k, cy * k + sgm); p1 = p0 + Vector2i(0, 1)
						2: p0 = Vector2i(cx * k + sgm, (cy + 1) * k); p1 = p0 + Vector2i(1, 0)
						3: p0 = Vector2i(cx * k, cy * k + sgm); p1 = p0 + Vector2i(0, 1)
					var v0 := Vector3(x0 + p0.x * fc, hgt[p0.y * fw + p0.x], y0 + p0.y * fc)
					var v1 := Vector3(x0 + p1.x * fc, hgt[p1.y * fw + p1.x], y0 + p1.y * fc)
					var dn := Vector3(0, -6.0, 0)
					for vv in [v0, v1, v1 + dn, v0, v1 + dn, v0 + dn]:
						skirt.set_normal(Vector3.UP)
						skirt.add_vertex(vv)
	_tg = {"x0": x0, "y0": y0, "fc": fc, "fw": fw, "fh": fh, "hgt": hgt}
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_INDEX] = tris
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_world.add_child(mi)
	var sk := MeshInstance3D.new()
	sk.mesh = skirt.commit()
	sk.material_override = mat
	sk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world.add_child(sk)
	print("terrain: %d x %d fine grid, %d vertices, %d triangles" % [fw, fh, verts.size(), tris.size() / 3])


# ------------------------------------------------------------------ scenery

const PROP_CELL := 300.0            # metres: props drawn in batches per square this big
const TREE_NEAR := 420.0            # full trees closer than this (to a batch), simple ones out to TREE_FAR
const TREE_FAR := 2600.0
const SMALL_NEAR := 220.0           # rocks and bushes: detailed / simple / gone
const SMALL_FAR := 700.0


static func _prop_mesh(name: String) -> Mesh:
	if _prop_meshes.is_empty():
		_prop_meshes["_"] = null
		if ResourceLoader.exists(PROPS_SCENE):
			var inst := (load(PROPS_SCENE) as PackedScene).instantiate()
			for n in inst.find_children("*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				var mesh := mi.mesh
				for k in mesh.get_surface_count():
					if mesh.surface_get_material(k) == null and mi.get_active_material(k) != null:
						mesh.surface_set_material(k, mi.get_active_material(k))
					var bm := mesh.surface_get_material(k) as BaseMaterial3D
					if bm:
						bm.vertex_color_use_as_albedo = true      # coloured per face (tools/build_props.py)
				_prop_meshes[String(mi.name)] = mesh
			inst.free()
	return _prop_meshes.get(name)


## Trees, bushes and rocks where TrackProps put them (the same spots as the top-down view), one
## MultiMesh per kind per square, detailed up close and simple further away.
func _build_props(t: Track) -> void:
	var P := TrackProps.for_track(t)
	if P.pos.is_empty():
		return
	var info := TrackProps.info()
	# where each one stands: on the lowest ground under its base (no floating on a slope)
	var xf: Array[Transform3D] = []
	for id in P.pos.size():
		var kind: String = P.kinds[P.kind[id]]
		var tree := TrackProps.TREES.has(kind)
		var p: Vector2 = P.pos[id]
		var sc: float = P.scale[id]
		var r := 0.6 * sc if tree else float(info[kind].size) * 0.3 * sc
		var y := _ground_y(p)
		for d: Vector2 in [Vector2(r, 0), Vector2(-r, 0), Vector2(0, r), Vector2(0, -r)]:
			y = minf(y, _ground_y(p + d))
		y -= (0.3 if tree else float(info[kind].height) * 0.12) * sc
		xf.append(Transform3D(Basis(Vector3.UP, P.rot[id]).scaled(Vector3(sc, sc, sc)), Vector3(p.x, y, p.y)))
	# batches per square and kind: detailed models near the camera, simple ones further out
	var count := 0
	for lod in 2:
		var cell := PROP_CELL           # the same squares for both, so the swap is seamless
		var groups := {}
		for id in P.pos.size():
			var p: Vector2 = P.pos[id]
			var key := Vector3i(floori(p.x / cell), floori(p.y / cell), P.kind[id])
			if not groups.has(key):
				groups[key] = PackedInt32Array()
			groups[key].append(id)
		for key: Vector3i in groups:
			var kind: String = P.kinds[key.z]
			var mesh := _prop_mesh(kind + ("_near" if lod == 0 else "_far"))
			if mesh == null:
				continue
			var ids: PackedInt32Array = groups[key]
			var big := TrackProps.TREES.has(kind) or kind == "rockpile"
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = ids.size()
			for k in ids.size():
				mm.set_instance_transform(k, xf[ids[k]])
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			var near := TREE_NEAR if big else SMALL_NEAR
			if lod == 0:
				mi.visibility_range_end = near if _prop_mesh(kind + "_far") != null else SMALL_FAR * 0.6
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if big or kind == "boulder" \
					else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			else:
				mi.visibility_range_begin = near
				mi.visibility_range_end = TREE_FAR if big else SMALL_FAR
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_world.add_child(mi)
			count += 1
	print("scenery 3D: %d props in %d batches" % [P.pos.size(), count])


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
