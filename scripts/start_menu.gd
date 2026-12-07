extends CanvasLayer
## The TV's start screen: Single player, Multiplayer or Track editor.
## Single player and Multiplayer go through a setup page (track, laps, walls)
## before the game starts. The QR code / online connection only exist in
## Multiplayer.

signal start_single(track_file: String, laps: int, walls: bool, phone_mode: String)   # phone_mode "" = keyboard/gamepad, "wheel" or "tilt"
signal start_multi(track_file: String, laps: int, walls: bool)
signal open_editor

const TITLE_COLOR := Color(1.0, 0.76, 0.1)

var _root: Control
var _main: VBoxContainer
var _setup: VBoxContainer
var _setup_title: Label
var _cards: GridContainer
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
	_cards = GridContainer.new()
	_cards.columns = 3
	_cards.add_theme_constant_override("h_separation", 14)
	_cards.add_theme_constant_override("v_separation", 14)
	_setup.add_child(_cards)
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
	_wheel_button = _small(_controls_row, "Phone: Wheel", func():
		_ctl = "wheel"
		_update_setup())
	_tilt_button = _small(_controls_row, "Phone: Tilt", func():
		_ctl = "tilt"
		_update_setup())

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
	_files = Track.list_files()
	_picked = clampi(_picked, 0, maxi(0, _files.size() - 1))
	for c in _cards.get_children():
		c.queue_free()
	for i in _files.size():
		var t := Track.load_file(_files[i])
		if t == null:
			continue
		var card := TrackCard.new()
		card.track = t
		card.custom_minimum_size = Vector2(300, 210)
		card.pressed.connect(func():
			_picked = i
			_update_setup())
		_cards.add_child(card)
	_update_setup()


func _set_laps(n: int) -> void:
	_laps = clampi(n, 1, 20)
	_update_setup()


func _update_setup() -> void:
	var cards := _cards.get_children()
	var picked: Track = null
	for i in cards.size():
		var c: TrackCard = cards[i]
		c.selected = i == _picked
		c.queue_redraw()
		if i == _picked:
			picked = c.track
	# a point-to-point road is one run: no lap count
	var one_run := picked != null and picked.open
	_laps_label.text = "Start to finish" if one_run else "%d laps" % _laps
	_laps_minus.visible = not one_run
	_laps_plus.visible = not one_run
	_controls_row.visible = _setup_for == "single"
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
		draw_string(font, Vector2(16, size.y - 18), name_text, HORIZONTAL_ALIGNMENT_LEFT, size.x - 110, 24, Color.WHITE)
		draw_string(font, Vector2(size.x - 90, size.y - 18), km, HORIZONTAL_ALIGNMENT_RIGHT, 74, 20, Color(1, 1, 1, 0.6))
