extends Node3D
class_name DriftCar
## Arcade drift car for a flat track.
##
## The car keeps its velocity in world space and rotates underneath it, so a
## slip angle (the drift) appears on its own whenever the body turns faster
## than the tyres can pull the velocity round. Grip drops once the slip angle
## passes `drift_slip_deg` or the handbrake is pulled, which lets a slide hold.
##
## Inputs are plain variables so a phone controller can set them later
## (see `set_inputs`). With `use_keyboard` on, the keyboard drives them.
##
## Model axes (from drift_car.glb): front = +Z, up = +Y, car's right = -X.

signal drift_scored(points: float)

# ---------------------------------------------------------------- inputs
## Steering wheel position, -1 (full right) .. +1 (full left).
var steer_input := 0.0
## True while a finger (or key) is on the wheel. When false the wheel
## self-centres like a real car's caster.
var steer_touching := false
var throttle := 0.0   ## 0..1, pedal depth
var brake := 0.0      ## 0..1, pedal depth
var handbrake := false

@export var use_keyboard := true

# ---------------------------------------------------------------- tuning
@export_group("Steering")
@export var max_steer_deg := 38.0
@export var steer_speed := 5.0          ## rad/s the front wheels can turn
@export var self_centre_speed := 2.5    ## rad/s return when let go (scaled by speed)

@export_group("Engine")
@export var engine_accel := 13.0        ## m/s² at standstill
@export var max_speed := 50.0           ## m/s (180 km/h)
@export var brake_decel := 24.0
@export var reverse_max := 9.0
@export var rolling_resist := 0.8
@export var air_drag := 0.0035

@export_group("Grip")
@export var wheelbase := 2.4
@export var grip := 10.0                ## how fast sideways speed is killed (1/s)
@export var drift_grip := 1.4           ## grip while sliding
@export var handbrake_grip := 0.5
@export var drift_slip_deg := 11.0      ## slip angle where the tyres let go
@export var regrip_slip_deg := 5.0      ## slip angle where they bite again
@export var oversteer := 1.35           ## extra yaw while drifting
@export var lateral_to_forward := 0.35  ## share of killed side speed kept as forward speed
@export var max_grip_accel := 11.0      ## m/s² sideways the tyres hold before understeering
@export var max_drift_yaw := 2.4        ## rad/s cap on rotation while sliding

@export_group("Visuals")
@export var wheel_radius := 0.383
@export var body_roll := 0.03

# ---------------------------------------------------------------- state
var velocity := Vector3.ZERO
var steer_angle := 0.0
var yaw_rate := 0.0
var slip_deg := 0.0       ## signed slip angle in degrees
var speed := 0.0
var drifting := false
var drift_score := 0.0

var _spawn: Transform3D
var _spin_front := 0.0
var _spin_rear := 0.0
var _wheels := {}
var _model: Node3D
var _skids: MultiMeshInstance3D
var _skid_next := 0
var _skid_last := {}

const SKID_COUNT := 3000


func _ready() -> void:
	_spawn = global_transform
	_model = get_node_or_null("Model")
	for n in ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]:
		_wheels[n] = find_child(n, true, false)
		if _wheels[n] == null:
			push_warning("DriftCar: wheel node %s not found in model" % n)
	_setup_keyboard_actions()
	_setup_skids()


## Feed inputs from any controller (phone, gamepad, AI).
func set_inputs(p_steer: float, p_touching: bool, p_throttle: float, p_brake: float, p_handbrake: bool) -> void:
	steer_input = clampf(p_steer, -1.0, 1.0)
	steer_touching = p_touching
	throttle = clampf(p_throttle, 0.0, 1.0)
	brake = clampf(p_brake, 0.0, 1.0)
	handbrake = p_handbrake


func reset_car() -> void:
	global_transform = _spawn
	velocity = Vector3.ZERO
	yaw_rate = 0.0
	steer_angle = 0.0
	drift_score = 0.0


func _physics_process(dt: float) -> void:
	if use_keyboard:
		_read_keyboard(dt)

	var fwd := global_transform.basis.z
	var right := -global_transform.basis.x
	var v_long := velocity.dot(fwd)
	var v_lat := velocity.dot(right)
	speed = velocity.length()

	# --- steering: follows the finger, self-centres when released
	var target := steer_input * deg_to_rad(max_steer_deg)
	if steer_touching:
		steer_angle = move_toward(steer_angle, target, steer_speed * dt)
	else:
		var centre := self_centre_speed * clampf(absf(v_long) / 10.0, 0.4, 2.5)
		steer_angle = move_toward(steer_angle, 0.0, centre * dt)

	# --- longitudinal
	var accel := 0.0
	if v_long > -0.5:
		accel += throttle * engine_accel * (1.0 - clampf(v_long / max_speed, 0.0, 1.0))
	if brake > 0.0:
		if v_long > 0.5:
			accel -= brake * brake_decel
		elif v_long > -reverse_max:
			accel -= brake * engine_accel * 0.5   # brake when stopped = reverse
	if handbrake:
		accel -= signf(v_long) * brake_decel * 0.3
	accel -= signf(v_long) * rolling_resist + v_long * absf(v_long) * air_drag
	var new_long := v_long + accel * dt
	if signf(new_long) != signf(v_long) and throttle == 0.0 and brake == 0.0:
		new_long = 0.0   # don't roll backwards from friction alone
	v_long = new_long

	# --- slip angle and grip
	var slip := atan2(v_lat, maxf(absf(v_long), 0.5))
	slip_deg = rad_to_deg(slip)
	var target_yaw := v_long * tan(steer_angle) / wheelbase
	var grip_cap := max_grip_accel / maxf(absf(v_long), 1.0)
	# flooring it at big lock asks more than the rear tyres can give: they break loose
	var power_over := throttle > 0.85 and absf(steer_input) > 0.5 and v_long > 8.0 \
			and absf(target_yaw) > grip_cap
	if not drifting and (absf(slip_deg) > drift_slip_deg or (handbrake and speed > 4.0) or power_over):
		drifting = true
	elif drifting and absf(slip_deg) < regrip_slip_deg and not handbrake:
		drifting = false

	var g := grip
	if handbrake:
		g = handbrake_grip
	elif drifting:
		# throttle keeps the rear loose; lifting off lets it bite back
		g = lerpf(grip * 0.5, drift_grip, throttle)
	var speed_before := Vector2(v_long, v_lat).length()
	var lat_before := v_lat
	v_lat *= exp(-g * dt)
	v_long += absf(lat_before - v_lat) * lateral_to_forward * signf(v_long)
	var speed_after := Vector2(v_long, v_lat).length()
	if speed_after > speed_before and speed_after > 0.0:
		# grip may redirect speed, never create it
		v_long *= speed_before / speed_after
		v_lat *= speed_before / speed_after

	# --- yaw: bicycle model, capped by tyre grip (understeer) or drift limit
	if drifting:
		target_yaw *= oversteer * (1.3 if handbrake else 1.0)
		target_yaw = clampf(target_yaw, -max_drift_yaw, max_drift_yaw)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-3.5 * dt))
	else:
		target_yaw = clampf(target_yaw, -grip_cap, grip_cap)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-12.0 * dt))

	# velocity stays put in world space; the body rotates under it
	velocity = fwd * v_long + right * v_lat
	rotate_y(yaw_rate * dt)
	global_position += velocity * dt
	global_position.y = 0.0

	# --- score
	if drifting and speed > 8.0 and absf(slip_deg) > 10.0:
		var pts := speed * absf(slip_deg) * 0.02 * dt
		drift_score += pts
		drift_scored.emit(pts)

	_update_visuals(dt, v_long, v_lat)


func _update_visuals(dt: float, v_long: float, _v_lat: float) -> void:
	_spin_front += v_long / wheel_radius * dt
	if not handbrake:
		_spin_rear += v_long / wheel_radius * dt
	for n in ["Wheel_FL", "Wheel_FR"]:
		if _wheels[n]:
			_wheels[n].rotation = Vector3(_spin_front, steer_angle, 0.0)
	for n in ["Wheel_RL", "Wheel_RR"]:
		if _wheels[n]:
			_wheels[n].rotation = Vector3(_spin_rear, 0.0, 0.0)
	if _model:
		var roll := clampf(yaw_rate * speed * body_roll * 0.1, -0.08, 0.08)
		_model.rotation.z = lerpf(_model.rotation.z, roll, 1.0 - exp(-6.0 * dt))
	if (drifting or handbrake) and speed > 3.0:
		for n in ["Wheel_RL", "Wheel_RR"]:
			if _wheels[n]:
				_lay_skid(n, _wheels[n].global_position)
	else:
		_skid_last.clear()


# ---------------------------------------------------------------- skid marks
func _setup_skids() -> void:
	_skids = MultiMeshInstance3D.new()
	_skids.top_level = true
	_skids.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var quad := PlaneMesh.new()
	quad.size = Vector2(0.28, 1.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.02, 0.02, 0.02, 0.55)
	quad.material = mat
	mm.mesh = quad
	mm.instance_count = SKID_COUNT
	mm.visible_instance_count = 0
	_skids.multimesh = mm
	_skids.custom_aabb = AABB(Vector3(-1000, -1, -1000), Vector3(2000, 2, 2000))
	add_child(_skids)


func _lay_skid(key: String, pos: Vector3) -> void:
	pos.y = 0.01
	if not _skid_last.has(key):
		_skid_last[key] = pos
		return
	var last: Vector3 = _skid_last[key]
	var d := pos.distance_to(last)
	if d < 0.25:
		return
	var mid := (pos + last) * 0.5
	var dir := (pos - last).normalized()
	var b := Basis.looking_at(dir, Vector3.UP) * Basis.from_scale(Vector3(1, 1, d))
	var mm := _skids.multimesh
	mm.set_instance_transform(_skid_next, Transform3D(b, mid))
	_skid_next = (_skid_next + 1) % SKID_COUNT
	mm.visible_instance_count = mini(mm.visible_instance_count + 1, SKID_COUNT)
	_skid_last[key] = pos


# ---------------------------------------------------------------- keyboard
func _read_keyboard(dt: float) -> void:
	var dir := Input.get_axis("steer_right", "steer_left")
	steer_touching = dir != 0.0
	if steer_touching:
		steer_input = move_toward(steer_input, dir, 2.5 * dt)
	else:
		steer_input = rad_to_deg(steer_angle) / max_steer_deg  # follow the self-centring wheel
	throttle = move_toward(throttle, 1.0 if Input.is_action_pressed("throttle") else 0.0, 4.0 * dt)
	brake = move_toward(brake, 1.0 if Input.is_action_pressed("brake") else 0.0, 6.0 * dt)
	handbrake = Input.is_action_pressed("handbrake")
	if Input.is_action_just_pressed("reset_car"):
		reset_car()


static func _setup_keyboard_actions() -> void:
	var map := {
		"steer_left": [KEY_A, KEY_LEFT],
		"steer_right": [KEY_D, KEY_RIGHT],
		"throttle": [KEY_W, KEY_UP],
		"brake": [KEY_S, KEY_DOWN],
		"handbrake": [KEY_SPACE],
		"reset_car": [KEY_R],
	}
	for action in map:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for key in map[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
