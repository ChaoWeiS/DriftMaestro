extends Control
class_name Tachometer
## Rev counter and speedo for the TV (single player): a rising bar of lit
## segments, 1..N thousand rpm with the last thousand in red, big speed, gear box.

var rpm := 0.0
var redline := 7500.0
var kmh := 0.0
var gear_text := "1"

const CYAN := Color(0.09, 0.84, 1.0)
const YELLOW := Color(1.0, 0.77, 0.19)
const ORANGE := Color(1.0, 0.54, 0.12)
const RED := Color(1.0, 0.18, 0.18)


func show_car(p_rpm: float, p_redline: float, p_kmh: float, p_gear: String) -> void:
	rpm = p_rpm
	redline = p_redline
	kmh = p_kmh
	gear_text = p_gear
	queue_redraw()


func _colour(r: float) -> Color:
	if r >= redline - 1000.0:
		return RED
	if r < redline * 0.38:
		return CYAN
	if r < redline * 0.55:
		return YELLOW
	return ORANGE


const FONT_FILE := "res://assets/fonts/exo2-800-italic.woff2"
var _font: Font


func _get_font() -> Font:
	if _font == null:
		_font = load(FONT_FILE) as Font
		if _font == null:
			_font = get_theme_default_font()
	return _font


## Shape: an L with a rounded corner hugging the speed: up its left side, round the corner, along its top.
## Laid out from the text itself (sized for a 3-digit speed so it doesn't move as the speed changes).
var _l := {}

func _layout(font: Font) -> void:
	var w := size.x
	var h := size.y
	var fs := int(h * 0.5)
	var us := int(h * 0.13)
	var base := h * 0.96
	var gs := h * 0.36
	var gx := w - gs - 3.0
	var unit_w := font.get_string_size("km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, us).x
	var num_w := font.get_string_size("188", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var speed_right := gx - 6.0
	var speed_left := speed_right - unit_w - 4.0 - num_w
	var y_top := base - fs * 0.74 - h * 0.08
	var y_bot := h * 0.98
	_l = {"fs": fs, "us": us, "base": base, "gs": gs, "gx": gx, "gy": base - gs, "unit_w": unit_w,
		"speed_right": speed_right, "x0": speed_left - h * 0.07, "y_top": y_top, "y_bot": y_bot,
		"x_end": w - 3.0, "rc": minf(h * 0.34, (y_bot - y_top) * 0.8)}


## Point and outward normal at fraction u along the L.
func _path(u: float) -> Array:
	var x0: float = _l.x0
	var y_top: float = _l.y_top
	var rc: float = _l.rc
	var up: float = (_l.y_bot - y_top) - rc
	var arc := PI * 0.5 * rc
	var along: float = (_l.x_end - x0) - rc
	var d := u * (up + arc + along)
	if d <= up:
		return [Vector2(x0, _l.y_bot - d), Vector2(-1, 0)]
	d -= up
	if d <= arc:
		var a := PI - d / rc
		var n := Vector2(cos(a), -sin(a))
		return [Vector2(x0 + rc, y_top + rc) + n * rc, n]
	d -= arc
	return [Vector2(x0 + rc + d, y_top), Vector2(0, -1)]


## Scale (1..N thousand rpm, last thousand red) follows the car's redline; revs, speed and gear are live.
func _draw() -> void:
	var h := size.y
	var font := _get_font()
	_layout(font)
	var n := ceili(redline / 1000.0)
	var segs := n * 2
	for i in segs:
		var r0 := i * 500.0
		var u0 := float(i) / segs
		var u1 := (i + 0.8) / segs
		var inner := PackedVector2Array()
		var outer := PackedVector2Array()
		for k in 5:
			var u := lerpf(u0, u1, k / 4.0)
			var pn := _path(u)
			inner.append(pn[0])
			outer.append(pn[0] + pn[1] * h * (0.06 + 0.04 * u))
		outer.reverse()
		var poly := inner + outer
		if rpm > r0 + 60.0:
			var c := _colour(r0)
			var mid := Vector2.ZERO
			for q in poly:
				mid += q
			mid /= poly.size()
			var glow := PackedVector2Array()
			for q in poly:
				glow.append(mid + (q - mid) * 1.3)
			draw_colored_polygon(glow, Color(c, 0.25))
			draw_colored_polygon(poly, c)
		else:
			draw_colored_polygon(poly, Color(1, 1, 1, 0.12))
		if i % 2 == 0 and i > 0:
			var pn0 := _path(u0)
			var off := h * (0.06 + 0.04 * u0) + h * 0.08
			var col := Color(1, 0.3, 0.3) if r0 >= redline - 1000.0 else Color(0.85, 0.86, 0.9)
			var lfs := int(h * 0.11)
			var label := str(int(r0 / 1000.0))
			var sz := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs)
			var at: Vector2 = pn0[0] + pn0[1] * off
			draw_string(font, at + Vector2(-sz.x * 0.5, lfs * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs, col)
	# inside the L: speed, km/h, and the gear beside it
	var hot := rpm >= redline - 1000.0
	var base: float = _l.base
	var sr: float = _l.speed_right
	var uw: float = _l.unit_w
	draw_string(font, Vector2(sr - uw, base - 1.0), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, _l.us, Color(0.62, 0.86, 1.0))
	var txt := str(roundi(kmh))
	var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, _l.fs).x
	var at_speed := Vector2(sr - uw - 4.0 - tw, base)
	draw_string(font, at_speed + Vector2(0, 2), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, _l.fs, Color(0.37, 0.89, 1.0, 0.45))
	draw_string(font, at_speed, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, _l.fs, Color(0.9, 0.98, 1.0))
	var gs: float = _l.gs
	var gx: float = _l.gx
	var gy: float = _l.gy
	var box := PackedVector2Array([Vector2(gx + gs * 0.18, gy), Vector2(gx + gs, gy), Vector2(gx + gs * 0.82, gy + gs), Vector2(gx, gy + gs), Vector2(gx + gs * 0.18, gy)])
	draw_polyline(box, Color(1, 0.25, 0.25) if hot else Color(1, 1, 1, 0.5), 2.0)
	var gfs := int(gs * 0.78)
	var gw := font.get_string_size(gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs).x
	draw_string(font, Vector2(gx + (gs - gw) * 0.5, gy + gs * 0.8), gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs,
			RED if hot else Color.WHITE)
