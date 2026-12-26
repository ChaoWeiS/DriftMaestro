extends Node2D
## A PC as a driver (3d branch). Joins a TV's room through the relay exactly like a phone does
## (same "join" and "in" messages), so the TV still runs the race. This screen draws it in 3D from
## the TV's updates: the track (loaded from this build's own copy, matched by name), every car
## (placed from the TV's 20-per-second world updates, carried forward between them using their
## speed and turn rate), a chase camera, the rev counter, engine sound and the mini-map.
## Keyboard (WASD / arrows + Space) or a gamepad.

const SETTINGS := "user://pc_driver.cfg"

# the bits of the TV game the 3D view and mini-map look at
var track: Track
var cars_root := Node2D.new()
var skid_layer := Node2D.new()    # the cars lay their skid marks here (drawn by the 3D view, not in 2D)
var players := {}                 # id -> {car, name, last, off_p, off_r, v_long, ...}
var mode := "single"              # mini-map: follow me
var solo_id := ""

var _walls := 0.0
var _ws: WebSocketPeer
var _server_ws := "wss://driftmaestro-relay.onrender.com/ws"
var _room := ""
var _name := "Driver"
var _car_type := "street"
var _body := "ae86"
var _colour := Color(1.0, 0.75, 0.1)
var _colour_btns: Array[Button] = []
var _my_id := ""
var _my_color := Color.WHITE
var _joined := false
var _fb := {}
var _send_t := 0.0
const KEY_STEER_RATE := 3.5         ## keys: full lock in ~0.3 s
var _st := {"steer": 0.0, "throttle": 0.0, "brake": 0.0}
var _view: View3D
var _hud: CanvasLayer
var _form: Control
var _status: Label
var _info: Label
var _center: Label
var _tach: Tachometer
var _engine: EngineAudio
var _touch: TouchDrive            # a phone or tablet: on-screen wheel / tilt and pedals
var _touch_on := false
var _mm: Control
var _wait_map := 0.0


## The car driven on this screen (the map follows it).
func local_car() -> DriftCar:
	return players[_my_id].car if players.has(_my_id) else null              # seconds joined without the track yet
var _control_btns := {}
var _go_row: Control
var _sub: Label
var _title: Label
var _help: Label
var _code_in: LineEdit
var _name_in: LineEdit
var _type_cards := {}
var _body_cards := {}             # body id -> Button
var _cars_data := {}


func _ready() -> void:
	add_child(Fullscreen.new())        # full-screen button and F key (not while typing)
	skid_layer.add_to_group("skid_layer")
	skid_layer.visible = false
	add_child(skid_layer)
	add_child(cars_root)
	cars_root.visible = false
	_cars_data = DriftCar.cars_data()
	_server_ws = _relay_url()
	_view = View3D.new()
	add_child(_view)
	_view.setup(self, null)
	_build_ui()
	_engine = EngineAudio.new()
	add_child(_engine)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--join="):
			_join.call_deferred()                       # testing: join straight away
		if arg == "--test-pad-start":                   # testing: press the gamepad's Start button once joined
			get_tree().create_timer(4.0).timeout.connect(func():
				var ev := InputEventJoypadButton.new()
				ev.button_index = JOY_BUTTON_START
				ev.pressed = true
				Input.parse_input_event(ev))
		if arg.begins_with("--shot="):                  # testing: save a screenshot after a few seconds
			var file := arg.substr(7)
			var after := float(OS.get_environment("DM_SHOT_AFTER")) if OS.has_environment("DM_SHOT_AFTER") else 6.0
			get_tree().create_timer(after).timeout.connect(func():
				get_viewport().get_texture().get_image().save_png(file)
				get_tree().quit())


## The relay to join through: the project setting, --server=, or ?server= in the page address.
static func _relay_url() -> String:
	var url := "wss://driftmaestro-relay.onrender.com/ws"
	if ProjectSettings.has_setting("driftmaestro/server_url"):
		var c := String(ProjectSettings.get_setting("driftmaestro/server_url")).strip_edges()
		if c != "":
			url = c
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--server="):
			url = arg.trim_prefix("--server=")
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("new URLSearchParams(location.search).get('server') || ''")
		if typeof(q) == TYPE_STRING and q != "":
			url = q
	return url


## A room code in the page address (?join=ABCD), or --join=ABCD when started from a command line.
static func code_from_url() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--join="):
			return arg.trim_prefix("--join=").to_upper()
	if OS.has_feature("web"):
		var q = JavaScriptBridge.eval("new URLSearchParams(location.search).get('join') || ''")
		if typeof(q) == TYPE_STRING:
			return String(q).to_upper().strip_edges()
	return ""


func active_walls() -> float:
	return _walls


func standings() -> Array:
	var ids := players.keys()
	ids.erase(_my_id)
	return [_my_id] + ids if _my_id != "" else ids


# ------------------------------------------------------------------ join form

func _build_ui() -> void:
	_hud = CanvasLayer.new()
	add_child(_hud)
	var cf := ConfigFile.new()
	cf.load(SETTINGS)
	_name = String(cf.get_value("driver", "name", "Driver"))
	_car_type = String(cf.get_value("driver", "car", "street"))
	_body = String(cf.get_value("driver", "body", "ae86"))
	_colour = Color.html(String(cf.get_value("driver", "color", "#ffbf1a")))

	# the join panel, centred on the screen; it scrolls (drag it) when the screen is too short for it
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_form = scroll
	var centre := CenterContainer.new()
	centre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	centre.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(centre)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.1, 0.12, 0.94)
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(26)
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(800, 0)
	centre.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var title := Label.new()
	title.text = "Drive from this PC"
	title.add_theme_font_size_override("font_size", 40)
	box.add_child(title)
	var sub := Label.new()
	sub.text = "Join a race running on a TV: enter the room code shown on the TV.\nDrive with WASD / arrow keys + Space, or a gamepad (stick, triggers, A/B handbrake), and see it in 3D here. Gamepad Start joins."
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD
	sub.custom_minimum_size = Vector2(740, 0)
	box.add_child(sub)
	_code_in = _field(box, "Room code", code_from_url())
	_code_in.max_length = 6
	_name_in = _field(box, "Your name", _name)
	_name_in.max_length = 14
	_type_picker(box)
	if OS.has_feature("web") or TouchDrive.wanted():
		_controls_picker(box)
	_body_picker(box)
	_colour_picker(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	_go_row = row
	var go := Button.new()
	go.text = "  JOIN RACE  "
	go.add_theme_font_size_override("font_size", 30)
	go.pressed.connect(_join)
	row.add_child(go)
	var back := Button.new()
	back.text = "  Back  "
	back.add_theme_font_size_override("font_size", 30)
	back.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/main.tscn"))
	row.add_child(back)
	_status = Label.new()
	_status.add_theme_color_override("font_color", Color(1, 0.8, 0.5))
	box.add_child(_status)
	_hud.add_child(_form)
	_code_in.text_submitted.connect(func(_t): _join())
	_name_in.text_submitted.connect(func(_t): _join())

	_info = Label.new()
	_info.position = Vector2(24, 18)
	_info.add_theme_font_size_override("font_size", 30)
	_info.add_theme_constant_override("outline_size", 8)
	_info.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_hud.add_child(_info)
	_center = Label.new()
	_center.set_anchors_preset(Control.PRESET_CENTER)
	_center.offset_left = -500; _center.offset_right = 500; _center.offset_top = -140; _center.offset_bottom = 0
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.add_theme_font_size_override("font_size", 72)
	_center.add_theme_constant_override("outline_size", 16)
	_center.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_hud.add_child(_center)
	_tach = Tachometer.new()
	_tach.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_tach.offset_left = -440; _tach.offset_right = -24; _tach.offset_top = -234; _tach.offset_bottom = -24
	_tach.visible = false
	_hud.add_child(_tach)
	var mm := MiniMap.new()
	mm.game = self
	_hud.add_child(mm)
	_mm = mm
	# touch controls: made on any web page (and phones), shown once the screen looks like a phone's or
	# is touched at all (some phone browsers don't say they're touch screens)
	if OS.has_feature("web") or TouchDrive.wanted():
		_touch = TouchDrive.new()
		_touch.visible = false
		_touch.camera.connect(_cycle_camera)
		_touch.start.connect(_start_race)
		_touch.leave.connect(_leave)
		_hud.add_child(_touch)
		_sub = sub
		_title = title
		if TouchDrive.wanted():
			_touch_mode()
			return
	var help := Label.new()
	_help = help
	help.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help.position = Vector2(24, -50)
	help.offset_top = -50
	help.text = "Camera: C / Y     Start race: Enter / Start     Leave: Esc / Back"
	help.modulate = Color(1, 1, 1, 0.6)
	_hud.add_child(help)


## Switch the screen over to a phone's: touch controls on, lighter 3D, bigger text.
func _touch_mode() -> void:
	if _touch_on:
		return
	_touch_on = true
	_view.light = true
	get_viewport().scaling_3d_scale = 0.7          # draw the 3D at 70% and stretch it: phones are slower
	_sub.text = "Join a race running on a TV: enter the room code shown on the TV.\nFinger steering (the on-screen wheel) or phone steering: turn the phone like a steering wheel (hold it sideways)."
	_title.text = "Drive from this phone"
	get_tree().root.content_scale_factor = 1.5     # bigger text and buttons on a small screen (the form scrolls)
	if _help:
		_help.visible = false
	if _mm:
		_mm.scale = Vector2(0.5, 0.5)              # a phone: the map was a quarter of the screen
	_info.add_theme_font_size_override("font_size", 20)
	Fullscreen.hide_button()                       # it sat on the gas pedal; a touch goes full screen anyway
	_sync_controls_picker()
	if _go_row and _name_in:
		# JOIN RACE up under your name: a phone screen shows only the top of the panel
		_go_row.get_parent().move_child(_go_row, _name_in.get_index() + 1)


func _field(box: Control, label: String, value: String) -> LineEdit:
	var l := Label.new()
	l.text = label
	box.add_child(l)
	var e := LineEdit.new()
	e.text = value
	e.add_theme_font_size_override("font_size", 28)
	box.add_child(e)
	return e


func _options(box: Control, label: String, items: Array, pick: String) -> OptionButton:
	var l := Label.new()
	l.text = label
	box.add_child(l)
	var o := OptionButton.new()
	o.add_theme_font_size_override("font_size", 26)
	for it in items:
		o.add_item(String(it.get("name", it.get("id"))))
		o.set_item_metadata(o.item_count - 1, String(it.id))
		if String(it.id) == pick:
			o.select(o.item_count - 1)
	box.add_child(o)
	return o


## Handling (Street / Drifter / Racer): three buttons, the picked one outlined.
func _type_picker(box: Control) -> void:
	var l := Label.new()
	l.text = "Handling"
	box.add_child(l)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	var group := ButtonGroup.new()
	for t in _cars_data.get("types", []):
		var id := String(t.id)
		var btn := Button.new()
		btn.toggle_mode = true
		btn.button_group = group
		btn.text = String(t.get("name", id))
		btn.tooltip_text = String(t.get("blurb", ""))
		btn.custom_minimum_size = Vector2(150, 48)
		btn.add_theme_font_size_override("font_size", 22)
		_card_style(btn)
		btn.button_pressed = id == _car_type
		btn.pressed.connect(func(): _car_type = id)
		row.add_child(btn)
		_type_cards[id] = btn


## How you drive: keys / a gamepad, or on a touch screen the on-screen wheel or tilting the phone
## (switchable while driving too, with the button on the screen).
func _controls_picker(box: Control) -> void:
	var l := Label.new()
	l.text = "Controls"
	box.add_child(l)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	var group := ButtonGroup.new()
	for c in [["keys", "Keyboard / gamepad"], ["wheel", "Finger steering"], ["tilt", "Phone steering"]]:
		var id: String = c[0]
		var btn := Button.new()
		btn.toggle_mode = true
		btn.button_group = group
		btn.text = c[1]
		btn.custom_minimum_size = Vector2(150, 48)
		btn.add_theme_font_size_override("font_size", 22)
		_card_style(btn)
		btn.pressed.connect(func(): _set_controls(id))
		row.add_child(btn)
		_control_btns[id] = btn
	(_control_btns["keys"] as Button).button_pressed = true


func _set_controls(id: String) -> void:
	if not _touch:
		return
	if id == "keys":
		_touch_on = false
		if _help:
			_help.visible = true
		return
	_touch_mode()
	_touch.set_mode(id)


func _sync_controls_picker() -> void:
	if _control_btns.is_empty():
		return
	var id := "keys" if not _touch_on else _touch.mode
	(_control_btns[id] as Button).button_pressed = true


## The paint: the TV's ten colours as round swatches (it keeps yours unless someone has it already).
func _colour_picker(box: Control) -> void:
	var l := Label.new()
	l.text = "Colour"
	box.add_child(l)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	for c: Color in preload("res://scripts/game.gd").PALETTE:
		var sw := Button.new()
		sw.toggle_mode = true
		sw.custom_minimum_size = Vector2(44, 44)
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			var st := StyleBoxFlat.new()
			st.bg_color = c
			st.set_corner_radius_all(22)
			if state.ends_with("pressed"):
				st.set_border_width_all(4)
				st.border_color = Color.WHITE
			sw.add_theme_stylebox_override(state, st)
		sw.set_meta("c", c)
		sw.pressed.connect(func():
			_colour = c
			for b in _colour_btns:
				b.button_pressed = b == sw)
		row.add_child(sw)
		_colour_btns.append(sw)
	for b in _colour_btns:
		var bc: Color = b.get_meta("c")
		b.button_pressed = Vector3(bc.r - _colour.r, bc.g - _colour.g, bc.b - _colour.b).length() < 0.02


## Picked = yellow outline (like the phone's garage).
func _card_style(btn: Button) -> void:
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.16, 0.17, 0.2) if state.begins_with("hover") or state == "normal" else Color(0.2, 0.18, 0.1)
		if state == "normal":
			st.bg_color = Color(0.14, 0.15, 0.18)
		st.set_corner_radius_all(10)
		st.set_content_margin_all(6)
		if state.ends_with("pressed"):
			st.set_border_width_all(3)
			st.border_color = Color(1.0, 0.75, 0.1)
		if state == "focus":
			st.draw_center = false
			st.set_border_width_all(2)
			st.border_color = Color(1, 1, 1, 0.5)
		btn.add_theme_stylebox_override(state, st)


## The cars as pictures (their own top-down art), like the phone's garage.
func _body_picker(box: Control) -> void:
	var l := Label.new()
	l.text = "Car"
	box.add_child(l)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_theme_constant_override("v_separation", 10)
	box.add_child(row)
	var group := ButtonGroup.new()
	for b in _cars_data.get("bodies", []):
		var id := String(b.id)
		var art := "res://assets/sprites/cars/%s/body.png" % id
		var btn := Button.new()
		btn.toggle_mode = true
		btn.button_group = group
		btn.custom_minimum_size = Vector2(140, 104)
		_card_style(btn)
		if ResourceLoader.exists(art):
			btn.icon = load(art)
		btn.expand_icon = true
		btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		btn.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		btn.text = String(b.get("name", id))
		btn.tooltip_text = String(b.get("blurb", ""))
		btn.button_pressed = id == _body
		btn.pressed.connect(func(): _body = id)
		row.add_child(btn)
		_body_cards[id] = btn
	if not _body_cards.has(_body) and not _body_cards.is_empty():
		_body = _body_cards.keys()[0]
		_body_cards[_body].button_pressed = true


func _join() -> void:
	_room = _code_in.text.to_upper().strip_edges()
	_name = _name_in.text.strip_edges()
	if _name == "":
		_name = "Driver"

	if _room.length() < 3:
		_status.text = "Enter the room code from the TV"
		return
	var cf := ConfigFile.new()
	cf.set_value("driver", "name", _name)
	cf.set_value("driver", "car", _car_type)
	cf.set_value("driver", "body", _body)
	cf.set_value("driver", "color", "#" + _colour.to_html(false))
	cf.save(SETTINGS)
	_status.text = "Connecting…"
	_ws = WebSocketPeer.new()
	_ws.outbound_buffer_size = 1 << 20
	_ws.inbound_buffer_size = 1 << 20    # the track message can be big
	var err := _ws.connect_to_url(_server_ws)
	if err != OK:
		_status.text = "Can't connect (error %d)" % err


# ------------------------------------------------------------------ network

func _process(dt: float) -> void:
	if _ws:
		_ws.poll()
		var st := _ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			if not _joined:
				_joined = true
				_ws.send_text(JSON.stringify({"t": "join", "room": _room, "name": _name, "car": _car_type,
					"tune": {"body": _body, "color": "#" + _colour.to_html(false)}}))
			while _ws.get_available_packet_count() > 0:
				_handle(_ws.get_packet().get_string_from_utf8())
			_send_t += dt
			if _my_id != "" and _send_t >= 1.0 / 60.0:
				# the time since the last send, not this frame's: on a 144 Hz screen this runs every
				# third frame, and the keys' steering and throttle ramps ran at a third of their speed
				_send_input(_send_t)
				_send_t = 0.0
		elif st == WebSocketPeer.STATE_CLOSED and _joined:
			_joined = false
			_my_id = ""
			_ws = null
			_form.visible = true
			_status.text = "Disconnected from the race"
	_advance(dt)
	_update_hud(dt)


func _handle(text: String) -> void:
	var m = JSON.parse_string(text)
	if typeof(m) != TYPE_DICTIONARY:
		return
	match String(m.get("t", "")):
		"joined":
			_my_id = String(m.id)
			solo_id = _my_id
			_form.visible = false
		"assign":
			_my_color = Color.html(String(m.color))
			_center.text = ""
		"wait":           # a race is on: the TV lets us in when it finishes
			_form.visible = false
			_center.text = "A race is on\nyou'll join when it finishes"
		"error", "full":
			_status.text = String(m.get("msg", "Can't join"))
			_form.visible = true
		"map":
			_load_track(m)
		"w":
			_world(m.c)
		"fb":
			if String(m.get("id", "")) == _my_id:
				_fb = m
		"host_gone":
			_center.text = "TV disconnected…"
		"host_back":
			_center.text = ""


## The track the TV is showing: this build has its own copy (with the road heights and hills);
## a track drawn in the TV's editor is built from the outline the TV sends (flat).
func _load_track(m: Dictionary) -> void:
	for c in skid_layer.get_children():
		c.queue_free()
	_walls = float(m.get("walls", 0.0))
	var name := String(m.get("name", ""))
	for f in Track.list_files():
		var d = JSON.parse_string(FileAccess.get_file_as_string(f))
		if typeof(d) == TYPE_DICTIONARY and String(d.get("name", "")) == name:
			track = Track.load_file(f)
			track.walls = _walls
			track._compute_walls()
			return
	var pts := []
	for p in m.get("pts", []):
		pts.append(p)
	track = Track.from_dict({"name": name, "width": m.get("width", 13.0), "points": pts, "walls": _walls,
		"open": m.get("open", false)})


## A world update: every car's pose, speed and turn rate. Each car carries on from it (see _advance).
func _world(list: Array) -> void:
	var seen := {}
	var now := Time.get_ticks_msec() / 1000.0
	for e in list:
		var id := String(e[0])
		seen[id] = true
		var p: Dictionary = players.get(id, {})
		if p.is_empty():
			var nc := DriftCar.new()
			nc.player_name = _name if id == _my_id else ""
			cars_root.add_child(nc)
			if e.size() > 10:
				nc.apply_tune(_car_type if id == _my_id else "street", {"body": String(e[10])})
			p = {"car": nc, "name": nc.player_name, "off_p": Vector2.ZERO, "off_r": 0.0, "v_long": 0.0, "acc": 0.0}
			players[id] = p
			if id == _my_id:
				_view.chase = nc
		var car: DriftCar = p.car
		var pos := Vector2(float(e[1]), float(e[2])) * DriftCar.METRE
		var rot := float(e[3])
		# where we'd drawn it vs where it is: fade that difference out instead of jumping
		if p.has("t"):
			p.off_p = car.position - pos
			p.off_r = wrapf(car.rotation - rot, -PI, PI)
			if p.off_p.length() > 6.0 * DriftCar.METRE:
				p.off_p = Vector2.ZERO
				p.off_r = 0.0
		var vel := Vector2(float(e[4]), float(e[5]))
		var v_long := vel.dot(Vector2.RIGHT.rotated(rot))
		if p.has("t"):
			var gap: float = maxf(now - float(p.t), 0.02)
			p.acc = lerpf(float(p.acc), (v_long - float(p.v_long)) / gap, 0.5)
		p.v_long = v_long
		p.t = now
		p.base_p = pos
		p.base_r = rot
		p.vel = vel
		p.yaw = -float(e[6])
		car.steer_angle = float(e[7]) * deg_to_rad(car.max_steer_deg)
		car.paint_color = Color.html(String(e[8]))
		car.drifting = int(e[9]) == 1
		if e.size() > 10 and String(e[10]) != car.body_id:
			car.apply_tune(_car_type if id == _my_id else "street", {"body": String(e[10])})
	for id in players.keys():
		if not seen.has(id):
			(players[id].car as Node).queue_free()
			players.erase(id)


## Between updates each car keeps going at its last speed and turn rate (for up to 0.2 s), and any
## jump from a new update is faded out over a moment.
func _advance(dt: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for id in players:
		var p: Dictionary = players[id]
		if not p.has("t"):
			continue
		var car: DriftCar = p.car
		var age := minf(now - float(p.t), 0.2)
		var fade := exp(-12.0 * age)
		car.rotation = float(p.base_r) + float(p.yaw) * age + float(p.off_r) * fade
		car.position = (p.base_p as Vector2) + (p.vel as Vector2) * age * DriftCar.METRE + (p.off_p as Vector2) * fade
		car.velocity = p.vel
		car.speed = (p.vel as Vector2).length()
		car._lay_skids(car.is_sliding())
		# body lean, dive and squat (as car.gd)
		var lat_g := float(p.v_long) * -float(p.yaw)
		car.set("_roll", lerpf(float(car.get("_roll")), clampf(lat_g * 0.007, -0.1, 0.1), 1.0 - exp(-8.0 * dt)))
		car.set("_pitch", lerpf(float(car.get("_pitch")), clampf(-float(p.acc) * 0.008, -0.07, 0.08), 1.0 - exp(-6.0 * dt)))


## Keyboard / gamepad -> the TV, ~60 times a second (same message as a phone).
func _send_input(dt: float) -> void:
	var key := func(a: Key, b: Key) -> bool: return Input.is_physical_key_pressed(a) or Input.is_physical_key_pressed(b)
	var dir := (1.0 if key.call(KEY_A, KEY_LEFT) else 0.0) - (1.0 if key.call(KEY_D, KEY_RIGHT) else 0.0)
	var pad_x := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var touching := dir != 0.0 or absf(pad_x) > 0.15
	var me: DriftCar = players[_my_id].car if players.has(_my_id) else null
	if dir != 0.0:
		if _st.steer * dir < 0.0:
			_st.steer = 0.0                  # the other way: straight from the middle, not back through it
		_st.steer = move_toward(_st.steer, dir, KEY_STEER_RATE * dt)
	elif absf(pad_x) > 0.15:
		_st.steer = -signf(pad_x) * inverse_lerp(0.15, 1.0, absf(pad_x))
	elif me:
		_st.steer = rad_to_deg(me.steer_angle) / me.max_steer_deg   # follow the self-centring wheel
	_st.throttle = move_toward(_st.throttle, 1.0 if key.call(KEY_W, KEY_UP) else 0.0, 4.0 * dt)
	_st.brake = move_toward(_st.brake, 1.0 if key.call(KEY_S, KEY_DOWN) else 0.0, 6.0 * dt)
	if OS.has_environment("DM_SHOT_DRIVE"):          # testing: floor it, turn, then slide
		_st.throttle = 1.0
		_st.steer = 0.5
		touching = true
	var gas := maxf(_st.throttle, Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT))
	var brake := maxf(_st.brake, Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT))
	var hand := Input.is_physical_key_pressed(KEY_SPACE) or Input.is_joy_button_pressed(0, JOY_BUTTON_A) \
			or Input.is_joy_button_pressed(0, JOY_BUTTON_B)
	if _touch and _touch.visible:
		if me:
			_touch.car_steer = rad_to_deg(me.steer_angle) / me.max_steer_deg
		if _touch.touching and dir == 0.0 and absf(pad_x) <= 0.15:
			_st.steer = _touch.steer
			touching = true
		gas = maxf(gas, _touch.gas)
		brake = maxf(brake, _touch.brake)
		hand = hand or _touch.hand
	if me:
		me.throttle = gas          # for the engine sound
		me.handbrake = hand
	_ws.send_text('{"t":"in","s":%.3f,"k":%d,"g":%.3f,"b":%.3f,"h":%d}' % [
		clampf(_st.steer, -1, 1), 1 if touching else 0, gas, brake, 1 if hand else 0])


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.physical_keycode:
		KEY_C: _cycle_camera()
		KEY_ENTER, KEY_KP_ENTER: _start_race()
		KEY_ESCAPE: _leave()


## Gamepad buttons: Start = join / start the race, Y = camera, Back (View / Share) = leave.
func _input(event: InputEvent) -> void:
	if _touch and not _touch_on and event is InputEventScreenTouch:
		_touch_mode()
	var b := event as InputEventJoypadButton
	if b == null or not b.pressed:
		return
	match b.button_index:
		JOY_BUTTON_START:
			if _form.visible:
				_join()
			else:
				_start_race()
		JOY_BUTTON_Y: _cycle_camera()
		JOY_BUTTON_BACK: _leave()


func _cycle_camera() -> void:
	if _my_id != "":
		_view.cam_mode = (_view.cam_mode + 1) % View3D.CHASE_VIEWS.size()


func _start_race() -> void:
	if _my_id != "" and _ws:
		var st := int(_fb.get("st", 0))
		if (st == 0 or st == 3) and int(_fb.get("host", 0)) == 1:
			_ws.send_text('{"t":"start"}')          # same as a phone's Start race button (race host only)


func _leave() -> void:
	if _my_id != "" and _ws:
		_ws.close()


# ------------------------------------------------------------------ HUD

func _update_hud(dt: float) -> void:
	var me: DriftCar = players[_my_id].car if players.has(_my_id) else null
	if _touch:
		_touch.visible = _touch_on and _my_id != "" and not _form.visible
		if _form.visible:
			_sync_controls_picker()
		var stt := int(_fb.get("st", 0))
		_touch.show_start = (stt == 0 or stt == 3) and int(_fb.get("host", 0)) == 1
	_tach.visible = me != null and not _fb.is_empty()
	if _my_id != "" and track == null:
		# not just an empty green field. The TV sends the track when a driver joins; a TV game in a
		# browser tab that isn't showing is paused by the browser, and then nothing comes.
		_wait_map += dt
		_center.text = "Loading the race…" if _wait_map < 4.0 else "Waiting for the TV…\nkeep its game on screen"
	elif _wait_map > 0.0:
		_wait_map = 0.0
		_center.text = ""
	if _touch and _touch.visible:
		# a phone: the rev counter beside the pedals, not over the road
		var r := _touch.tach_rect()
		_tach.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_tach.position = _touch.position + r.position
		_tach.size = r.size
		_info.position = Vector2(_touch.position.x + 16, _touch.size.y * 0.12)   # under the buttons, not behind them
	if me == null or _fb.is_empty():
		_info.text = ""
		_engine.stop()
		return
	me.rpm = float(_fb.get("rpm", 900))
	me.slip_deg = float(_fb.get("sl", 0))
	var g := int(_fb.get("gr", 1))
	me.gear = maxi(1, g)
	_tach.show_car(me.rpm, me.redline, float(_fb.get("v", 0)), "R" if g < 0 else str(g))
	_engine.setup()
	_engine.update(dt, me)
	_engine.crash(float(_fb.get("hit", 0)))
	var st := int(_fb.get("st", 0))
	var n := int(_fb.get("n", 1))
	var lap := "%d / %d" % [int(_fb.get("lap", 1)), int(_fb.get("laps", 1))]
	match st:
		0:
			_info.text = "On the grid   (%d driver%s)    %s" % [n, "" if n == 1 else "s",
				"%s: start the race" % ("Start race" if _touch_on else "Enter / Start") if int(_fb.get("host", 0)) == 1 else "waiting for the first driver to start"]
			_center.text = ""
		1:
			_info.text = ""
			var cd := int(ceil(float(_fb.get("cd", 0))))
			_center.text = str(cd) if cd > 0 else "GO!"
		2:
			var fin2 := int(_fb.get("fin", 0))
			_info.text = ("Finished %s" % Director.place(fin2)) if fin2 > 0 else "P%d / %d     Lap %s" % [int(_fb.get("pos", 1)), n, lap]
			var end := int(_fb.get("end", -1))
			_center.text = ("Race ends in %d" % end) if end >= 0 and fin2 == 0 else ""
		3:
			var fin := int(_fb.get("fin", 0))
			_info.text = ""
			_center.text = ("Finished P%d" % fin) if fin > 0 else "Race over"
			_info.text = ("%s: race again" % ("Start race" if _touch_on else "Enter / Start")) if int(_fb.get("host", 0)) == 1 else ""
