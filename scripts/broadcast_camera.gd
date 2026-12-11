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
@export var min_zoom := 0.005           ## far enough out for a 7.5 km mountain road
@export var max_zoom := 0.8
@export var follow_rate := 2.2        ## how quickly the camera moves
@export var zoom_rate := 1.2          ## how quickly it zooms (slower feels calmer)

var _cars: Node2D
## Mouse: wheel zooms (towards the pointer), drag moves the view; the camera then stays where you
## put it until you double-click (double-tap on a touch screen) or a race starts.
## While racing, the game's director picks which cars to frame (see director.gd).
var manual := false
var _drag := false
var _drag_px := 0.0
var _last_tap := -10.0
var _last_tap_pos := Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not is_current():
		return                                  # the track editor has its own camera
	if event is InputEventScreenTouch and event.pressed:
		# a touch screen has no double-click: two quick taps in the same spot
		var now := Time.get_ticks_msec() / 1000.0
		if now - _last_tap < 0.35 and event.position.distance_to(_last_tap_pos) < 60.0:
			manual = false
			_last_tap = -10.0
		else:
			_last_tap = now
			_last_tap_pos = event.position
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			_zoom_at(get_global_mouse_position(), 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15)
			manual = true
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
			manual = false                      # back to following the cars
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			_drag = mb.pressed
			_drag_px = 0.0
	elif event is InputEventMouseMotion and _drag:
		# a tap wobbles a few pixels: only a real drag takes the camera
		_drag_px += (event as InputEventMouseMotion).relative.length()
		if _drag_px > 10.0:
			position -= (event as InputEventMouseMotion).relative / zoom.x
			manual = true


func _zoom_at(point: Vector2, factor: float) -> void:
	var old := zoom.x
	var z := clampf(old * factor, min_zoom, 4.0)
	position = point - (point - position) * (old / z)   # keep the spot under the pointer still
	zoom = Vector2(z, z)


func _ready() -> void:
	_cars = get_node(cars_path)


func _process(dt: float) -> void:
	if manual:
		return
	const M := DriftCar.METRE
	var cars: Array = _cars.get_children()
	var close := false
	var chosen := false
	var game = get_parent()
	if game.get("director") != null:
		var picked: Array = game.director.subject_cars()
		if not picked.is_empty():
			cars = picked                       # the director's shot: just these cars
			close = bool(game.director.shot.close)
			chosen = true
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
		var lead := 0.5 if close else (1.0 if chosen else lead_secs)
		for c: DriftCar in cars:
			box = box.expand(c.position)
			box = box.expand(c.position + c.velocity * M * lead)
			fastest = maxf(fastest, c.speed)
		box = box.grow((5.0 if close else (12.0 if chosen else margin_m)) * M)
		# never closer than the minimum view (wider when going fast)
		var view := get_viewport_rect().size
		var want_w := (min_view_m + fastest * view_per_ms) * M
		if chosen:
			want_w = (28.0 if close else 55.0 + fastest * 0.8) * M     # a closer look at the chosen car(s)
		var want_h := want_w * view.y / view.x
		var centre := box.get_center()
		box = box.merge(Rect2(centre - Vector2(want_w, want_h) * 0.5, Vector2(want_w, want_h)))
	var vp := get_viewport_rect().size
	var z := clampf(minf(vp.x / box.size.x, vp.y / box.size.y), min_zoom, max_zoom)
	position = position.lerp(box.get_center(), 1.0 - exp(-follow_rate * dt))
	zoom = zoom.lerp(Vector2(z, z), 1.0 - exp(-zoom_rate * dt))
