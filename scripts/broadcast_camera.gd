extends Camera2D
## TV camera: keeps every car on screen, zooming out as they spread apart.

@export var cars_path: NodePath
@export var margin_m := 18.0
@export var min_zoom := 0.06
@export var max_zoom := 1.1
@export var follow_rate := 2.5

var _cars: Node2D


func _ready() -> void:
	_cars = get_node(cars_path)


func _process(dt: float) -> void:
	var cars := _cars.get_children()
	var box: Rect2
	if cars.is_empty():
		# nobody driving yet: show the whole track
		var t: Track = get_parent().track
		if t == null:
			return
		box = Rect2(t.bounds.position * DriftCar.METRE, t.bounds.size * DriftCar.METRE)
	else:
		var first: Node2D = cars[0]
		box = Rect2(first.position, Vector2.ZERO)
		for c: DriftCar in cars:
			box = box.expand(c.position + c.velocity * DriftCar.METRE * 0.4)
			box = box.expand(c.position)
		box = box.grow(margin_m * DriftCar.METRE)
	var view := get_viewport_rect().size
	var z := clampf(minf(view.x / box.size.x, view.y / box.size.y), min_zoom, max_zoom)
	var t := 1.0 - exp(-follow_rate * dt)
	position = position.lerp(box.get_center(), t)
	zoom = zoom.lerp(Vector2(z, z), t)
