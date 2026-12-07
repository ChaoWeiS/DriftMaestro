extends Node2D
## Simple track editor, opened from the TV's "Track editor" button.
##
##   left click empty space   add a point (slotted into the nearest part of the loop)
##   drag a point             move it
##   right click a point      delete it
##   right/middle drag        pan        mouse wheel   zoom        Ctrl+Z   undo
##
## Tracks are saved in the browser/PC (user://tracks). "Copy JSON" puts the
## track on the clipboard so it can be added to tracks/ in the repo for everyone.
## Phones stay connected while editing (the game just pauses).

const M := DriftCar.METRE
const PICK_PX := 16.0

@onready var game = get_parent()

var editing := false
var track: Track
var _cam: Camera2D
var _ui: CanvasLayer
var _name: LineEdit
var _width: HSlider
var _width_label: Label
var _walls: HSlider
var _walls_label: Label
var _stats: Label
var _status: Label
var _drag := -1
var _hover := -1
var _panning := false
var _history: Array = []


func _ready() -> void:
	visible = false
	_cam = Camera2D.new()
	add_child(_cam)
	_build_ui()
	_ui.visible = false


# ---------------------------------------------------------------- open / close
func open(from: Track) -> void:
	if editing:
		return
	editing = true
	visible = true
	_ui.visible = true
	if from:
		track = Track.from_dict(from.to_dict())
		track.path = from.path if not from.is_builtin() else ""
		if from.is_builtin():
			track.name = from.name + " (mine)"
	else:
		track = _default_track()
	_name.text = track.name
	_width.set_value_no_signal(track.width)
	_width_label.text = "%d m" % track.width
	_walls.set_value_no_signal(track.walls)
	_walls_label.text = _walls_text(track.walls)
	_history.clear()
	game.set_process(false)
	game.cars_root.visible = false
	game.skid_layer.visible = false
	game.get_node("HUD").visible = false
	game.ground.show_grid = false
	game.ground.walls = track.wall_distance()
	_cam.make_current()
	_frame()
	_refresh()
	_say("")


func close(apply: bool) -> void:
	editing = false
	visible = false
	_ui.visible = false
	game.set_process(true)
	game.cars_root.visible = true
	game.skid_layer.visible = true
	game.get_node("HUD").visible = true
	game.ground.show_grid = true
	game.get_node("Camera").make_current()
	if apply:
		game.reload_track_list()
		game.set_track(track)
		game.track_index = maxi(0, game.track_files.find(track.path))
	else:
		game.ground.walls = game.active_walls()
		game.ground.set_track(game.track)
	game.on_editor_closed(apply)


func _default_track() -> Track:
	var t := Track.new()
	t.name = "My track"
	t.width = 14.0
	var c := PackedVector2Array()
	for i in 10:
		var a := TAU * i / 10.0
		c.append(Vector2(cos(a) * 90.0, sin(a) * 55.0))
	t.control = c
	t.rebuild()
	return t


func _frame() -> void:
	var r := track.bounds
	_cam.position = r.get_center() * M
	var view := get_viewport_rect().size
	var z := minf(view.x / (r.size.x * M), view.y / (r.size.y * M)) * 0.85
	_cam.zoom = Vector2(z, z)


# ---------------------------------------------------------------- editing
func _refresh() -> void:
	track.rebuild()
	game.ground.set_track(track)
	var tight := 0.0
	for c in track.curvature:
		tight = maxf(tight, absf(c))
	var radius := 1.0 / tight if tight > 0.0 else INF
	var warn := "   (very tight: cars may struggle)" if radius < 8.0 else ""
	_stats.text = "%d points  ·  %d m per lap  ·  tightest corner %d m%s" % [
		track.control.size(), roundi(track.length), roundi(radius), warn]
	queue_redraw()


func _snapshot() -> void:
	_history.append(track.control.duplicate())
	if _history.size() > 100:
		_history.pop_front()


func _undo() -> void:
	if _history.is_empty():
		return
	track.control = _history.pop_back()
	_refresh()


func _point_at(world: Vector2) -> int:
	var r := PICK_PX / _cam.zoom.x / M
	for i in track.control.size():
		if track.control[i].distance_to(world) <= r:
			return i
	return -1


func _insert(world: Vector2) -> void:
	var c := track.control
	var best := 0
	var best_cost := INF
	for i in c.size():
		var a := c[i]
		var b := c[(i + 1) % c.size()]
		var cost := world.distance_to(a) + world.distance_to(b) - a.distance_to(b)
		if cost < best_cost:
			best_cost = cost
			best = i
	_snapshot()
	c.insert(best + 1, world)
	track.control = c
	_refresh()


func _mouse_world() -> Vector2:
	return get_global_mouse_position() / M


func _unhandled_input(event: InputEvent) -> void:
	if not editing:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				var before := _mouse_world()
				var f := 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
				_cam.zoom = (_cam.zoom * f).clamp(Vector2(0.005, 0.005), Vector2(4, 4))
				_cam.position += (before - _mouse_world()) * M
				queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var i := _point_at(_mouse_world())
				if i >= 0:
					_snapshot()
					_drag = i
				else:
					_insert(_mouse_world())
					_drag = _point_at(_mouse_world())
			else:
				_drag = -1
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				var i := _point_at(_mouse_world())
				if i >= 0:
					if track.control.size() > 4:
						_snapshot()
						var c := track.control
						c.remove_at(i)
						track.control = c
						_refresh()
					else:
						_say("A track needs at least 4 points")
				else:
					_panning = true
			else:
				_panning = false
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = mb.pressed
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			_cam.position -= mm.relative / _cam.zoom
		elif _drag >= 0:
			var c := track.control
			c[_drag] = _mouse_world()
			track.control = c
			_refresh()
		else:
			var h := _point_at(_mouse_world())
			if h != _hover:
				_hover = h
				queue_redraw()
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_Z and k.ctrl_pressed:
			_undo()
		elif k.keycode == KEY_ESCAPE:
			close(false)


func _draw() -> void:
	if not editing or track == null:
		return
	var z := _cam.zoom.x
	var c := track.control
	var font := ThemeDB.fallback_font
	# faint lines between control points
	for i in (c.size() - 1 if track.open else c.size()):   # a point-to-point road doesn't join up
		draw_line(c[i] * M, c[(i + 1) % c.size()] * M, Color(1, 1, 1, 0.25), 2.0 / z)
	# direction arrow at the start
	var start := track.pose_at(track.start_dist())
	var tip := (start.origin + start.x * track.width) * M
	draw_line(start.origin * M, tip, Color(1, 0.85, 0.1), 4.0 / z)
	draw_circle(tip, 7.0 / z, Color(1, 0.85, 0.1))
	for i in c.size():
		var r := (11.0 if i == _hover or i == _drag else 8.0) / z
		var col := Color(0.2, 0.9, 0.3) if i == 0 else Color(1, 0.8, 0.1)
		draw_circle(c[i] * M, r + 2.0 / z, Color(0, 0, 0, 0.7))
		draw_circle(c[i] * M, r, col)
		draw_string(font, c[i] * M + Vector2(12, -10) / z, str(i), HORIZONTAL_ALIGNMENT_LEFT, -1, int(18), Color.WHITE)


# ---------------------------------------------------------------- panel
func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 5
	add_child(_ui)
	var panel := PanelContainer.new()
	panel.offset_left = 20
	panel.offset_top = 20
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.9)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel", style)
	_ui.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(420, 0)
	panel.add_child(box)

	var title := Label.new()
	title.text = "Track editor"
	title.add_theme_font_size_override("font_size", 28)
	box.add_child(title)
	var help := Label.new()
	help.text = "Click: add point   ·   drag: move   ·   right-click: delete\nRight-drag: pan   ·   wheel: zoom   ·   Ctrl+Z: undo\nGreen point = start line, arrow = race direction"
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	box.add_child(help)

	_name = LineEdit.new()
	_name.placeholder_text = "Track name"
	_name.text_changed.connect(func(t): track.name = t)
	box.add_child(_name)

	var wrow := HBoxContainer.new()
	box.add_child(wrow)
	var wl := Label.new()
	wl.text = "Width"
	wrow.add_child(wl)
	_width = HSlider.new()
	_width.min_value = 8
	_width.max_value = 30
	_width.step = 1
	_width.custom_minimum_size = Vector2(240, 0)
	_width.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_width.value_changed.connect(func(v):
		track.width = v
		_width_label.text = "%d m" % v
		_refresh())
	wrow.add_child(_width)
	_width_label = Label.new()
	wrow.add_child(_width_label)

	var wallrow := HBoxContainer.new()
	box.add_child(wallrow)
	var wal := Label.new()
	wal.text = "Walls"
	wallrow.add_child(wal)
	_walls = HSlider.new()
	_walls.min_value = 0
	_walls.max_value = 20
	_walls.step = 1
	_walls.custom_minimum_size = Vector2(240, 0)
	_walls.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_walls.value_changed.connect(func(v):
		track.walls = v
		_walls_label.text = _walls_text(v)
		game.ground.walls = track.wall_distance()
		_refresh())
	wallrow.add_child(_walls)
	_walls_label = Label.new()
	wallrow.add_child(_walls_label)

	_stats = Label.new()
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_stats)

	var row1 := HBoxContainer.new()
	box.add_child(row1)
	_btn(row1, "New", func():
		_snapshot()
		var t := _default_track()
		track.control = t.control
		_refresh()
		_frame())
	_btn(row1, "Undo", _undo)
	_btn(row1, "Reverse", func():
		_snapshot()
		var rev := PackedVector2Array()
		if track.open:                     # a point-to-point road: the other end becomes the start
			for i in range(track.control.size() - 1, -1, -1):
				rev.append(track.control[i])
			track.heights.reverse()
		else:
			rev.append(track.control[0])
			for i in range(track.control.size() - 1, 0, -1):
				rev.append(track.control[i])
		track.control = rev
		_refresh())
	_btn(row1, "Move start", func():
		if track.open:
			return                         # a point-to-point road starts at its end
		_snapshot()
		var c := track.control
		c.append(c[0])
		c.remove_at(0)
		track.control = c
		_refresh())
	_btn(row1, "Fit view", _frame)

	var row2 := HBoxContainer.new()
	box.add_child(row2)
	_btn(row2, "Save", func():
		var where := track.save_user()
		_say("Saved (%s)" % where.get_file()))
	_btn(row2, "Copy JSON", func():
		DisplayServer.clipboard_set(JSON.stringify(track.to_dict(), " "))
		_say("Copied. Paste it into a new file in tracks/ to add it for everyone."))
	_btn(row2, "Drive it!", func():
		track.save_user()
		close(true))
	_btn(row2, "Cancel", func(): close(false))

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", Color(0.6, 1, 0.6))
	box.add_child(_status)


func _btn(parent: Control, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)


func _walls_text(v: float) -> String:
	return "none" if v <= 0.0 else "%d m from edge" % v


func _say(text: String) -> void:
	_status.text = text
