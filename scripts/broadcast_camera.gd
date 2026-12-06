extends Camera3D
## TV "broadcast" camera: high, angled view that keeps a fixed orientation
## (it does not spin with the car) and leads the car in its direction of travel.
## Later: frame every car at once and cut to close-ups of big drifts.

@export var target_path: NodePath
@export var offset := Vector3(0.0, 32.0, -20.0)
@export var lead := 0.6          ## seconds of velocity to look ahead
@export var follow_rate := 3.0

var _target: Node3D
var _focus := Vector3.ZERO


func _ready() -> void:
	_target = get_node_or_null(target_path)
	if _target:
		_focus = _target.global_position
		global_position = _focus + offset
		look_at(_focus, Vector3.UP)


func _process(dt: float) -> void:
	if _target == null:
		return
	var vel: Vector3 = _target.get("velocity") if "velocity" in _target else Vector3.ZERO
	var want := _target.global_position + vel * lead
	_focus = _focus.lerp(want, 1.0 - exp(-follow_rate * dt))
	global_position = _focus + offset
	look_at(_focus, Vector3.UP)
