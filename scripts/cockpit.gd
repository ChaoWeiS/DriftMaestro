class_name Cockpit
extends Node
## The cockpit view's mirrors (3d branch). Cars whose model has its mirror glass as parts
## (tools/toon_cockpit.py) show the view behind right in that glass: each is a small extra camera
## at the mirror, looking back the way a driver would set it. Models without them get
## the older look: a roof edge and pillars drawn round the screen, with a rear-view mirror and two
## door mirrors on it. Only renders while the cockpit view is on (View3D calls show_for / hide_all).

const REAR_RES := Vector2i(520, 150)
const SIDE_RES := Vector2i(260, 170)

var _layer: CanvasLayer
var _frame: Control
var _mirrors := {}          # name -> {vp: SubViewport, cam: Camera3D, rect: TextureRect}
var _glass := {}            # the model's mirrors: L / R / C -> {vp, cam, mat}
var _lit: Array[MeshInstance3D] = []     # mirror glass showing a view now (put back in hide_all)


func _ready() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = -1                   # under the HUD (speed, map, ...)
	add_child(_layer)
	_frame = Control.new()
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.draw.connect(_draw_frame)
	_layer.add_child(_frame)
	for m in ["rear", "left", "right"]:
		var vp := SubViewport.new()
		vp.size = REAR_RES if m == "rear" else SIDE_RES
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.positional_shadow_atlas_size = 0
		add_child(vp)                   # shares the main 3D world
		var cam := Camera3D.new()
		cam.fov = 28.0 if m == "rear" else 34.0
		cam.near = 0.2
		cam.far = 900.0
		cam.current = true
		cam.cull_mask = 1               # not layer 2: your own car (show_for puts it there)
		vp.add_child(cam)
		var rect := TextureRect.new()
		rect.texture = vp.get_texture()
		rect.flip_h = true              # a mirror
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_SCALE
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_layer.add_child(rect)
		_mirrors[m] = {"vp": vp, "cam": cam, "rect": rect}
	get_viewport().size_changed.connect(_layout)
	_layout()
	hide_all()


func hide_all() -> void:
	_layer.visible = false
	for m in _mirrors.values():
		(m.vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	for g in _glass.values():
		(g.vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	for mi in _lit:
		if is_instance_valid(mi):
			mi.material_override = null
	_lit.clear()


## One of the model's mirrors: its own small camera, drawn into a material for its glass.
func _glass_for(k: String) -> Dictionary:
	if _glass.has(k):
		return _glass[k]
	var vp := SubViewport.new()
	vp.size = Vector2i(320, 200)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.positional_shadow_atlas_size = 0
	add_child(vp)
	var cam := Camera3D.new()
	cam.near = 0.05
	cam.far = 900.0
	cam.current = true
	cam.cull_mask = 1                   # not your own car (layer 2): it would block the glass
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	vp.add_child(cam)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = vp.get_texture()
	# a mirror shows the car's left on its left: the camera's picture flipped side to side
	mat.uv1_scale = Vector3(-1, 1, 1)
	mat.uv1_offset = Vector3(1, 0, 0)
	_glass[k] = {"vp": vp, "cam": cam, "mat": mat}
	return _glass[k]


## Place the mirror cameras on the car (root: the car's 3D node, nose along its +Z, left +X;
## mirrors: the model's own mirror glass, View3D._mirror_spots).
func show_for(root: Node3D, mirrors := {}) -> void:
	if root.get_meta("own_layer", false) == false:
		for mi in root.find_children("*", "VisualInstance3D", true, false):
			(mi as VisualInstance3D).layers = 2     # the main camera sees it, the mirrors don't
		root.set_meta("own_layer", true)
	var t := root.global_transform
	if not mirrors.is_empty():
		_layer.visible = false
		for m in _mirrors.values():
			(m.vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
		for k in mirrors:
			var spot: Dictionary = mirrors[k]
			var g := _glass_for(k)
			var mc := t * (spot.centre as Vector3)
			# aimed the way a driver sets them: straight back, the door mirrors turned a little out
			# (their glass, taken as it sits in the model, mostly shows the road beside the car)
			var yaw := {"L": -12.0, "R": 12.0}.get(k, 0.0) as float
			var cam := g.cam as Camera3D
			cam.global_transform = Transform3D(t.basis * Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(-3.0)), mc)
			cam.near = 0.1
			var size: Array = spot.size
			var w := maxf(float(size[0]), 0.02)
			var h := maxf(float(size[1]), 0.02)
			var hfov := 40.0 if k == "C" else 34.0             # what's across the glass, side to side
			cam.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(hfov) * 0.5) * h / w))
			var vp := g.vp as SubViewport
			vp.size = Vector2i(320, maxi(32, int(320.0 * h / w)))
			vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			var mi := spot.node as MeshInstance3D
			if is_instance_valid(mi) and mi.material_override != g.mat:
				mi.material_override = g.mat
				_lit.append(mi)
		return
	_layer.visible = true
	var back := Basis.IDENTITY                     # looking along +Z (Camera looks down -Z) = backwards
	var spots := {
		"rear": [Vector3(0.0, 1.3, 0.25), 0.0, -2.0],      # inside, at the roof: through the back window
		"left": [Vector3(1.02, 1.0, 0.75), -9.0, -3.0],    # door mirrors, angled a little outwards
		"right": [Vector3(-1.02, 1.0, 0.75), 9.0, -3.0],
	}
	for m in _mirrors:
		var s: Array = spots[m]
		var b := t.basis * back * Basis(Vector3.UP, deg_to_rad(float(s[1]))) * Basis(Vector3.RIGHT, deg_to_rad(float(s[2])))
		(_mirrors[m].cam as Camera3D).global_transform = Transform3D(b, t * (s[0] as Vector3))
		(_mirrors[m].vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_ALWAYS


func _layout() -> void:
	var sz := get_viewport().get_visible_rect().size
	var rw := sz.x * 0.27
	var rear: TextureRect = _mirrors.rear.rect
	rear.size = Vector2(rw, rw * REAR_RES.y / REAR_RES.x)
	rear.position = Vector2((sz.x - rw) * 0.5, sz.y * 0.035)
	var sw := sz.x * 0.13
	for m in ["left", "right"]:
		var r: TextureRect = _mirrors[m].rect
		r.size = Vector2(sw, sw * SIDE_RES.y / SIDE_RES.x)
		var x := sz.x * 0.02 if m == "left" else sz.x * 0.98 - sw
		r.position = Vector2(x, sz.y * 0.5)
	_frame.queue_redraw()


## Roof edge and A-pillars (the inside of the car's top), plus frames round the mirrors.
func _draw_frame() -> void:
	var sz := _frame.size
	var dark := Color(0.06, 0.065, 0.075)
	var edge := Color(0.16, 0.17, 0.19)
	# roof: deeper at the sides, a gentle curve across the middle
	var roof := PackedVector2Array()
	roof.append(Vector2(0, 0))
	for k in 21:
		var u := k / 20.0
		var dip := sz.y * (0.05 + 0.07 * pow(absf(u - 0.5) * 2.0, 2.0))
		roof.append(Vector2(sz.x * u, dip))
	roof.append(Vector2(sz.x, 0))
	_frame.draw_colored_polygon(roof, dark)
	_frame.draw_polyline(roof.slice(1, roof.size() - 1), edge, 3.0)
	# A-pillars: from the roof's corners down the sides
	for s in [0, 1]:
		var x0 := 0.0 if s == 0 else sz.x
		var dirx := 1.0 if s == 0 else -1.0
		var pillar := PackedVector2Array([
			Vector2(x0, sz.y * 0.1), Vector2(x0 + dirx * sz.x * 0.11, sz.y * 0.12),
			Vector2(x0 + dirx * sz.x * 0.03, sz.y * 0.48), Vector2(x0, sz.y * 0.5)])
		_frame.draw_colored_polygon(pillar, dark)
		_frame.draw_line(pillar[1], pillar[2], edge, 3.0)
	# mirror housings
	for m in _mirrors:
		var r: TextureRect = _mirrors[m].rect
		var box := Rect2(r.position - Vector2(6, 6), r.size + Vector2(12, 12))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.04, 0.05)
		sb.set_corner_radius_all(14 if m == "rear" else 18)
		_frame.draw_style_box(sb, box)
	# the rear mirror's stalk
	var rr: TextureRect = _mirrors.rear.rect
	_frame.draw_line(Vector2(sz.x * 0.5, sz.y * 0.0), Vector2(sz.x * 0.5, rr.position.y), dark, 10.0)
