extends Camera2D
## TV camera: keeps every car on screen and shows the road ahead of them.
##
## It frames each car plus the spot that car will reach in `lead_secs`, so at
## speed the camera pushes ahead and the cars sit towards the back of the
## screen with the upcoming track revealed. It never shows less than
## `min_view_m` of track (more the faster the leader goes), so the audience
## always sees a good chunk of the circuit, even with one player.

@export var cars_path: NodePath
@export var margin_m := 25.0          ## space around the cars / lookahead points
@export var lead_secs := 1.6          ## how far ahead (in seconds of travel) to show
@export var min_view_m := 110.0       ## smallest view width, when slow
@export var view_per_ms := 2.4        ## extra view width per m/s of the fastest car
@export var min_zoom := 0.05
@export var max_zoom := 0.8
@export var follow_rate := 2.2        ## how quickly the camera moves
@export var zoom_rate := 1.2          ## how quickly it zooms (slower feels calmer)

var _cars: Node2D


func _ready() -> void:
	_cars = get_node(cars_path)


func _process(dt: float) -> void:
	const M := DriftCar.METRE
	var cars := _cars.get_children()
	var box: Rect2
	var fastest := 0.0
	if cars.is_empty():
		# nobody driving yet: show the whole track
		var t: Track = get_parent().track
		if t == null:
			return
		box = Rect2(t.bounds.position * M, t.bounds.size * M)
	else:
		var first: Node2D = cars[0]
		box = Rect2(first.position, Vector2.ZERO)
		for c: DriftCar in cars:
			box = box.expand(c.position)
			box = box.expand(c.position + c.velocity * M * lead_secs)
			fastest = maxf(fastest, c.speed)
		box = box.grow(margin_m * M)
		# never closer than the minimum view (wider when going fast)
		var view := get_viewport_rect().size
		var want_w := (min_view_m + fastest * view_per_ms) * M
		var want_h := want_w * view.y / view.x
		var centre := box.get_center()
		box = box.merge(Rect2(centre - Vector2(want_w, want_h) * 0.5, Vector2(want_w, want_h)))
	var vp := get_viewport_rect().size
	var z := clampf(minf(vp.x / box.size.x, vp.y / box.size.y), min_zoom, max_zoom)
	position = position.lerp(box.get_center(), 1.0 - exp(-follow_rate * dt))
	zoom = zoom.lerp(Vector2(z, z), 1.0 - exp(-zoom_rate * dt))
