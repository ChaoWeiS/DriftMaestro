extends Node2D
## Runs a session: spawns a car per player, feeds it inputs, handles car-to-car
## bumps and the arena walls.
##
## Players come from controllers. Each controller has an id and calls
## `add_player`, then `set_player_input` every frame, and `remove_player`
## when it leaves. Keyboard players are built in for testing; the phone
## controller (via the relay server) will use the same three calls.

const ARENA := Rect2(0, 0, 160, 100)      # metres
const PALETTE := [
	Color(1.0, 0.75, 0.1), Color(0.9, 0.12, 0.15), Color(0.12, 0.45, 0.95), Color(0.15, 0.8, 0.3),
	Color(0.65, 0.25, 0.9), Color(1.0, 0.45, 0.05), Color(0.1, 0.8, 0.85), Color(0.95, 0.4, 0.7),
	Color(0.95, 0.95, 0.95), Color(0.2, 0.2, 0.22),
]

@onready var cars_root: Node2D = $Cars
@onready var hud: Label = $HUD/Scores

var players := {}   # id -> {car, name}

# keyboard test players: id -> key map
const KEYBOARD := {
	"kb1": {"left": KEY_A, "right": KEY_D, "gas": KEY_W, "brake": KEY_S, "hand": KEY_SPACE, "name": "Keys WASD"},
	"kb2": {"left": KEY_LEFT, "right": KEY_RIGHT, "gas": KEY_UP, "brake": KEY_DOWN, "hand": KEY_ENTER, "name": "Keys Arrows"},
}
var _kb_state := {}   # id -> {steer, throttle, brake}


func _ready() -> void:
	pass   # players arrive from phones (net_host.gd) or the keyboard (F1 / F2)


# ---------------------------------------------------------------- players
func add_player(id: String, player_name: String, color: Variant = null) -> DriftCar:
	if players.has(id):
		return players[id].car
	var car := DriftCar.new()
	car.player_name = player_name
	car.paint_color = color if color != null else _free_colour()
	car.position = _free_spawn() * DriftCar.METRE
	cars_root.add_child(car)
	players[id] = {"car": car, "name": player_name}
	return car


func _free_colour() -> Color:
	for c in PALETTE:
		var used := false
		for p in players.values():
			if p.car.paint_color.is_equal_approx(c):
				used = true
				break
		if not used:
			return c
	return Color.from_hsv(randf(), 0.75, 0.95)


func remove_player(id: String) -> void:
	if not players.has(id):
		return
	players[id].car.queue_free()
	players.erase(id)
	_kb_state.erase(id)


func set_player_input(id: String, steer: float, touching: bool, throttle: float, brake: float, handbrake: bool) -> void:
	if players.has(id):
		players[id].car.set_inputs(steer, touching, throttle, brake, handbrake)


func _free_spawn() -> Vector2:
	# first start box with no car near it
	for slot in 10:
		var p := Vector2(20 + (slot % 5) * 9, 20 + (slot / 5) * 8)
		var clear := true
		for other in players.values():
			if other.car.position.distance_to(p * DriftCar.METRE) < 4.0 * DriftCar.METRE:
				clear = false
				break
		if clear:
			return p
	return Vector2(randf_range(15, 145), randf_range(15, 85))


func reset_all() -> void:
	var slot := 0
	for id in players:
		var car: DriftCar = players[id].car
		car.position = Vector2(20 + (slot % 5) * 9, 20 + (slot / 5) * 8) * DriftCar.METRE
		car.rotation = 0.0
		car.velocity = Vector2.ZERO
		car.yaw_rate = 0.0
		car.drift_score = 0.0
		slot += 1


# ---------------------------------------------------------------- frame
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F1:
				if players.has("kb1"):
					remove_player("kb1")
				else:
					add_player("kb1", KEYBOARD.kb1.name)
			KEY_F2:
				if players.has("kb2"):
					remove_player("kb2")
				else:
					add_player("kb2", KEYBOARD.kb2.name)
			KEY_R:
				reset_all()


const MAX_STEP := 1.0 / 120.0

func _process(dt: float) -> void:
	# Simulate every rendered frame (split into small steps) rather than at a
	# fixed physics rate: no stepping/judder on 120-144 Hz screens.
	dt = minf(dt, 0.1)
	_read_keyboards(dt)
	var n := maxi(1, ceili(dt / MAX_STEP))
	var h := dt / n
	for i in n:
		for car: DriftCar in cars_root.get_children():
			car.step(h)
		_collide_cars()
		_walls()
	_update_scores()


func _update_scores() -> void:
	var lines: PackedStringArray = []
	var ranked := players.values()
	ranked.sort_custom(func(a, b): return a.car.drift_score > b.car.drift_score)
	for p in ranked:
		var car: DriftCar = p.car
		lines.append("%s   %d   %s" % [p.name, roundi(car.drift_score), "DRIFT!" if car.drifting else ""])
	hud.text = "\n".join(lines)


func _read_keyboards(dt: float) -> void:
	for id in KEYBOARD:
		if not players.has(id):
			continue
		var k: Dictionary = KEYBOARD[id]
		var st: Dictionary = _kb_state.get(id, {"steer": 0.0, "throttle": 0.0, "brake": 0.0})
		var dir := (1.0 if Input.is_physical_key_pressed(k.left) else 0.0) \
				- (1.0 if Input.is_physical_key_pressed(k.right) else 0.0)
		var touching := dir != 0.0
		var car: DriftCar = players[id].car
		if touching:
			st.steer = move_toward(st.steer, dir, 2.5 * dt)
		else:
			st.steer = rad_to_deg(car.steer_angle) / car.max_steer_deg   # follow the self-centring wheel
		st.throttle = move_toward(st.throttle, 1.0 if Input.is_physical_key_pressed(k.gas) else 0.0, 4.0 * dt)
		st.brake = move_toward(st.brake, 1.0 if Input.is_physical_key_pressed(k.brake) else 0.0, 6.0 * dt)
		_kb_state[id] = st
		car.set_inputs(st.steer, touching, st.throttle, st.brake, Input.is_physical_key_pressed(k.hand))


# ---------------------------------------------------------------- bumping
const CAR_CIRCLES: Array[Vector2] = [Vector2(1.25, 0.0), Vector2(-1.25, 0.0)]   # metres, along the car
const CAR_RADIUS := 0.95
const BOUNCE := 0.35

func _collide_cars() -> void:
	var cars: Array = cars_root.get_children()
	for i in cars.size():
		for j in range(i + 1, cars.size()):
			var a: DriftCar = cars[i]
			var b: DriftCar = cars[j]
			if a.position.distance_to(b.position) > 6.0 * DriftCar.METRE:
				continue
			for ca: Vector2 in CAR_CIRCLES:
				for cb: Vector2 in CAR_CIRCLES:
					var pa := a.position / DriftCar.METRE + ca.rotated(a.rotation)
					var pb := b.position / DriftCar.METRE + cb.rotated(b.rotation)
					var d := pb - pa
					var dist := d.length()
					if dist >= CAR_RADIUS * 2.0 or dist < 0.0001:
						continue
					var n := d / dist
					var push := (CAR_RADIUS * 2.0 - dist) * 0.5
					a.position -= n * push * DriftCar.METRE
					b.position += n * push * DriftCar.METRE
					var rel := (b.velocity - a.velocity).dot(n)
					if rel < 0.0:
						var impulse := -(1.0 + BOUNCE) * rel * 0.5
						a.velocity -= n * impulse
						b.velocity += n * impulse
						# a knock unsettles both cars a little
						a.yaw_rate += randf_range(-0.6, 0.6)
						b.yaw_rate += randf_range(-0.6, 0.6)


func _walls() -> void:
	for car: DriftCar in cars_root.get_children():
		var p := car.position / DriftCar.METRE
		if p.x < ARENA.position.x + 1.5 or p.x > ARENA.end.x - 1.5:
			p.x = clampf(p.x, ARENA.position.x + 1.5, ARENA.end.x - 1.5)
			car.velocity.x *= -0.4
		if p.y < ARENA.position.y + 1.5 or p.y > ARENA.end.y - 1.5:
			p.y = clampf(p.y, ARENA.position.y + 1.5, ARENA.end.y - 1.5)
			car.velocity.y *= -0.4
		car.position = p * DriftCar.METRE
