extends Control
class_name MiniMap
## TV mini-map: the whole track (north up), every car as a dot in its colour; in single
## player your car is ringed in white. Top-right corner, moved left while the join panel shows.
## Zoomed mode (like the phone's): ~700 m round your car (single player) or the race leader,
## turning with it so the road ahead is up. Long roads start zoomed; click the map or press M
## to switch, and the choice is remembered for long and short tracks separately.

const SIZE := 300.0
var game: Node                      # game.gd
var _track: Track
var _line := PackedVector2Array()
var _k := 1.0
var _off := Vector2.ZERO
var zoomed := false
const AHEAD := 420.0                 # metres shown above the followed car when zoomed
const LONG_TRACK := 2500.0           # longer than this: starts zoomed
const PREFS := "user://minimap.cfg"


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	tooltip_text = ""
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = Vector2(SIZE, SIZE)


func _process(_dt: float) -> void:
	var t: Track = game.track
	visible = t != null and game.mode != "" and not game.players.is_empty()
	if not visible:
		return
	if t != _track:
		_build(t)
	# keep clear of the join panel (top right) while it's showing
	var panel_w := 0.0
	var net = game.get_node_or_null("NetHost")
	if net and net.get("_panel") and net._panel.visible:
		panel_w = 300.0
	position = Vector2(get_parent().get_viewport().get_visible_rect().size.x - SIZE * scale.x - 24.0 - panel_w, 24.0)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_toggle()
		accept_event()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_M:
		_toggle()


func _toggle() -> void:
	zoomed = not zoomed
	var cf := ConfigFile.new()
	cf.load(PREFS)
	cf.set_value("minimap", _kind(), zoomed)
	cf.save(PREFS)
	queue_redraw()


func _kind() -> String:
	return "long" if _track and _track.length > LONG_TRACK else "short"


func _build(t: Track) -> void:
	_track = t
	var cf := ConfigFile.new()
	cf.load(PREFS)
	zoomed = bool(cf.get_value("minimap", _kind(), t.length > LONG_TRACK))
	_line.clear()
	var b := t.bounds
	var pad := 18.0
	_k = minf((SIZE - 2 * pad) / b.size.x, (SIZE - 2 * pad) / b.size.y)
	_off = Vector2(SIZE, SIZE) * 0.5 - b.get_center() * _k
	for i in range(0, t.pts.size(), 2):
		_line.append(_off + t.pts[i] * _k)
	if t.open:
		_line.append(_off + t.pts[t.pts.size() - 1] * _k)
	else:
		_line.append(_line[0])


func _draw() -> void:
	if _track == null:
		return
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.04, 0.05, 0.07, 0.55)
	bg.set_corner_radius_all(16)
	draw_style_box(bg, Rect2(Vector2.ZERO, Vector2(SIZE, SIZE)))
	if zoomed and _focus():
		_draw_zoomed(_focus())
		return
	draw_polyline(_line, Color(0, 0, 0, 0.6), 9.0, true)
	draw_polyline(_line, Color(0.92, 0.93, 0.96, 0.95), 4.5, true)
	draw_circle(_off + _track.pose_at(_track.start_dist()).origin * _k, 6.0, Color(0.2, 0.83, 0.6))
	if _track.open:
		draw_circle(_off + _track.pose_at(_track.finish_dist()).origin * _k, 6.0, Color(0.96, 0.25, 0.37))
	var mine: DriftCar = _followed()            # on the TV: the car the camera is on, picked out
	for id in game.players:
		var car: DriftCar = game.players[id].car
		if game.has_method("local_car") and car == game.local_car():
			mine = car
		if car == mine:
			continue
		var p := _off + car.position / DriftCar.METRE * _k
		draw_circle(p, 8.0, Color(0, 0, 0, 0.7))
		draw_circle(p, 6.0, car.paint_color)
	if mine:                                   # you: bigger, ringed in white, on top
		var p := _off + mine.position / DriftCar.METRE * _k
		draw_circle(p, 11.0, Color.WHITE)
		draw_circle(p, 8.0, mine.paint_color)


## The car the zoomed map follows: yours in single player; on the TV, the car the camera is
## following (the director's shot); else the race leader.
func _focus() -> DriftCar:
	if game.players.is_empty():
		return null
	if game.has_method("local_car") and game.local_car() != null:     # the car driven on this screen
		return game.local_car()
	var followed := _followed()
	if followed:
		return followed
	var order: Array = game.standings()
	return game.players[order[0]].car if not order.is_empty() else null


## The car the TV's camera is on, when it is on one (not the whole-field view).
func _followed() -> DriftCar:
	var d = game.get("director")
	if d == null or game.mode == "single":
		return null
	var shot: Dictionary = d.shot
	if String(shot.get("kind", "all")) == "all":
		return null
	var ids: Array = shot.get("ids", [])
	if ids.is_empty() or not game.players.has(ids[0]):
		return null
	return game.players[ids[0]].car


func _draw_zoomed(me: DriftCar) -> void:
	const M := DriftCar.METRE
	var k := SIZE * 0.66 / AHEAD
	var at := me.position / M
	var xf := Transform2D(0.0, Vector2(SIZE * 0.5, SIZE * 0.72)) * Transform2D(-PI * 0.5 - me.rotation, Vector2.ZERO) \
		* Transform2D(0.0, Vector2(k, k), 0.0, Vector2.ZERO) * Transform2D(0.0, -at)
	draw_set_transform_matrix(xf)
	# the road near the car, in runs
	var reach2 := (AHEAD * 1.6) * (AHEAD * 1.6)
	var n := _track.pts.size()
	var runs: Array[PackedVector2Array] = []
	var run := PackedVector2Array()
	for i in range(0, n + (0 if _track.open else 1)):
		var p := _track.pts[i % n]
		if p.distance_squared_to(at) < reach2:
			run.append(p)
		elif run.size() > 0:
			runs.append(run); run = PackedVector2Array()
	if run.size() > 0:
		runs.append(run)
	for pass_i in 2:
		var w := (13.0 if pass_i == 0 else 7.0) / k
		var col := Color(0, 0, 0, 0.6) if pass_i == 0 else Color(0.92, 0.93, 0.96, 0.95)
		for r in runs:
			if r.size() >= 2:
				draw_polyline(r, col, w)
	draw_circle(_track.pose_at(_track.start_dist()).origin, 8.0 / k, Color(0.2, 0.83, 0.6))
	if _track.open:
		draw_circle(_track.pose_at(_track.finish_dist()).origin, 8.0 / k, Color(0.96, 0.25, 0.37))
	for id in game.players:
		var car: DriftCar = game.players[id].car
		if car == me:
			continue
		draw_circle(car.position / M, 8.0 / k, Color(0, 0, 0, 0.7))
		draw_circle(car.position / M, 6.0 / k, car.paint_color)
	draw_circle(at, 11.0 / k, Color.WHITE)
	draw_circle(at, 8.0 / k, me.paint_color)
	draw_set_transform_matrix(Transform2D.IDENTITY)
