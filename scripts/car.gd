extends Node2D
class_name DriftCar
## Top-down arcade drift car.
##
## Physics runs in metres; the node's position is in pixels (METRE px per m).
## The car keeps its velocity in world space and rotates underneath it, so a
## slip angle (the drift) appears whenever the body turns faster than the tyres
## can pull the velocity round. Grip drops once the slip angle passes
## `drift_slip_deg`, on the handbrake, or on power-over, which lets a slide hold.
##
## The car has no input code of its own: a controller (phone, keyboard, AI)
## calls `set_inputs` every frame.
##
## Axes: rotation 0 = facing right (+X). The car's right side is +90°.

signal drift_scored(points: float)

const METRE := 32.0

const PAINT_SHADER := preload("res://shaders/car_paint.gdshader")
const BODIES_DIR := "res://assets/sprites/cars/"
const DEFAULT_BODY := "ae86"
## The sun, for lighting the body (x right, y down the screen, z up): high in the top left.
const SUN := Vector3(-0.5, -0.42, 0.76)

## Car bodies: each a folder under assets/sprites/cars/ made by tools/add_car.sh
## (body, wheel, paint mask, shadow, normal map, car.json with sizes and wheel positions).
static var _bodies := {}

static func body_data(id: String) -> Dictionary:
	if _bodies.has(id):
		return _bodies[id]
	var dir := BODIES_DIR + id + "/"
	var f := FileAccess.open(dir + "car.json", FileAccess.READ)
	if f == null:
		return body_data(DEFAULT_BODY) if id != DEFAULT_BODY else {}
	var meta = JSON.parse_string(f.get_as_text())
	if typeof(meta) != TYPE_DICTIONARY:
		meta = {}
	var wheels := {}
	var offs: Dictionary = meta.get("wheel_offsets_m", {})
	for k: String in ["FL", "FR", "RL", "RR"]:
		var o = offs.get("Wheel_" + k, [0, 0])
		wheels[k] = Vector2(float(o[0]), float(o[1]))
	var d := {
		"body": load(dir + "body.png"), "wheel": load(dir + "wheel.png"),
		"mask": load(dir + "paint_mask.png"), "shadow": load(dir + "shadow.png"),
		"normal": load(dir + "normal.png") if ResourceLoader.exists(dir + "normal.png") else null,
		"ppm": float(meta.get("pixels_per_metre", 128)), "luma": float(meta.get("paint_luma", 0.76)),
		"wheels": wheels,
	}
	_bodies[id] = d
	return d

# ---------------------------------------------------------------- inputs
## Steering wheel position, -1 (full right) .. +1 (full left).
var steer_input := 0.0
## True while a finger is on the wheel. When false the wheel self-centres.
var steer_touching := false
var throttle := 0.0   ## 0..1, pedal depth
var brake := 0.0      ## 0..1, pedal depth
var handbrake := false

@export var player_name := "Player"
@export var paint_color := Color(1.0, 0.75, 0.1):
	set(c):
		paint_color = c
		if _body_mat:
			_body_mat.set_shader_parameter("paint_color", c)

# ---------------------------------------------------------------- tuning
@export_group("Steering")
@export var max_steer_deg := 38.0
@export var steer_speed := 5.0          ## rad/s the front wheels can turn
@export var self_centre_speed := 2.5    ## rad/s return when let go (scaled by speed)

@export_group("Engine")
## The engine, gearbox, brakes and grip below are set by apply_tune() from cars/cars.json.
@export var brake_decel := 24.0
@export var reverse_max := 9.0
@export var reverse_accel := 6.5
@export var rolling_resist := 0.8
@export var air_drag := 0.0014

@export_group("Grip")
@export var wheelbase := 2.4
@export var grip := 10.0                ## how fast sideways speed is killed (1/s)
@export var drift_grip := 1.4           ## grip while sliding at full throttle
@export var handbrake_grip := 0.5
@export var drift_slip_deg := 11.0      ## slip angle where the tyres let go
@export var regrip_slip_deg := 5.0      ## slip angle where they bite again
@export var oversteer := 1.35           ## extra yaw while drifting
@export var lateral_to_forward := 0.35  ## share of killed side speed kept as forward speed
@export var max_grip_accel := 11.0      ## m/s² sideways the tyres hold before understeering
@export var max_drift_yaw := 2.4        ## rad/s cap on rotation while sliding

@export_group("Look")
@export var wheel_spread := 0.075       ## m the wheels sit outside their real track

# ---------------------------------------------------------------- state
var velocity := Vector2.ZERO     ## m/s, world space
var steer_angle := 0.0           ## rad, + = left
var yaw_rate := 0.0              ## rad/s, + = turning left
var slip_deg := 0.0
var speed := 0.0                 ## m/s
var drifting := false
var drift_score := 0.0
var on_grass := false            ## set by game.gd from the track each step
var frozen := false              ## held still (e.g. during the race countdown)
var slope_accel := 0.0           ## m/s² along the car from the hill (set by game.gd; + = pushed forward)
var impact := 0.0                ## hardest hit (m/s into a wall or car) since last taken, for crash sounds

@export_group("Grass")
@export var grass_grip := 0.45       ## tyre grip multiplier off the track
@export var grass_engine := 0.6      ## engine power multiplier off the track
@export var grass_drag := 0.5        ## extra slowing off the track (1/s)

# ---------------------------------------------------------------- car type, gearbox, tuning
const CARS_FILE := "res://cars/cars.json"
static var _cars_data: Dictionary = {}

var car_type_id := "street"
var tune := {}                         ## gearing / brakes / downforce, 0..1
var gear_ratios: Array[float] = [3.4, 2.2, 1.6, 1.25, 1.0]
var final_drive := 5.6
var wheel_radius := 0.33
var engine_power := 0.75
var traction := 13.5
var shift_time := 0.12
var torque_curve: Array[Vector2] = []  ## (rpm, share of peak torque)
var redline := 7500.0
var idle_rpm := 900.0
var cylinders := 4
var turbo := 0.7                       ## turbo sound level (0 = none)
var sound_top := 3300.0               ## engine sound: redline plays as this rpm of the recording
var brake_curve := 1.0                 ## pedal response: >1 smooth, <1 sharp
var drive := "rwd"                     ## drivetrain: rwd / fwd / awd (cars.json common.drivetrains)
var drive_traction := 1.0
var power_over_throttle := 0.85
var power_over_steer := 0.5
var drift_throttle_grip := 1.0
var power_push := 0.0
var drive_oversteer := 1.0
var grip_mul := 1.0
var gear := 1                          ## forward gear, 1..n
var rpm := 900.0                       ## what the rev counter and engine sound show
var _shift_left := 0.0
var engine_brake := 2.2              ## off-throttle slowing at the redline (m/s²), more in low gears
var _tuned := false

var body_id := DEFAULT_BODY
var _wheels := {}
var _visuals: Array[Node] = []     # everything _build_visuals made (rebuilt when the body changes)
var _body_sprite: Sprite2D
var _shadow: Sprite2D
var _shadow_base := Vector2.ZERO
var _roll := 0.0                   ## body lean (rad): + = leaning to the car's right
var _pitch := 0.0                  ## + = nose down (braking)
var _prev_v_long := 0.0
var _body_mat: ShaderMaterial
var _smoke: Array[CPUParticles2D] = []
var _skid_layer: Node2D
var _skid_lines := {}
var _tag: Label


func _ready() -> void:
	if not _tuned:
		apply_tune("street", {})
	_build_visuals()
	_skid_layer = get_tree().get_first_node_in_group("skid_layer")
	_tag = Label.new()
	_tag.top_level = true
	_tag.text = player_name
	_tag.add_theme_font_size_override("font_size", 22)
	_tag.add_theme_color_override("font_color", paint_color.lightened(0.35))
	_tag.add_theme_constant_override("outline_size", 6)
	_tag.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	add_child(_tag)


func _process(_dt: float) -> void:
	# name tag under the car, same size on screen however far the camera zooms out
	var cam := get_viewport().get_camera_2d()
	var z := cam.zoom.x if cam else 1.0
	_tag.scale = Vector2.ONE / z
	_tag.position = global_position + Vector2(-_tag.size.x * 0.5 / z, 2.4 * METRE)


## Feed inputs from any controller (phone, keyboard, AI).
func set_inputs(p_steer: float, p_touching: bool, p_throttle: float, p_brake: float, p_handbrake: bool) -> void:
	steer_input = clampf(p_steer, -1.0, 1.0)
	steer_touching = p_touching
	throttle = clampf(p_throttle, 0.0, 1.0)
	brake = clampf(p_brake, 0.0, 1.0)
	handbrake = p_handbrake


static func cars_data() -> Dictionary:
	if _cars_data.is_empty():
		var f := FileAccess.open(CARS_FILE, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if typeof(d) == TYPE_DICTIONARY:
				_cars_data = d
	return _cars_data


static func car_type(id: String) -> Dictionary:
	var types: Array = cars_data().get("types", [])
	for t in types:
		if String(t.get("id", "")) == id:
			return t
	return types[0] if not types.is_empty() else {}


static func _span(pair: Variant, x: float, fallback: float) -> float:
	if typeof(pair) != TYPE_ARRAY or (pair as Array).size() < 2:
		return fallback
	return lerpf(float(pair[0]), float(pair[1]), x)


## Set the car type and the player's tuning (sliders 0..1); missing values use the type's defaults.
func apply_tune(type_id: String, p_tune: Dictionary) -> void:
	_tuned = true
	var c: Dictionary = cars_data().get("common", {})
	var ty := car_type(type_id)
	car_type_id = String(ty.get("id", "street"))
	tune = (ty.get("tune", {}) as Dictionary).duplicate()
	for k: String in ["gearing", "brakes", "downforce"]:
		if p_tune.has(k):
			tune[k] = clampf(float(p_tune[k]), 0.0, 1.0)
	var drivetrains: Dictionary = c.get("drivetrains", {})
	for b in cars_data().get("bodies", []):     # the body's real layout (AE86 RWD, Civic FWD, R34 AWD...)
		if String(b.get("id", "")) == String(p_tune.get("body", body_id)) and drivetrains.has(String(b.get("drive", ""))):
			tune["drive"] = String(b.drive)
	if p_tune.has("drive") and drivetrains.has(String(p_tune.drive)):
		tune["drive"] = String(p_tune.drive)
	drive = String(tune.get("drive", "rwd"))
	var want_body := String(p_tune.get("body", body_id))
	if want_body != body_id and not body_data(want_body).is_empty():
		body_id = want_body
		if not _visuals.is_empty():
			_build_visuals()
	var dt: Dictionary = drivetrains.get(drive, {})
	drive_traction = float(dt.get("traction", 1.0))
	power_over_throttle = float(dt.get("power_over_throttle", 0.85))
	power_over_steer = float(dt.get("power_over_steer", 0.5))
	drift_throttle_grip = float(dt.get("drift_throttle_grip", 1.0))
	power_push = float(dt.get("push", 0.0))
	drive_oversteer = float(dt.get("oversteer", 1.0))
	var gearing := float(tune.get("gearing", 0.5))
	var brakes := float(tune.get("brakes", 0.5))
	var downforce := float(tune.get("downforce", 0.4))
	gear_ratios.clear()
	for x in c.get("ratios", [3.4, 2.2, 1.6, 1.25, 1.0]):
		gear_ratios.append(float(x))
	torque_curve.clear()
	for pt in c.get("torque", [[0, 1.0], [10000, 1.0]]):
		torque_curve.append(Vector2(float(pt[0]), float(pt[1])))
	wheel_radius = float(c.get("wheel_radius", 0.33))
	final_drive = _span(c.get("final_drive"), gearing, 5.6)
	engine_brake = float(c.get("engine_brake", 2.2))
	engine_power = float(c.get("power", 0.75)) * float(ty.get("power", 1.0))
	traction = float(c.get("traction", 13.5))
	shift_time = float(c.get("shift_time", 0.12))
	brake_decel = _span(c.get("brake_decel"), brakes, 24.0)
	brake_curve = _span(c.get("brake_curve"), brakes, 1.0)
	grip_mul = _span(c.get("downforce_grip"), downforce, 1.0) * float(ty.get("grip", 1.0))
	air_drag = float(c.get("air_drag", 0.0014)) * _span(c.get("downforce_drag"), downforce, 1.0)
	grip = 10.0 * grip_mul
	max_grip_accel = 11.0 * grip_mul
	drift_grip = float(ty.get("drift_grip", 1.4))
	drift_slip_deg = float(ty.get("drift_slip", 11.0))
	oversteer = float(ty.get("oversteer", 1.35))
	max_drift_yaw = float(ty.get("max_drift_yaw", 2.4))
	redline = float(ty.get("redline", 7500))
	idle_rpm = float(ty.get("idle", 900))
	cylinders = int(ty.get("cylinders", 4))
	sound_top = float(ty.get("sound_top", 3300))
	turbo = float(ty.get("turbo", 0.7))
	gear = 1
	rpm = idle_rpm


func _torque(r: float) -> float:
	if torque_curve.is_empty():
		return 1.0
	for i in range(1, torque_curve.size()):
		var b: Vector2 = torque_curve[i]
		if r <= b.x:
			var a: Vector2 = torque_curve[i - 1]
			return lerpf(a.y, b.y, (r - a.x) / maxf(1.0, b.x - a.x))
	return torque_curve[torque_curve.size() - 1].y


## Engine speed the road wheels would give in the current gear.
func _wheel_rpm(v_long: float) -> float:
	return absf(v_long) * 60.0 / (TAU * wheel_radius) * gear_ratios[gear - 1] * final_drive


## Engine braking: lifting off slows the car through the gearbox, harder at high revs and in low gears.
func _engine_braking(v_long: float) -> float:
	if v_long < 2.0 or _shift_left > 0.0:
		return 0.0
	var rev := clampf(_wheel_rpm(v_long) / redline, 0.0, 1.1)
	return engine_brake * (1.0 - throttle) * rev * gear_ratios[gear - 1] * final_drive / 4.0


## Forward push from the engine at full throttle (m/s²), limited by what the tyres can put down.
func _drive_accel(v_long: float, gm: float) -> float:
	if _shift_left > 0.0:
		return 0.0
	var wr := _wheel_rpm(v_long)
	if wr >= redline:
		return 0.0   # rev limiter
	return minf(traction * drive_traction * gm * grip_mul,
			engine_power * _torque(maxf(wr, idle_rpm)) * gear_ratios[gear - 1] * final_drive)


## Automatic gearbox, and the engine speed shown on the rev counter / heard.
func _update_gearbox(dt: float, v_long: float) -> void:
	if _shift_left > 0.0:
		_shift_left -= dt
	var wr := _wheel_rpm(v_long)
	if _shift_left <= 0.0:
		var lower := wr * gear_ratios[maxi(gear - 2, 0)] / gear_ratios[gear - 1] if gear > 1 else 0.0
		# gentle on the gas: shift up early; floored: hold each gear to the redline
		var up_at := lerpf(redline * 0.32, redline - 250.0, clampf(throttle * 1.25, 0.0, 1.0))
		if gear < gear_ratios.size() and wr > up_at:
			gear += 1
			_shift_left = shift_time
		elif gear > 1 and (wr < redline * 0.17 or (throttle > 0.9 and wr < redline * 0.6 and lower < redline - 700.0)):
			gear -= 1                        # coasting down, or kickdown when you floor it
			_shift_left = shift_time * 0.6
	_settle_rpm(dt, _engine_target(v_long))


## Engine speed: the wheels' speed in gear, plus a flare when you press the gas (like an
## automatic's torque converter): flooring it sends the revs up straight away.
func _engine_target(v_long: float) -> float:
	var wr := _wheel_rpm(v_long)
	var flare := throttle * (2600.0 if drifting else 1800.0) * clampf(1.0 - wr / redline, 0.25, 1.0)
	var target := wr + flare
	if gear == 1 and absf(v_long) < 6.0:   # pulling away
		target = maxf(target, idle_rpm + throttle * 3800.0 * (1.0 - absf(v_long) / 6.0))
	return target


func _settle_rpm(dt: float, target: float) -> void:
	target = clampf(target, idle_rpm, redline)
	rpm = lerpf(rpm, target, 1.0 - exp(-(16.0 if target > rpm else 8.0) * dt))   # quick to rise, a bit slower to fall
	if throttle > 0.5 and rpm > redline - 80.0:
		rpm -= randf() * 300.0   # bouncing off the limiter


func add_impact(v: float) -> void:
	impact = maxf(impact, v)


## The hardest hit since the last call (and forget it).
func take_impact() -> float:
	var v := impact
	impact = 0.0
	return v


## How hard the tyres are squealing, 0..1 (sliding, quick, on tarmac).
func squeal() -> float:
	if on_grass or frozen:
		return 0.0
	var slide := clampf((absf(slip_deg) - 6.0) / 25.0, 0.0, 1.0)
	if handbrake:
		slide = maxf(slide, 0.6)
	return slide * clampf((speed - 3.0) / 12.0, 0.0, 1.0)


## Gear for the dashboard: "R" when rolling backwards.
func gear_label() -> String:
	return "R" if velocity.dot(forward()) < -0.5 else str(gear)


func forward() -> Vector2:
	return Vector2.RIGHT.rotated(rotation)


## Advance the car by dt seconds. Called by game.gd every rendered frame
## (in small sub-steps), so motion is smooth at any screen refresh rate.
func step(dt: float) -> void:
	if frozen:
		velocity = Vector2.ZERO
		yaw_rate = 0.0
		speed = 0.0
		drifting = false
		gear = 1
		_settle_rpm(dt, idle_rpm + throttle * (redline * 0.92 - idle_rpm))   # revving on the grid
		_update_visuals()
		return
	var fwd := forward()
	var right := fwd.orthogonal() * -1.0   # +90° = the car's right side (y points down)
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
	var gm := grass_grip if on_grass else 1.0
	_update_gearbox(dt, v_long)
	if v_long > -0.5:
		accel += throttle * _drive_accel(v_long, gm) * (grass_engine if on_grass else 1.0)
	if brake > 0.0:
		if v_long > 0.5:
			accel -= pow(brake, brake_curve) * brake_decel
		elif v_long > -reverse_max:
			accel -= brake * reverse_accel   # brake when stopped = reverse
	if handbrake:
		accel -= signf(v_long) * brake_decel * 0.3
	accel -= signf(v_long) * rolling_resist + v_long * absf(v_long) * air_drag
	accel -= _engine_braking(v_long)
	accel += slope_accel             # downhill helps, uphill drags
	if on_grass:
		accel -= v_long * grass_drag
	var new_long := v_long + accel * dt
	if signf(new_long) != signf(v_long) and throttle == 0.0 and brake == 0.0:
		new_long = 0.0   # don't roll backwards from friction alone
	v_long = new_long

	# --- slip angle and grip
	var slip := atan2(v_lat, maxf(absf(v_long), 0.5))
	slip_deg = rad_to_deg(slip)
	var target_yaw := v_long * tan(steer_angle) / wheelbase
	var grip_cap := max_grip_accel * gm / maxf(absf(v_long), 1.0)
	# flooring it at big lock asks more than the driven tyres can give: on a RWD (or AWD) car the
	# rear breaks loose; a FWD car can't power-oversteer
	var power_over := throttle > power_over_throttle and absf(steer_input) > power_over_steer and v_long > 8.0 \
			and absf(target_yaw) > grip_cap
	grip_cap *= 1.0 - power_push * throttle   # front-driven: pushes wide on power (understeer)
	if not drifting and (absf(slip_deg) > drift_slip_deg or (handbrake and speed > 4.0) or power_over):
		drifting = true
	elif drifting and absf(slip_deg) < regrip_slip_deg and not handbrake:
		drifting = false

	var g := grip
	if handbrake:
		g = handbrake_grip
	elif drifting:
		# RWD: throttle keeps the rear loose; lifting off lets it bite back.
		# FWD / AWD: throttle pulls the car straight instead.
		g = lerpf(grip * 0.5, drift_grip * drift_throttle_grip, throttle)
	g *= gm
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
		target_yaw *= oversteer * drive_oversteer * (1.3 if handbrake else 1.0)
		target_yaw = clampf(target_yaw, -max_drift_yaw, max_drift_yaw)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-3.5 * dt))
	else:
		target_yaw = clampf(target_yaw, -grip_cap, grip_cap)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-12.0 * dt))

	# velocity stays put in world space; the body rotates under it
	velocity = fwd * v_long + right * v_lat

	# body movement for the lighting: lean out of the turn, dive under braking, squat on power
	var lat_g := v_long * yaw_rate                      # + = turning left
	var long_g := (v_long - _prev_v_long) / maxf(dt, 0.0001)
	_prev_v_long = v_long
	var k := 1.0 - exp(-6.0 * dt)
	_roll = lerpf(_roll, clampf(lat_g * 0.007, -0.1, 0.1), k)
	_pitch = lerpf(_pitch, clampf(-long_g * 0.008, -0.07, 0.08), k)
	rotation -= yaw_rate * dt          # + yaw = left = counter-clockwise on screen
	position += velocity * METRE * dt

	# --- score
	if drifting and speed > 8.0 and absf(slip_deg) > 10.0:
		var pts := speed * absf(slip_deg) * 0.02 * dt
		drift_score += pts
		drift_scored.emit(pts)

	_update_visuals()


# ---------------------------------------------------------------- visuals
func _build_visuals() -> void:
	for v in _visuals:                 # a different body: start again
		v.queue_free()
	_visuals.clear()
	_wheels.clear()
	_smoke.clear()
	var art := body_data(body_id)
	var s := METRE / float(art.ppm)
	var shadow := Sprite2D.new()
	shadow.texture = art.shadow
	shadow.scale = Vector2(s, s)
	add_child(shadow)
	_visuals.append(shadow)
	_shadow = shadow

	var wheel_pos: Dictionary = art.wheels
	for key in wheel_pos:
		var w := Sprite2D.new()
		w.texture = art.wheel
		w.scale = Vector2(s, s)
		var p: Vector2 = wheel_pos[key]
		p.y += wheel_spread * signf(p.y)
		w.position = p * METRE
		w.flip_v = p.y > 0.0   # rim edge faces outward on both sides
		add_child(w)
		_visuals.append(w)
		_wheels[key] = w

	for key in ["RL", "RR"]:
		var smoke := CPUParticles2D.new()
		smoke.position = _wheels[key].position
		smoke.emitting = false
		smoke.amount = 48
		smoke.lifetime = 1.3
		smoke.texture = _puff_texture()
		smoke.local_coords = false
		smoke.direction = Vector2.LEFT
		smoke.spread = 40.0
		smoke.gravity = Vector2.ZERO
		smoke.initial_velocity_min = 20.0
		smoke.initial_velocity_max = 60.0
		smoke.damping_min = 40.0
		smoke.damping_max = 80.0
		smoke.scale_amount_min = 0.45     # the puff texture is 64 px: ~0.9 m across at first
		smoke.scale_amount_max = 0.7
		var grow := Curve.new()
		grow.max_value = 3.0
		grow.add_point(Vector2(0, 1.0))
		grow.add_point(Vector2(1, 3.0))
		smoke.scale_amount_curve = grow
		var fade := Gradient.new()
		fade.set_color(0, Color(0.93, 0.93, 0.95, 0.5))
		fade.set_color(1, Color(0.92, 0.92, 0.92, 0.0))
		smoke.color_ramp = fade
		smoke.show_behind_parent = true
		add_child(smoke)
		_visuals.append(smoke)
		_smoke.append(smoke)

	var body := Sprite2D.new()
	body.texture = art.body
	body.scale = Vector2(s, s)
	_body_mat = ShaderMaterial.new()
	_body_mat.shader = PAINT_SHADER
	_body_mat.set_shader_parameter("paint_mask", art.mask)
	_body_mat.set_shader_parameter("paint_luma", art.luma)
	_body_mat.set_shader_parameter("paint_color", paint_color)
	if art.normal:
		_body_mat.set_shader_parameter("normal_map", art.normal)
	_body_mat.set_shader_parameter("use_normals", 1.0 if art.normal else 0.0)
	body.material = _body_mat
	add_child(body)
	_visuals.append(body)
	_body_sprite = body
	_update_light()


## Lighting and body movement: the sun turned into the car's own frame and tilted by the
## body's lean (cornering) and pitch (braking / accelerating); the shadow falls away from the sun.
func _update_light() -> void:
	if _body_mat == null:
		return
	var sun2 := Vector2(SUN.x, SUN.y).rotated(-rotation)
	var l := Vector3(sun2.x, sun2.y, SUN.z)
	# the body's tilt, applied to the light the opposite way
	var cr := cos(_roll)
	var sr := sin(_roll)
	l = Vector3(l.x, l.y * cr - l.z * sr, l.y * sr + l.z * cr)
	var cp := cos(_pitch)
	var sp := sin(_pitch)
	l = Vector3(l.x * cp - l.z * sp, l.y, l.x * sp + l.z * cp)
	_body_mat.set_shader_parameter("sun_local", l)
	# shadow: away from the sun, shifted a little more by the lean and pitch
	var away := Vector2(-SUN.x, -SUN.y).normalized() * 0.42
	_shadow.position = (away.rotated(-rotation) + Vector2(-_pitch, _roll) * 1.4) * METRE
	# the body itself shifts a touch towards the side it leans to
	_body_sprite.position = Vector2(-_pitch, _roll) * 0.5 * METRE


static var _puff: Texture2D

## A soft round puff for the tyre smoke (plain particles are hard little squares).
static func _puff_texture() -> Texture2D:
	if _puff == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 64
		t.height = 64
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_puff = t
	return _puff


func _update_visuals() -> void:
	_update_light()
	_wheels["FL"].rotation = -steer_angle
	_wheels["FR"].rotation = -steer_angle
	var sliding := is_sliding()
	for smoke in _smoke:
		smoke.emitting = sliding and speed > 5.0
	_lay_skids(sliding)


func is_sliding() -> bool:
	return (drifting or handbrake) and speed > 4.0


# ---------------------------------------------------------------- skid marks
const MAX_SKID_LINES := 160

func _lay_skids(sliding: bool) -> void:
	if _skid_layer == null:
		return
	for key in ["RL", "RR"]:
		var pos: Vector2 = _wheels[key].global_position
		if not sliding:
			_skid_lines.erase(key)
			continue
		var line = _skid_lines.get(key)   # untyped: may hold a freed line
		if line == null or not is_instance_valid(line) or line.get_point_count() > 120:
			line = Line2D.new()
			line.width = 0.22 * METRE
			line.default_color = Color(0.05, 0.05, 0.05, 0.35)
			line.joint_mode = Line2D.LINE_JOINT_ROUND
			_skid_layer.add_child(line)
			_skid_lines[key] = line
			line.add_point(pos)
			while _skid_layer.get_child_count() > MAX_SKID_LINES:
				_skid_layer.get_child(0).free()
			continue
		if pos.distance_to(line.get_point_position(line.get_point_count() - 1)) > 0.3 * METRE:
			line.add_point(pos)
