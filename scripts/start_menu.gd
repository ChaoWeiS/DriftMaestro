extends CanvasLayer
## The TV's start screen: Single player, Multiplayer or Track editor.
## Single player and Multiplayer go through a setup page (track, laps, walls)
## before the game starts. The QR code / online connection only exist in
## Multiplayer.

signal start_single(track_file: String, laps: int, walls: bool, phone_mode: String)   # phone_mode "" = keyboard/gamepad, "wheel" or "tilt"
signal start_multi(track_file: String, laps: int, walls: bool)
signal open_editor
signal join_pc          # 3d branch: drive in a race on another screen, from this PC

const TITLE_COLOR := Color(1.0, 0.76, 0.1)

var _root: Control
var _main: VBoxContainer
var _setup: VBoxContainer
var _setup_title: Label
var _carousel: HBoxContainer         # < [previous] [picked] [next] >
var _slots: Array[TrackCard] = []
var _count_label: Label
var _tracks: Array[Track] = []
var _drag_from := -1.0
var _dragged := false
var _laps_label: Label
var _laps_minus: Button
var _laps_plus: Button
var _walls_button: Button
var _go: Button
var _setup_for := ""            # "single" or "multi"
var _files: Array[String] = []
var _picked := 0
var _laps := 3
var _walls := true
var _ctl := ""                 # "" keyboard/gamepad, "wheel", "tilt"
var _controls_row: HBoxContainer
var _car_row: HBoxContainer          # single player with keyboard / gamepad: pick the car (pictures)
var solo_type := "street"            # read by game.gd when the race starts
var solo_body := "ae86"
var solo_color := Color(1.0, 0.75, 0.1)
var _color_buttons: Array[Button] = []
var _type_buttons := {}
var _body_buttons := {}
const SOLO_CAR := "user://solo_car.cfg"
var _keys_button: Button
var _wheel_button: Button
var _tilt_button: Button
var _records_label: Label


func _ready() -> void:
	layer = 8
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	var shade := ColorRect.new()
	shade.color = Color(0.04, 0.05, 0.07, 0.72)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(shade)

	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(centre)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 28)
	centre.add_child(column)

	var title := Label.new()
	title.text = "DRIFT MAESTRO"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 96)
	title.add_theme_color_override("font_color", TITLE_COLOR)
	title.add_theme_constant_override("outline_size", 18)
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	column.add_child(title)

	# ---- main choices
	_main = VBoxContainer.new()
	_main.add_theme_constant_override("separation", 16)
	column.add_child(_main)
	_big(_main, "Single player", "Race the clock on this screen: keyboard or gamepad", func(): _show_setup("single"))
	_big(_main, "Multiplayer", "Friends join with their phones: scan the QR code", func(): _show_setup("multi"))
	_big(_main, "Join a race from this PC", "Drive in 3D with keyboard or gamepad: race shown on another TV", func(): join_pc.emit())
	_big(_main, "Track editor", "Draw your own tracks", func(): open_editor.emit())

	# ---- setup page
	_setup = VBoxContainer.new()
	_setup.add_theme_constant_override("separation", 18)
	_setup.visible = false
	column.add_child(_setup)
	_setup_title = Label.new()
	_setup_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_setup_title.add_theme_font_size_override("font_size", 40)
	_setup.add_child(_setup_title)
	# tracks as a carousel: the picked one big in the middle, its neighbours either side.
	# Arrows, a click on a neighbour, a swipe / drag, the mouse wheel or the arrow keys move it.
	_carousel = HBoxContainer.new()
	_carousel.alignment = BoxContainer.ALIGNMENT_CENTER
	_carousel.add_theme_constant_override("separation", 16)
	_carousel.mouse_filter = Control.MOUSE_FILTER_PASS
	_carousel.gui_input.connect(_carousel_input)
	_setup.add_child(_carousel)
	var prev := _small(_carousel, "<", func(): _step(-1))
	prev.custom_minimum_size = Vector2(70, 120)
	prev.add_theme_font_size_override("font_size", 40)
	for k in 3:
		var card := TrackCard.new()
		card.custom_minimum_size = Vector2(460, 300) if k == 1 else Vector2(300, 200)
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		card.modulate = Color(1, 1, 1, 1) if k == 1 else Color(1, 1, 1, 0.55)
		card.gui_input.connect(_carousel_input)
		card.pressed.connect(func():
			if not _dragged and k != 1:
				_step(k - 1))
		_carousel.add_child(card)
		_slots.append(card)
	var next := _small(_carousel, ">", func(): _step(1))
	next.custom_minimum_size = Vector2(70, 120)
	next.add_theme_font_size_override("font_size", 40)
	_count_label = Label.new()
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.add_theme_font_size_override("font_size", 20)
	_count_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	_setup.add_child(_count_label)
	_records_label = Label.new()
	_records_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_records_label.add_theme_font_size_override("font_size", 22)
	_records_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	_setup.add_child(_records_label)

	var opts := HBoxContainer.new()
	opts.alignment = BoxContainer.ALIGNMENT_CENTER
	opts.add_theme_constant_override("separation", 12)
	_setup.add_child(opts)
	_laps_minus = _small(opts, "-", func(): _set_laps(_laps - 1))
	_laps_label = Label.new()
	_laps_label.custom_minimum_size = Vector2(120, 0)
	_laps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_laps_label.add_theme_font_size_override("font_size", 28)
	opts.add_child(_laps_label)
	_laps_plus = _small(opts, "+", func(): _set_laps(_laps + 1))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(30, 0)
	opts.add_child(gap)
	_walls_button = _small(opts, "", func():
		_walls = not _walls
		_update_setup())

	# single player: drive with the keyboard / gamepad here, or with a phone
	_controls_row = HBoxContainer.new()
	_controls_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_controls_row.add_theme_constant_override("separation", 12)
	_setup.add_child(_controls_row)
	var cl := Label.new()
	cl.text = "Controls:"
	cl.add_theme_font_size_override("font_size", 24)
	_controls_row.add_child(cl)
	_keys_button = _small(_controls_row, "Keyboard / gamepad", func():
		_ctl = ""
		_update_setup())
	_wheel_button = _small(_controls_row, "Finger steering", func():
		_ctl = "wheel"
		_update_setup())
	_tilt_button = _small(_controls_row, "Phone steering", func():
		_ctl = "tilt"
		_update_setup())

	_build_car_row()

	var go_row := HBoxContainer.new()
	go_row.alignment = BoxContainer.ALIGNMENT_CENTER
	go_row.add_theme_constant_override("separation", 16)
	_setup.add_child(go_row)
	_small(go_row, "Back", func(): show_main())
	_go = _small(go_row, "", _on_go)
	_go.custom_minimum_size = Vector2(320, 70)
	_go.add_theme_font_size_override("font_size", 30)


func show_main() -> void:
	visible = true
	_main.visible = true
	_setup.visible = false


## Straight to the setup page of a mode (e.g. "Change track" after a race).
func show_setup(kind: String) -> void:
	visible = true
	_show_setup(kind)


func _show_setup(kind: String) -> void:
	_setup_for = kind
	_main.visible = false
	_setup.visible = true
	_setup_title.text = "Single player: pick a track" if kind == "single" else "Multiplayer: pick a track"
	_go.text = "Race!" if kind == "single" else "Open the lobby"
	_files.clear()
	_tracks.clear()
	for f in Track.list_files():
		var t := Track.load_file(f)
		if t != null:
			_files.append(f)
			_tracks.append(t)
	_picked = clampi(_picked, 0, maxi(0, _files.size() - 1))
	_update_setup()


## Move the carousel by d tracks (wraps round).
func _step(d: int) -> void:
	if _tracks.is_empty():
		return
	_picked = posmod(_picked + d, _tracks.size())
	_update_setup()


## Swipe / drag sideways (touch or mouse) and the mouse wheel move the carousel.
func _carousel_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_step(-1)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_step(1)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_drag_from = mb.global_position.x
				_dragged = false
			else:
				_drag_from = -1.0
	elif event is InputEventMouseMotion and _drag_from >= 0.0:
		var dx := (event as InputEventMouseMotion).global_position.x - _drag_from
		if absf(dx) > 80.0:                    # one track per 80 px of drag
			_step(-1 if dx > 0.0 else 1)
			_drag_from = (event as InputEventMouseMotion).global_position.x
			_dragged = true


func _unhandled_key_input(event: InputEvent) -> void:
	if not (visible and _setup.visible) or not event.is_pressed():
		return
	if event.is_action("ui_left"):
		_step(-1)
	elif event.is_action("ui_right"):
		_step(1)


func _set_laps(n: int) -> void:
	_laps = clampi(n, 1, 20)
	_update_setup()


func _update_setup() -> void:
	var picked: Track = _tracks[_picked] if _picked < _tracks.size() else null
	var n := _tracks.size()
	for k in 3:
		var card := _slots[k]
		var show := n > 0 and (k == 1 or n > 2 or (n == 2 and k == 2))
		card.visible = show
		if show:
			card.track = _tracks[posmod(_picked + k - 1, n)]
			card.selected = k == 1
			card.queue_redraw()
	_count_label.text = "%d / %d   ·   swipe, scroll or use the arrows" % [_picked + 1, n] if n > 0 else "No tracks"
	# a point-to-point road is one run: no lap count
	var one_run := picked != null and (picked.open or picked.fixed_laps > 0)
	if picked != null and picked.open:
		_laps_label.text = "Start to finish"
	elif picked != null and picked.fixed_laps > 0:
		_laps_label.text = "%d lap" % picked.fixed_laps if picked.fixed_laps == 1 else "%d laps" % picked.fixed_laps
	else:
		_laps_label.text = "%d laps" % _laps
	_laps_minus.visible = not one_run
	_laps_plus.visible = not one_run
	_controls_row.visible = _setup_for == "single"
	_car_row.visible = _setup_for == "single"     # keyboard, gamepad or a phone: the car is picked here
	(_car_row.get_meta("colours") as Control).visible = _car_row.visible
	for sw in _color_buttons:
		var sc: Color = sw.get_meta("colour")
		sw.button_pressed = Vector3(sc.r - solo_color.r, sc.g - solo_color.g, sc.b - solo_color.b).length() < 0.02
	for id: String in _type_buttons:
		(_type_buttons[id] as Button).button_pressed = id == solo_type
	for id: String in _body_buttons:
		(_body_buttons[id] as Button).button_pressed = id == solo_body
	var ctl_buttons := {"": _keys_button, "wheel": _wheel_button, "tilt": _tilt_button}
	for k: String in ctl_buttons:
		var b: Button = ctl_buttons[k]
		b.button_pressed = _ctl == k
		b.modulate = Color(1, 0.85, 0.3) if _ctl == k else Color(1, 1, 1, 0.6)
	var has_walls := picked != null and picked.walls > 0.0
	_walls_button.disabled = not has_walls
	_walls_button.text = ("Walls: on" if _walls else "Walls: off") if has_walls else "No walls"
	_records_label.text = ""
	if picked and _setup_for == "single":
		var rec := Records.get_for(picked.name)
		if not rec.is_empty() and one_run:
			_records_label.text = "Your best run: %s" % Records.fmt(rec.get("lap", 0.0))
		elif not rec.is_empty():
			_records_label.text = "Your records: best lap %s  ·  best %d-lap race %s" % [
				Records.fmt(rec.get("lap", 0.0)), _laps, Records.fmt(rec.get("race_%d" % _laps, 0.0))]


## The car for single player with keyboard / gamepad: handling buttons and the cars as pictures.
func _build_car_row() -> void:
	var cf := ConfigFile.new()
	cf.load(SOLO_CAR)
	solo_type = String(cf.get_value("car", "type", "street"))
	solo_body = String(cf.get_value("car", "body", "ae86"))
	solo_color = Color.html(String(cf.get_value("car", "color", "#ffbf1a")))
	var data := DriftCar.cars_data()
	_car_row = HBoxContainer.new()
	_car_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_car_row.add_theme_constant_override("separation", 10)
	_setup.add_child(_car_row)
	var types := VBoxContainer.new()
	types.add_theme_constant_override("separation", 4)
	_car_row.add_child(types)
	var tg := ButtonGroup.new()
	for t in data.get("types", []):
		var id := String(t.id)
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = tg
		b.text = String(t.get("name", id))
		b.tooltip_text = String(t.get("blurb", ""))
		b.custom_minimum_size = Vector2(130, 30)
		b.add_theme_font_size_override("font_size", 18)
		_car_style(b)
		b.pressed.connect(func(): _pick_car(id, solo_body))
		types.add_child(b)
		_type_buttons[id] = b
	var bg := ButtonGroup.new()
	for body in data.get("bodies", []):
		var id := String(body.id)
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = bg
		b.custom_minimum_size = Vector2(132, 100)
		var art := "res://assets/sprites/cars/%s/body.png" % id
		if ResourceLoader.exists(art):
			b.icon = load(art)
		b.expand_icon = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		b.text = String(body.get("name", id))
		b.tooltip_text = String(body.get("blurb", ""))
		b.add_theme_font_size_override("font_size", 17)
		_car_style(b)
		b.pressed.connect(func(): _pick_car(solo_type, id))
		_car_row.add_child(b)
		_body_buttons[id] = b
	# colour swatches, under the cars
	var colours := HBoxContainer.new()
	colours.alignment = BoxContainer.ALIGNMENT_CENTER
	colours.add_theme_constant_override("separation", 8)
	_car_row.add_sibling(colours)
	_car_row.set_meta("colours", colours)
	for c: Color in preload("res://scripts/game.gd").PALETTE:
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(40, 40)
		sw.toggle_mode = true
		sw.tooltip_text = "Paint"
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			var st := StyleBoxFlat.new()
			st.bg_color = c
			st.set_corner_radius_all(20)
			if state.ends_with("pressed"):
				st.set_border_width_all(4)
				st.border_color = Color.WHITE
			elif state == "hover":
				st.set_border_width_all(2)
				st.border_color = Color(1, 1, 1, 0.6)
			sw.add_theme_stylebox_override(state, st)
		sw.set_meta("colour", c)
		sw.pressed.connect(func(): _pick_colour(c))
		colours.add_child(sw)
		_color_buttons.append(sw)
	if not _body_buttons.has(solo_body) and not _body_buttons.is_empty():
		solo_body = _body_buttons.keys()[0]


func _pick_car(type_id: String, body_id: String) -> void:
	solo_type = type_id
	solo_body = body_id
	_save_solo_car()
	_update_setup()


func _pick_colour(c: Color) -> void:
	solo_color = c
	_save_solo_car()
	_update_setup()


func _save_solo_car() -> void:
	var cf := ConfigFile.new()
	cf.set_value("car", "type", solo_type)
	cf.set_value("car", "body", solo_body)
	cf.set_value("car", "color", "#" + solo_color.to_html(false))
	cf.save(SOLO_CAR)


## Picked = yellow outline.
func _car_style(btn: Button) -> void:
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.14, 0.15, 0.18) if state == "normal" else Color(0.19, 0.2, 0.24)
		st.set_corner_radius_all(10)
		st.set_content_margin_all(5)
		if state.ends_with("pressed"):
			st.bg_color = Color(0.2, 0.18, 0.1)
			st.set_border_width_all(3)
			st.border_color = Color(1.0, 0.75, 0.1)
		btn.add_theme_stylebox_override(state, st)


func _on_go() -> void:
	if _files.is_empty():
		return
	visible = false
	var file := _files[_picked]
	if _setup_for == "single":
		start_single.emit(file, _laps, _walls, _ctl)
	else:
		start_multi.emit(file, _laps, _walls)


func _big(parent: Control, text: String, sub: String, cb: Callable) -> void:
	var b := Button.new()
	b.custom_minimum_size = Vector2(620, 104)
	b.focus_mode = Control.FOCUS_NONE
	b.text = "%s\n%s" % [text, sub]
	b.add_theme_font_size_override("font_size", 30)
	b.pressed.connect(cb)
	parent.add_child(b)


func _small(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(70, 60)
	b.add_theme_font_size_override("font_size", 26)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## A track as a clickable card: its outline and name.
class TrackCard extends Button:
	var track: Track
	var selected := false

	func _ready() -> void:
		focus_mode = Control.FOCUS_NONE
		text = ""

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.14, 0.16, 0.19) if not selected else Color(0.24, 0.2, 0.08))
		draw_rect(r, Color(1, 0.76, 0.1) if selected else Color(1, 1, 1, 0.15), false, 4.0 if selected else 2.0)
		if track == null:
			return
		var area := Rect2(Vector2(16, 14), size - Vector2(32, 62))
		var b := track.bounds
		var k := minf(area.size.x / b.size.x, area.size.y / b.size.y)
		var off := area.position + (area.size - b.size * k) * 0.5 - b.position * k
		var line := PackedVector2Array()
		for p in track.pts:
			line.append(off + p * k)
		if not track.open:
			line.append(line[0])          # a loop joins up; a point-to-point road doesn't
		draw_polyline(line, Color(0.42, 0.43, 0.45), maxf(3.0, track.width * k), true)
		draw_polyline(line, Color(1, 1, 1, 0.35), 1.5, true)
		var s := track.pose_at(track.start_dist())
		draw_circle(off + s.origin * k, 6.0, Color(0.2, 0.9, 0.3))
		if track.open:
			draw_circle(off + track.pose_at(track.finish_dist()).origin * k, 6.0, Color(0.95, 0.25, 0.35))
		var font := get_theme_default_font()
		var name_text := track.name
		var km := "%.1f km" % (track.length / 1000.0)
		var fs := 26 if size.x > 400.0 else 20
		draw_string(font, Vector2(16, size.y - 18), name_text, HORIZONTAL_ALIGNMENT_LEFT, size.x - 110, fs, Color.WHITE)
		draw_string(font, Vector2(size.x - 90, size.y - 18), km, HORIZONTAL_ALIGNMENT_RIGHT, 74, fs - 4, Color(1, 1, 1, 0.6))
