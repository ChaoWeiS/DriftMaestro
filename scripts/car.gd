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

const BODY_TEX := preload("res://assets/sprites/car/body.png")
const WHEEL_TEX := preload("res://assets/sprites/car/wheel.png")
const MASK_TEX := preload("res://assets/sprites/car/paint_mask.png")
const SHADOW_TEX := preload("res://assets/sprites/car/shadow.png")
const PAINT_SHADER := preload("res://shaders/car_paint.gdshader")
const SPRITE_PPM := 128.0     ## pixels per metre the sprites were rendered at (car.json)
const PAINT_LUMA := 0.7595    ## car.json paint_luma
## wheel centres in metres (x forward, y to the car's right), from car.json
const WHEEL_POS := {
	"FL": Vector2(1.3016, -0.8055), "FR": Vector2(1.3016, 0.8055),
	"RL": Vector2(-1.0947, -0.8055), "RR": Vector2(-1.0947, 0.8055),
}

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
@export var engine_accel := 13.0        ## m/s² at standstill
@export var max_speed := 50.0           ## m/s (180 km/h)
@export var brake_decel := 24.0
@export var reverse_max := 9.0
@export var rolling_resist := 0.8
@export var air_drag := 0.0035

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

@export_group("Grass")
@export var grass_grip := 0.45       ## tyre grip multiplier off the track
@export var grass_engine := 0.6      ## engine power multiplier off the track
@export var grass_drag := 0.5        ## extra slowing off the track (1/s)

var _wheels := {}
var _body_mat: ShaderMaterial
var _smoke: Array[CPUParticles2D] = []
var _skid_layer: Node2D
var _skid_lines := {}
var _tag: Label


func _ready() -> void:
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
	if v_long > -0.5:
		accel += throttle * engine_accel * (grass_engine if on_grass else 1.0) \
				* (1.0 - clampf(v_long / max_speed, 0.0, 1.0))
	if brake > 0.0:
		if v_long > 0.5:
			accel -= brake * brake_decel
		elif v_long > -reverse_max:
			accel -= brake * engine_accel * 0.5   # brake when stopped = reverse
	if handbrake:
		accel -= signf(v_long) * brake_decel * 0.3
	accel -= signf(v_long) * rolling_resist + v_long * absf(v_long) * air_drag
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
		target_yaw *= oversteer * (1.3 if handbrake else 1.0)
		target_yaw = clampf(target_yaw, -max_drift_yaw, max_drift_yaw)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-3.5 * dt))
	else:
		target_yaw = clampf(target_yaw, -grip_cap, grip_cap)
		yaw_rate = lerpf(yaw_rate, target_yaw, 1.0 - exp(-12.0 * dt))

	# velocity stays put in world space; the body rotates under it
	velocity = fwd * v_long + right * v_lat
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
	var s := METRE / SPRITE_PPM
	var shadow := Sprite2D.new()
	shadow.texture = SHADOW_TEX
	shadow.scale = Vector2(s, s)
	shadow.position = Vector2(0.25, 0.35) * METRE
	add_child(shadow)

	for key in WHEEL_POS:
		var w := Sprite2D.new()
		w.texture = WHEEL_TEX
		w.scale = Vector2(s, s)
		var p: Vector2 = WHEEL_POS[key]
		p.y += wheel_spread * signf(p.y)
		w.position = p * METRE
		w.flip_v = p.y > 0.0   # rim edge faces outward on both sides
		add_child(w)
		_wheels[key] = w

	for key in ["RL", "RR"]:
		var smoke := CPUParticles2D.new()
		smoke.position = _wheels[key].position
		smoke.emitting = false
		smoke.amount = 28
		smoke.lifetime = 0.9
		smoke.local_coords = false
		smoke.direction = Vector2.LEFT
		smoke.spread = 40.0
		smoke.gravity = Vector2.ZERO
		smoke.initial_velocity_min = 8.0
		smoke.initial_velocity_max = 30.0
		smoke.damping_min = 20.0
		smoke.damping_max = 40.0
		smoke.scale_amount_min = 6.0
		smoke.scale_amount_max = 11.0
		var grow := Curve.new()
		grow.add_point(Vector2(0, 0.4))
		grow.add_point(Vector2(1, 1.6))
		smoke.scale_amount_curve = grow
		var fade := Gradient.new()
		fade.set_color(0, Color(0.92, 0.92, 0.92, 0.45))
		fade.set_color(1, Color(0.92, 0.92, 0.92, 0.0))
		smoke.color_ramp = fade
		smoke.show_behind_parent = true
		add_child(smoke)
		_smoke.append(smoke)

	var body := Sprite2D.new()
	body.texture = BODY_TEX
	body.scale = Vector2(s, s)
	_body_mat = ShaderMaterial.new()
	_body_mat.shader = PAINT_SHADER
	_body_mat.set_shader_parameter("paint_mask", MASK_TEX)
	_body_mat.set_shader_parameter("paint_luma", PAINT_LUMA)
	_body_mat.set_shader_parameter("paint_color", paint_color)
	body.material = _body_mat
	add_child(body)


func _update_visuals() -> void:
	_wheels["FL"].rotation = -steer_angle
	_wheels["FR"].rotation = -steer_angle
	var sliding := is_sliding()
	for smoke in _smoke:
		smoke.emitting = sliding and speed > 7.0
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
