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


func _pt(u: float) -> Vector2:
	return Vector2(size.x * (0.04 + 0.92 * u), size.y * (0.5 - 0.3 * pow(u, 1.15)))


## Scale (1..N thousand rpm, last thousand red) follows the car's redline; revs, speed and gear are live.
func _draw() -> void:
	var w := size.x
	var h := size.y
	var font := _get_font()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	var n := ceili(redline / 1000.0)
	var segs := n * 2
	for i in segs:
		var r0 := i * 500.0
		var u0 := float(i) / segs
		var u1 := (i + 0.8) / segs
		var p0 := _pt(u0)
		var p1 := _pt(u1)
		var th := h * (0.11 + 0.07 * u0)
		var sk := th * 0.45
		var poly := PackedVector2Array([p0 + Vector2(sk, -th), p1 + Vector2(sk, -th), p1, p0])
		if rpm > r0 + 60.0:
			var c := _colour(r0)
			var glow := PackedVector2Array()
			var mid := (p0 + p1) * 0.5 + Vector2(sk * 0.5, -th * 0.5)
			for q in poly:
				glow.append(mid + (q - mid) * 1.35)
			draw_colored_polygon(glow, Color(c, 0.25))
			draw_colored_polygon(poly, c)
		else:
			draw_colored_polygon(poly, Color(1, 1, 1, 0.09))
		if i % 2 == 0 and i > 0:
			var col := Color(1, 0.3, 0.3) if r0 >= redline - 1000.0 else Color(0.85, 0.86, 0.9)
			var fs := int(h * 0.14)
			var lw := font.get_string_size(str(int(r0 / 1000.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, p0 + Vector2(sk - lw * 0.5, -th - 3), str(int(r0 / 1000.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	# bottom row, right-aligned: speed, km/h, and the gear beside it
	var hot := rpm >= redline - 1000.0
	var gs := h * 0.4
	var gx := w - gs - w * 0.03
	var gy := h - gs - h * 0.07
	var speed_right := gx - w * 0.04
	var unit_fs := int(h * 0.15)
	var unit_w := font.get_string_size("km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, unit_fs).x
	draw_string(font, Vector2(speed_right - unit_w, h * 0.91), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, unit_fs, Color(0.62, 0.86, 1.0))
	var big := int(h * 0.46)
	var txt := str(roundi(kmh))
	var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big).x
	var base := Vector2(speed_right - unit_w - 4.0 - tw, h * 0.93)
	draw_string(font, base + Vector2(0, 2), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big, Color(0.37, 0.89, 1.0, 0.45))
	draw_string(font, base, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big, Color(0.9, 0.98, 1.0))
	var box := PackedVector2Array([Vector2(gx + gs * 0.18, gy), Vector2(gx + gs, gy), Vector2(gx + gs * 0.82, gy + gs), Vector2(gx, gy + gs), Vector2(gx + gs * 0.18, gy)])
	draw_polyline(box, Color(1, 0.25, 0.25) if hot else Color(1, 1, 1, 0.5), 2.0)
	var gfs := int(gs * 0.78)
	var gw := font.get_string_size(gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs).x
	draw_string(font, Vector2(gx + (gs - gw) * 0.5, gy + gs * 0.8), gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, gfs,
			RED if hot else Color.WHITE)
