class_name TouchDrive
extends Control
## Touch controls for driving from a phone or tablet in the 3D driver screen (pc_client.gd), the same
## two ways as the phone controller page (server/public/index.html):
##   wheel  the steering wheel under the left thumb (circle your thumb round it, up to 3/4 of a turn
##          each way; let go and it follows the car back to centre), handbrake and pedals on the right
##   tilt   hold the phone sideways and turn it like a wheel; brake and the handbrake above it on the
##          left, gas on the right
## Plus buttons for what a keyboard does: switch Wheel / Tilt, camera, start the race, leave.
## Tilt reads the phone's motion sensor through the page (installed once, see _install_js); iPhones
## ask for permission on the first touch.

signal camera
signal start
signal leave

const WHEEL_LOCK_DEG := 270.0
const TILT_LOCK_DEG := 40.0
const TILT_DEADZONE := 2.0

var mode := "wheel"
var steer := 0.0                 # -1..1, + = left
var touching := false            # holding the wheel (or tilting): else the wheel self-centres
var gas := 0.0
var brake := 0.0
var hand := false
var car_steer := 0.0             # the car's real wheel angle (-1..1, + = left) from the race

var _wheel_deg := 0.0            # + = clockwise = right
var _steer_touch := -1
var _last_ang = null
var _pedal_touch := {}           # touch index -> "gas" / "brake" / "hand"
var _wheel_tex: Texture2D
var _gas_tex: Texture2D
var _brake_tex: Texture2D
var _tilt_raw := 0.0
var _tilt_side := -1.0
var _tilt_seen := false
var _buttons := {}               # name -> Rect2 (top bar)


static func wanted() -> bool:
	if OS.has_feature("web_android") or OS.has_feature("web_ios") or OS.has_feature("mobile"):
		return true
	if OS.has_feature("web"):
		var t = JavaScriptBridge.eval("navigator.maxTouchPoints > 0 || ('ontouchstart' in window) || /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent)")
		return t == true
	return OS.has_environment("DM_TOUCH")


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wheel_tex = load("res://assets/ui/steering_wheel.png")
	_gas_tex = load("res://assets/ui/pedal_accelerator.png")
	_brake_tex = load("res://assets/ui/pedal_brake.png")
	if OS.has_feature("web"):
		_install_js()
		var saved = JavaScriptBridge.eval("localStorage.getItem('dm3_mode') || ''")
		if saved == "tilt":
			mode = "tilt"


## The page side: motion readings (as the phone controller works them out), and on the first touch:
## ask for motion access (iPhones), go full screen and hold landscape.
func _install_js() -> void:
	JavaScriptBridge.eval("""
	if (!window.dmTilt) {
		window.dmTilt = { raw: 0, side: -1, seen: false };
		const ios = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
		addEventListener('devicemotion', e => {
			const g = e.accelerationIncludingGravity;
			if (!g || g.x == null || g.y == null) return;
			let ux = g.x, uy = g.y;
			if (ios) { ux = -ux; uy = -uy; }
			if (Math.hypot(ux, uy) < 3) return;
			const raw = Math.atan2(-ux, uy) * 180 / Math.PI;
			if (Math.abs(raw) > 30 && Math.abs(raw) < 150) dmTilt.side = Math.sign(raw);
			dmTilt.raw = raw; dmTilt.seen = true;
		});
		const first = () => {
			document.removeEventListener('touchend', first);
			try { if (typeof DeviceMotionEvent !== 'undefined' && DeviceMotionEvent.requestPermission) DeviceMotionEvent.requestPermission().catch(() => {}); } catch (e) {}
			try {
				const el = document.documentElement;
				const fs = el.requestFullscreen || el.webkitRequestFullscreen;
				if (fs && !document.fullscreenElement) fs.call(el).then(() => { try { screen.orientation.lock('landscape').catch(() => {}); } catch (e) {} }).catch(() => {});
			} catch (e) {}
			try { navigator.wakeLock && navigator.wakeLock.request('screen').catch(() => {}); } catch (e) {}
		};
		document.addEventListener('touchend', first);
	}
	""", true)


func set_mode(m: String) -> void:
	mode = m
	_steer_touch = -1
	_pedal_touch.clear()
	gas = 0.0; brake = 0.0; hand = false
	_wheel_deg = -car_steer * WHEEL_LOCK_DEG
	if OS.has_feature("web"):
		JavaScriptBridge.eval("localStorage.setItem('dm3_mode', '%s')" % m)
	queue_redraw()


func _process(dt: float) -> void:
	if not visible:
		return
	if mode == "tilt":
		_read_tilt()
		touching = true
		steer = _tilt_steer() if _tilt_seen else 0.0
	else:
		touching = _steer_touch >= 0
		if not touching:
			_wheel_deg += (-car_steer * WHEEL_LOCK_DEG - _wheel_deg) * (1.0 - exp(-14.0 * dt))
		steer = -_wheel_deg / WHEEL_LOCK_DEG
	queue_redraw()


func _read_tilt() -> void:
	if not OS.has_feature("web"):
		return
	var s = JavaScriptBridge.eval("window.dmTilt ? JSON.stringify(dmTilt) : ''")
	if typeof(s) != TYPE_STRING or s == "":
		return
	var d = JSON.parse_string(s)
	if d is Dictionary:
		_tilt_raw = float(d.get("raw", 0.0))
		_tilt_side = float(d.get("side", -1.0))
		_tilt_seen = bool(d.get("seen", false))


## + = left, as the phone page's tiltToSteer with its default (uncalibrated) setting.
func _tilt_steer() -> float:
	var d := _tilt_raw - _tilt_side * 90.0
	d = wrapf(d, -180.0, 180.0)
	var x := maxf(0.0, absf(d) - TILT_DEADZONE) / (TILT_LOCK_DEG - TILT_DEADZONE)
	return -signf(d) * minf(1.0, x)


# ------------------------------------------------------------------ layout

func _sz() -> Vector2:
	return size


func _wheel_rect() -> Rect2:
	# small, in the bottom-left corner (like a phone game's move stick): the road stays in view.
	# Grabbing works anywhere on the lower left, not only on the drawing.
	var s := _sz()
	var d := s.y * 0.40
	var m := s.y * 0.04
	return Rect2(Vector2(m * 1.5, s.y - d - m), Vector2(d, d))


## The pedals in the bottom-right corner (or brake left / gas right when tilting): name -> Rect2.
func _pads() -> Dictionary:
	var s := _sz()
	var m := s.y * 0.04
	var pw := s.y * 0.15          # pedal width
	var ph := s.y * 0.30          # pedal height
	var hb := s.y * 0.13          # handbrake button
	if mode == "tilt":
		return {
			"hand": Rect2(Vector2(m * 1.5, s.y - m - ph - hb - 10), Vector2(pw, hb)),
			"brake": Rect2(Vector2(m * 1.5, s.y - m - ph), Vector2(pw, ph)),
			"gas": Rect2(Vector2(s.x - m * 1.5 - pw, s.y - m - ph), Vector2(pw, ph)),
		}
	# brake and gas along the bottom-right edge, the handbrake right above them
	var gx := s.x - m * 1.5 - pw
	var bx := gx - 10 - pw
	return {
		"hand": Rect2(Vector2(bx, s.y - m - ph - 10 - hb), Vector2(pw * 2 + 10, hb)),
		"brake": Rect2(Vector2(bx, s.y - m - ph), Vector2(pw, ph)),
		"gas": Rect2(Vector2(gx, s.y - m - ph), Vector2(pw, ph)),
	}


## Where the rev counter goes (pc_client.gd puts it there): left of the pedals, out of the way.
func tach_rect() -> Rect2:
	var s := _sz()
	var m := s.y * 0.04
	var th := s.y * 0.2
	var tw := th * 2.0
	if mode == "tilt":
		return Rect2(Vector2(s.x * 0.5 - tw * 0.5, s.y - m - th), Vector2(tw, th))
	var left: float = (_pads().brake as Rect2).position.x
	return Rect2(Vector2(left - 14 - tw, s.y - m - th), Vector2(tw, th))


func _layout_buttons() -> void:
	# small, along the top-left edge
	var s := _sz()
	var bh := s.y * 0.07
	var y := s.y * 0.03
	var x := s.x * 0.28
	_buttons = {
		"mode": Rect2(Vector2(x, y), Vector2(bh * 4.0, bh)),            # "Use Phone steering"
		"camera": Rect2(Vector2(x + bh * 4.0 + 8, y), Vector2(bh * 2.1, bh)),
		"leave": Rect2(Vector2(x + bh * 6.1 + 16, y), Vector2(bh * 1.8, bh)),
		"start": Rect2(Vector2(s.x * 0.5 - bh * 2.0, s.y * 0.2), Vector2(bh * 4.0, bh * 1.3)),
	}


var show_start := false          # pc_client: the race host on the grid / after a race


func _draw() -> void:
	_layout_buttons()
	var font := get_theme_default_font()
	var fs := int(_sz().y * 0.03)
	var pads := _pads()
	if mode == "wheel":
		var r := _wheel_rect()
		draw_set_transform(r.get_center(), deg_to_rad(_wheel_deg), Vector2.ONE)
		draw_texture_rect(_wheel_tex, Rect2(-r.size * 0.5, r.size), false, Color(1, 1, 1, 0.8))
		draw_set_transform(Vector2.ZERO)
	for k in pads:
		var p: Rect2 = pads[k]
		var on: bool = (k == "hand" and hand) or (k == "gas" and gas > 0.0) or (k == "brake" and brake > 0.0)
		var bg := Color(0.11, 0.12, 0.15, 0.45)
		if k == "hand":
			bg = Color(0.91, 0.27, 0.24, 0.85) if on else Color(0.16, 0.18, 0.22, 0.5)
		draw_rect(p, bg, true)
		if k == "hand":
			draw_string(font, Vector2(p.position.x, p.get_center().y + fs * 0.35), "HAND", HORIZONTAL_ALIGNMENT_CENTER, p.size.x, fs, Color(0.85, 0.87, 0.9))
			continue
		var v := gas if k == "gas" else brake
		if v > 0.0:
			draw_rect(Rect2(p.position, Vector2(p.size.x, p.size.y * v)), Color(0.23, 0.82, 0.42, 0.28) if k == "gas" else Color(0.91, 0.27, 0.24, 0.28), true)
		var tex := _gas_tex if k == "gas" else _brake_tex
		var ts := tex.get_size()
		var fit := minf(p.size.x * 0.8 / ts.x, p.size.y * 0.66 / ts.y)
		var tsz := ts * fit
		var tp := Vector2(p.get_center().x - tsz.x * 0.5, p.position.y + p.size.y * 0.08 + v * p.size.y * 0.1)
		draw_texture_rect(tex, Rect2(tp, tsz * Vector2(1.0, 1.0 - v * 0.1)), false)
		draw_string(font, Vector2(p.position.x, p.end.y - fs * 0.6), "GAS" if k == "gas" else "BRAKE", HORIZONTAL_ALIGNMENT_CENTER, p.size.x, int(fs * 0.85), Color(0.6, 0.63, 0.68))
	for k in _buttons:
		if k == "start" and not show_start:
			continue
		var b: Rect2 = _buttons[k]
		var txt := {"mode": "Phone steering" if mode == "wheel" else "Finger steering", "camera": "Camera", "start": "Start race", "leave": "Leave"}[k] as String
		if k == "mode":
			txt = "Use " + txt
		draw_rect(b, Color(1.0, 0.76, 0.1, 0.95) if k == "start" else Color(0.1, 0.11, 0.13, 0.55), true)
		draw_string(font, Vector2(b.position.x, b.get_center().y + fs * 0.35), txt, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, fs,
			Color(0.07, 0.07, 0.07) if k == "start" else Color(0.92, 0.93, 0.95))
	if _sz().y > _sz().x:
		draw_string(font, Vector2(0, _sz().y * 0.45), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, _sz().x, fs * 2, Color(1, 0.85, 0.5))
	if mode == "tilt" and not _tilt_seen:
		draw_string(font, Vector2(0, _sz().y * 0.3), "Tap the screen to allow motion, then turn the phone to steer", HORIZONTAL_ALIGNMENT_CENTER, _sz().x, fs, Color(1, 0.85, 0.5))


# ------------------------------------------------------------------ touches

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		var p := get_global_transform_with_canvas().affine_inverse() * t.position
		if t.pressed:
			_touch_down(t.index, p)
		else:
			_touch_up(t.index)
	elif event is InputEventScreenDrag:
		var dr := event as InputEventScreenDrag
		var p2 := get_global_transform_with_canvas().affine_inverse() * dr.position
		_touch_move(dr.index, p2)


func _touch_down(i: int, p: Vector2) -> void:
	for k in _buttons:
		if (_buttons[k] as Rect2).has_point(p) and (k != "start" or show_start):
			match k:
				"mode": set_mode("tilt" if mode == "wheel" else "wheel")
				"camera": camera.emit()
				"start": start.emit()
				"leave": leave.emit()
			get_viewport().set_input_as_handled()
			return
	var pads := _pads()
	for k in pads:
		if (pads[k] as Rect2).has_point(p):
			_pedal_touch[i] = k
			_press(k, p, pads[k])
			get_viewport().set_input_as_handled()
			return
	if mode == "wheel" and _steer_touch < 0 and p.x < _sz().x * 0.4 and p.y > _sz().y * 0.35:
		_steer_touch = i
		_last_ang = _finger_angle(p)
		get_viewport().set_input_as_handled()


func _touch_move(i: int, p: Vector2) -> void:
	if i == _steer_touch:
		var a = _finger_angle(p)
		if a != null and _last_ang != null:
			var d := wrapf(float(a) - float(_last_ang), -180.0, 180.0)
			_wheel_deg = clampf(_wheel_deg + d, -WHEEL_LOCK_DEG, WHEEL_LOCK_DEG)
		_last_ang = a
	elif _pedal_touch.has(i):
		var k: String = _pedal_touch[i]
		_press(k, p, _pads()[k])


func _touch_up(i: int) -> void:
	if i == _steer_touch:
		_steer_touch = -1
		_last_ang = null
	if _pedal_touch.has(i):
		var k: String = _pedal_touch[i]
		_pedal_touch.erase(i)
		if k == "gas": gas = 0.0
		elif k == "brake": brake = 0.0
		else: hand = false


## How hard: where your thumb is on the pedal, top = barely, bottom = flat out (as the phone page).
func _press(k: String, p: Vector2, r: Rect2) -> void:
	if k == "hand":
		hand = true
		return
	var f := clampf(((p.y - r.position.y) / r.size.y - 0.08) / 0.84, 0.05, 1.0)
	if k == "gas":
		gas = f
	else:
		brake = f


func _finger_angle(p: Vector2):
	var r := _wheel_rect()
	var d := p - r.get_center()
	if d.length() < r.size.x * 0.06:
		return null                     # too close to the hub to read a direction
	return rad_to_deg(atan2(d.y, d.x))
