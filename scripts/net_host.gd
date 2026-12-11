extends Node
## Connects the TV game to the relay server (server/server.js).
##
## The server gives us a room code; phones join with it. Each phone becomes a
## car through game.gd's add_player / set_player_input / remove_player.
## We send each phone a little feedback (its car's wheel angle, speed, drift)
## so the on-screen wheel can self-centre and the phone can buzz.
##
## If the server isn't running, the TV shows how to start it and keeps retrying.

## Relay server address. Default: the hosted server on Render.
## To use a server on this PC instead (npm start in server/), set
## Project Settings > driftmaestro/server_url to  ws://127.0.0.1:8080/ws
## or run with  -- --server=ws://127.0.0.1:8080/ws
@export var server_ws := "wss://driftmaestro-relay.onrender.com/ws"
@export var feedback_hz := 20.0

var server_http := ""

## Replaced with the commit id by the GitHub build (.github/workflows/build.yml).
const BUILD := "dev"

@onready var game = get_parent()   # game.gd

var room_code := ""
var join_url := ""
var _ws := _new_socket()


## Big buffers: a long track (Akina, with its terrain) makes a map message well over the
## 64 KB default, which would otherwise be dropped without a word.
static func _new_socket() -> WebSocketPeer:
	var ws := WebSocketPeer.new()
	ws.outbound_buffer_size = 1 << 20
	ws.inbound_buffer_size = 1 << 20
	return ws
var _last_state := WebSocketPeer.STATE_CLOSED
var _retry_in := 0.0
var _fb_timer := 0.0
var _net_ids: Array[String] = []
var _waiting: Array[Dictionary] = []   # joins held while a race is on (they come in when it ends)
var active := false                 # only in Multiplayer (game.gd calls start / stop)
var _attempts := 0
var _server_ver := "?"
var _version_label: Label

var _panel: PanelContainer
var _panel_wanted := true
var _qr: TextureRect
var _title: Label
var _info: Label
var _http: HTTPRequest


func _ready() -> void:
	game.track_changed.connect(func(): _send_map())
	game.race_state_changed.connect(_on_race_state)
	if ProjectSettings.has_setting("driftmaestro/server_url"):
		var configured := String(ProjectSettings.get_setting("driftmaestro/server_url")).strip_edges()
		if configured != "":
			server_ws = configured
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--server="):
			server_ws = arg.trim_prefix("--server=")
	if OS.has_feature("web"):
		# web version: ?server=wss://... in the page address picks another relay
		var from_url = JavaScriptBridge.eval("new URLSearchParams(location.search).get('server') || ''")
		if typeof(from_url) == TYPE_STRING and from_url != "":
			server_ws = from_url
	if not server_ws.ends_with("/ws"):
		server_ws = server_ws.trim_suffix("/") + "/ws"
	server_http = server_ws.replace("wss://", "https://").replace("ws://", "http://").trim_suffix("/ws")
	_build_panel()
	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_on_qr_loaded)
	_panel.visible = false
	_show_offline()


## Multiplayer chosen: connect to the server and show the QR panel.
func start() -> void:
	active = true
	_panel_wanted = true
	_panel.visible = true
	_retry_in = 0.0
	_attempts = 0
	_show_offline()


## Back to the menu / single player: drop the connection and phone players.
## Phones show "TV disconnected" and rejoin when the lobby opens again.
func stop() -> void:
	if not active:
		return
	active = false
	_panel.visible = false
	_ws.close()
	_on_disconnected()
	_last_state = WebSocketPeer.STATE_CLOSED


func _process(dt: float) -> void:
	if not active:
		return
	_panel.visible = _panel_wanted and not (game.mode == "single" and game.solo_id != "")
	_ws.poll()
	var state := _ws.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		if _last_state != WebSocketPeer.STATE_OPEN:
			_attempts = 0
			_title.text = "Connected"
			_info.text = "Getting a room code…"
			var hello := {"t": "host", "code": room_code}
			if game.mode == "single" and game.solo_ctl != "":
				hello["solo"] = game.solo_ctl     # the QR opens the phone straight into this mode
			_send(hello)
		while _ws.get_available_packet_count() > 0:
			_handle(_ws.get_packet().get_string_from_utf8())
		_fb_timer += dt
		if _fb_timer >= 1.0 / feedback_hz:
			_fb_timer = 0.0
			_send_feedback()
			if not _net_ids.is_empty():
				_send_world()
	elif state == WebSocketPeer.STATE_CLOSED:
		if _last_state != WebSocketPeer.STATE_CLOSED:
			_on_disconnected()
		_retry_in -= dt
		if _retry_in <= 0.0:
			_retry_in = 2.0
			_attempts += 1
			_ws = _new_socket()
			var err := _ws.connect_to_url(server_ws)
			_show_offline()
			if err != OK:
				_info.text += "\n\n(can't start connection: error %d)" % err
	_last_state = state


## Where a PC joins in 3D: this page's own address on the web build (the 3D preview).
func _pc_url() -> String:
	if not OS.has_feature("web"):
		return ""
	var u = JavaScriptBridge.eval("location.origin + location.pathname")
	return String(u).replace("index.html", "") if typeof(u) == TYPE_STRING else ""


## Can drivers join now? Yes while free driving and on the results screen; no from the
## countdown until the race ends.
func _race_open() -> bool:
	return int(game.state) == 0 or int(game.state) == 3     # game.gd State: LOBBY 0, RESULTS 3


func _on_race_state() -> void:
	if _race_open() and not _waiting.is_empty():
		var held := _waiting.duplicate()
		_waiting.clear()
		for m in held:
			_handle(JSON.stringify(m))
	_update_join_text()


func _update_join_text() -> void:
	if room_code == "" or game.mode != "multi":
		return
	if _race_open():
		_title.text = "Scan to join"
		_info.text = "or open  %s\nand enter code  %s" % [join_url.split("?")[0], room_code]
		var pc := _pc_url()
		if pc != "":
			_info.text += "\n\nPC driver (3D):\n%s?join=%s" % [pc, room_code]
	else:
		_title.text = "Race on"
		_info.text = "Joining is closed until\nthis race finishes.\n\nCode  %s" % room_code
		if not _waiting.is_empty():
			_info.text += "\n\n%d waiting to join" % _waiting.size()


func _handle(text: String) -> void:
	var m = JSON.parse_string(text)
	if typeof(m) != TYPE_DICTIONARY:
		return
	match String(m.get("t", "")):
		"in":
			game.set_player_input(String(m.id), float(m.s), int(m.k) == 1, float(m.g), float(m.b), int(m.h) == 1)
		"start":
			# the race host (first to join, still here) pressed "Start race" (lobby or results only)
			if game.mode == "multi" and String(m.id) == game.race_host(_net_ids) and _race_open():
				game.start_race()
		"join":
			var id := String(m.id)
			if game.mode == "multi" and not _race_open():
				# a race is on: no joining mid-race. Hold them and let them in when it ends.
				_waiting.append(m)
				_send({"t": "wait", "id": id, "msg": "A race is on.<br>You'll join when it finishes."})
				_update_join_text()
				return
			if game.mode == "single" and game.solo_id != "" and game.solo_id != id:
				# single player already has its driver: tell this phone, then let it go
				_send({"t": "full", "id": id, "msg": "This is a single-player game and it already has a driver."})
				_send({"t": "kick", "id": id})
				return
			var car: DriftCar = game.add_player(id, String(m.get("name", "Driver")))
			var tune_in = m.get("tune", {})
			car.apply_tune(String(m.get("car", "street")), tune_in if typeof(tune_in) == TYPE_DICTIONARY else {})
			if typeof(tune_in) == TYPE_DICTIONARY and String(tune_in.get("color", "")).begins_with("#"):
				game.set_chosen_colour(id, Color.html(String(tune_in.color)))
			if not _net_ids.has(id):
				_net_ids.append(id)
			_send({"t": "assign", "id": id, "color": "#" + car.paint_color.to_html(false)})
			_send_map(id)
			if game.mode == "single":
				game.solo_phone_joined(id)
		"leave":
			var id := String(m.id)
			_waiting = _waiting.filter(func(w): return String(w.id) != id)
			game.remove_player(id)
			_net_ids.erase(id)
			if game.mode == "single" and id == game.solo_id:
				game.solo_phone_left()
		"room":
			room_code = String(m.code)
			join_url = String(m.url)
			_server_ver = String(m.get("ver", "old"))
			_update_version()
			if game.mode == "single":
				_title.text = "Single player"
				_info.text = "Scan with your phone to drive\n(%s mode)\n\nor open  %s\nand enter code  %s" % [
					"Tilt" if game.solo_ctl == "tilt" else "Wheel", join_url.split("?")[0], room_code]
			else:
				_title.text = "Scan to join"
				_info.text = "or open  %s\nand enter code  %s" % [join_url.split("?")[0], room_code]
				var pc := _pc_url()
				if pc != "":
					_info.text += "\n\nPC driver (3D):\n%s?join=%s" % [pc, room_code]
			if m.has("qr"):
				_set_qr(Marshalls.base64_to_raw(String(m.qr)))
			else:
				_http.cancel_request()
				_http.request("%s/qr/%s.png" % [server_http, room_code])


func _send_feedback() -> void:
	var positions := {}
	var k := 1
	for pid in game.standings():
		positions[pid] = k
		k += 1
	var host: String = game.race_host(_net_ids) if game.mode == "multi" else ""
	for id in _net_ids:
		if not game.players.has(id):
			continue
		var car: DriftCar = game.players[id].car
		var p: Dictionary = game.players[id]
		_send({
			"t": "fb", "id": id,
			"a": snappedf(car.steer_angle / deg_to_rad(car.max_steer_deg), 0.01),
			"d": 1 if car.drifting else 0,
			"v": roundi(car.speed * 3.6),
			"sl": roundi(car.slip_deg),
			# race: state 0 lobby / 1 countdown / 2 race / 3 results
			"st": int(game.state),
			"cd": game.countdown_left(),
			"lap": game.lap_display(id),
			"laps": game.laps,
			"pos": positions.get(id, 0),
			"n": game.players.size(),
			"fin": p.finish_pos,
			"rpm": roundi(car.rpm),
			"hit": snappedf(car.take_impact(), 0.1),   # hardest hit since the last update (crash sound)
			"host": 1 if id == host else 0,           # this driver has the Start button
			"end": ceili(game.end_left) if game.end_left >= 0.0 else -1,   # race ends in (s)
			"park": 1 if game.parked(id) else 0,
			"og": 1 if car.on_grass else 0,
			"gr": -1 if car.gear_label() == "R" else car.gear,
		})


## The track, so the phone can draw the surroundings. Sent to a phone when it
## joins, and to every phone when the track changes.
func _send_map(id: String = "") -> void:
	var t: Track = game.track
	if t == null:
		return
	var b := t.bounds
	var msg := {
		"t": "map",
		"name": t.name,
		"width": t.width,
		"pts": t.compact_points(),
		"marks": t.compact_markers(),
		"walls": game.active_walls(),
		"bounds": [b.position.x, b.position.y, b.size.x, b.size.y],
	}
	if t.open:
		var s0 := t.pose_at(t.start_dist())
		var s1 := t.pose_at(t.finish_dist())
		msg["open"] = true
		msg["start"] = [snappedf(s0.origin.x, 0.1), snappedf(s0.origin.y, 0.1), snappedf(s0.get_rotation(), 0.001)]
		msg["finish"] = [snappedf(s1.origin.x, 0.1), snappedf(s1.origin.y, 0.1), snappedf(s1.get_rotation(), 0.001)]
	if not t.terrain.is_empty():
		msg["terrain"] = t.terrain
	if game.active_walls() > 0.0:
		msg["wl"] = t.compact_walls(1)        # guardrail distances, left and right, per sent point
		msg["wr"] = t.compact_walls(-1)
	var props := packed_props(t)
	if not props.is_empty():
		msg["props"] = props                  # trees and rocks, drawn on the phones as on the TV
	if id != "":
		msg["id"] = id
	_send(msg)


## Every car's position for the phones' surround view (one message to all phones).
## Per car: [id, x, y, rotation, vx, vy, turn rate, front-wheel angle (-1..1), colour, sliding 0/1]
func _send_world() -> void:
	var cars := []
	for id in game.players:
		var car: DriftCar = game.players[id].car
		var p := car.position / DriftCar.METRE
		cars.append([
			id, snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(car.rotation, 0.001),
			snappedf(car.velocity.x, 0.01), snappedf(car.velocity.y, 0.01), snappedf(-car.yaw_rate, 0.001),
			snappedf(car.steer_angle / deg_to_rad(car.max_steer_deg), 0.01),
			car.paint_color.to_html(false),
			1 if car.is_sliding() else 0,
			car.body_id,
		])
	_send({"t": "w", "c": cars})


func _send(obj: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(obj))


func _on_disconnected() -> void:
	for id in _net_ids:
		game.remove_player(id)
	_net_ids.clear()
	_show_offline()


# ---------------------------------------------------------------- join panel
func _build_panel() -> void:
	var hud: CanvasLayer = get_node("../HUD")
	_panel = PanelContainer.new()
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.offset_left = -300
	_panel.offset_right = -24
	_panel.offset_top = 24
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.85)
	style.set_corner_radius_all(16)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	hud.add_child(_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)

	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 26)
	box.add_child(_title)

	_qr = TextureRect.new()
	_qr.custom_minimum_size = Vector2(240, 240)
	_qr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_qr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_qr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	box.add_child(_qr)

	_info = Label.new()
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(240, 0)
	_info.add_theme_font_size_override("font_size", 17)
	box.add_child(_info)

	# version in the bottom-right corner, to check that a refresh picked up the latest build
	_version_label = Label.new()
	_version_label.anchor_left = 1.0
	_version_label.anchor_right = 1.0
	_version_label.anchor_top = 1.0
	_version_label.anchor_bottom = 1.0
	_version_label.offset_left = -420
	_version_label.offset_right = -20
	_version_label.offset_top = -44
	_version_label.offset_bottom = -14
	_version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_version_label.add_theme_font_size_override("font_size", 16)
	_version_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	hud.add_child(_version_label)
	_update_version()


func _show_offline() -> void:
	# room_code is kept so phones can rejoin the same room when we reconnect
	_qr.texture = null
	var tries := "" if _attempts <= 1 else "\nattempt %d" % _attempts
	if server_ws.begins_with("wss://"):
		_title.text = "Connecting…"
		_info.text = "Waking up the online server.\nThe first connection can take up to a minute.\n\n%s%s" % [server_ws, tries]
	else:
		_title.text = "Phones: start the server"
		_info.text = "In the project folder run:\ncd server\nnpm install   (first time)\nnpm start\n\n%s%s" % [server_ws, tries]


func _update_version() -> void:
	_version_label.text = "game %s  ·  server %s" % [BUILD, _server_ver]


func _on_qr_loaded(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_set_qr(body)


func _set_qr(png: PackedByteArray) -> void:
	var img := Image.new()
	if img.load_png_from_buffer(png) == OK:
		_qr.texture = ImageTexture.create_from_image(img)


## Hide the join panel (e.g. during a race). Toggle with Tab.
## The join panel (QR code): game.gd hides it while racing, Tab brings it back.
func set_panel_shown(on: bool) -> void:
	_panel_wanted = on
	if _panel:
		_panel.visible = on and active


## The track's trees and rocks (TrackProps) for the phones, 6 bytes each: x and y in half metres
## (int16, little end first), the kind, then the heading (low 3 bits) and the size ((s - 0.5) * 20,
## high 5 bits). Base64 in "d", kind names in "k".
static func packed_props(t: Track) -> Dictionary:
	var P := TrackProps.for_track(t)
	var n: int = P.pos.size()
	if n == 0:
		return {}
	var b := PackedByteArray()
	b.resize(n * 6)
	for i in n:
		var p: Vector2 = P.pos[i]
		b.encode_s16(i * 6, clampi(roundi(p.x * 2.0), -32768, 32767))
		b.encode_s16(i * 6 + 2, clampi(roundi(p.y * 2.0), -32768, 32767))
		b[i * 6 + 4] = P.kind[i]
		var frame := posmod(roundi(P.rot[i] / TAU * TrackProps.FRAMES), TrackProps.FRAMES)
		var q := clampi(roundi((P.scale[i] - 0.5) * 20.0), 0, 31)
		b[i * 6 + 5] = frame | (q << 3)
	return {"k": P.kinds, "d": Marshalls.raw_to_base64(b)}
