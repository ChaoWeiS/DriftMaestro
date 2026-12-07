extends Node
class_name EngineAudio
## Engine sound for one car, from loops cut out of a real engine recording
## (tools/make_engine_from_recording.py): idle, on-throttle and off-throttle at
## several engine speeds. The two loops either side of the engine speed play,
## pitched to it and crossfaded; on/off blend follows the throttle. The car's
## idle..redline maps onto the recording's idle..sound_top (same as the phone).

const INFO_FILE := "res://assets/audio/engine.json"

class Layer:
	var player: AudioStreamPlayer
	var rpm: float
	var on_set: bool

var _on: Array[Layer] = []
var _off: Array[Layer] = []
var _idle_rpm := 850.0
var _load := 0.0
var _running := false
var _shelf: AudioEffectHighShelfFilter
var _whistle: AudioStreamPlayer
var _bov: AudioStreamPlayer
var _boost := 0.0
var _bov_ready := true
const BUS := "Engine"


## A bus with a high-shelf filter: full range always, top end turned down a little at low revs.
func _ensure_bus() -> void:
	var idx := AudioServer.get_bus_index(BUS)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, BUS)
		AudioServer.set_bus_send(idx, "Master")
		var hs := AudioEffectHighShelfFilter.new()
		hs.cutoff_hz = 2500.0
		hs.gain = db_to_linear(-9.0)
		AudioServer.add_bus_effect(idx, hs)
		var bass := AudioEffectLowShelfFilter.new()   # more body
		bass.cutoff_hz = 160.0
		bass.gain = db_to_linear(6.0)
		AudioServer.add_bus_effect(idx, bass)
	_shelf = AudioServer.get_bus_effect(idx, 0) as AudioEffectHighShelfFilter


func setup() -> void:
	if _running:
		return
	_running = true
	_ensure_bus()
	var f := FileAccess.open(INFO_FILE, FileAccess.READ)
	if f == null:
		return
	var info = JSON.parse_string(f.get_as_text())
	if typeof(info) != TYPE_DICTIONARY:
		return
	var turbo: Dictionary = info.get("turbo", {})
	if not turbo.is_empty():
		var wl := _make(String(turbo.get("whistle", "")), 1.0, true)
		if wl:
			_whistle = wl.player
			_whistle.bus = "Master"   # the whistle skips the engine's tone filter
		var bs := load("res://assets/audio/" + String(turbo.get("blow_off", ""))) as AudioStreamWAV
		if bs:
			bs = bs.duplicate() as AudioStreamWAV
			bs.loop_mode = AudioStreamWAV.LOOP_DISABLED
			_bov = AudioStreamPlayer.new()
			_bov.stream = bs
			add_child(_bov)
	var idle: Dictionary = info.get("idle", {})
	_idle_rpm = float(idle.get("rpm", 850))
	for kind: String in ["on", "off"]:
		var entries: Array = [idle]
		entries.append_array(info.get(kind, []))
		for e: Dictionary in entries:
			var layer := _make(String(e.get("file", "")), float(e.get("rpm", 1000)), kind == "on")
			if layer:
				(_on if kind == "on" else _off).append(layer)


func _make(file: String, rpm: float, on_set: bool) -> Layer:
	var stream := load("res://assets/audio/" + file) as AudioStreamWAV
	if stream == null:
		return null
	if stream.loop_mode == AudioStreamWAV.LOOP_DISABLED:
		stream = stream.duplicate() as AudioStreamWAV
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = int(stream.get_length() * stream.mix_rate)
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = -80.0
	p.bus = BUS
	add_child(p)
	p.play(randf() * stream.get_length())
	var l := Layer.new()
	l.player = p
	l.rpm = rpm
	l.on_set = on_set
	return l


func _weights(set: Array[Layer], r: float) -> PackedFloat32Array:
	var w := PackedFloat32Array()
	w.resize(set.size())
	if set.is_empty():
		return w
	if r <= set[0].rpm:
		w[0] = 1.0
	elif r >= set[set.size() - 1].rpm:
		w[set.size() - 1] = 1.0
	else:
		for i in set.size() - 1:
			if r >= set[i].rpm and r < set[i + 1].rpm:
				var x := (r - set[i].rpm) / (set[i + 1].rpm - set[i].rpm)
				w[i] = cos(x * PI * 0.5)
				w[i + 1] = sin(x * PI * 0.5)
	return w


func update(dt: float, car: DriftCar) -> void:
	if _on.is_empty():
		return
	var sr := _idle_rpm + (car.rpm - car.idle_rpm) / maxf(1.0, car.redline - car.idle_rpm) * (car.sound_top - _idle_rpm)
	_load = lerpf(_load, car.throttle, 1.0 - exp(-12.0 * dt))
	var master := 0.5 * (0.6 + 0.4 * car.rpm / maxf(1.0, car.redline))
	_update_turbo(dt, car)
	if _shelf:
		var x := clampf((car.rpm - car.idle_rpm) / maxf(1.0, car.redline - car.idle_rpm), 0.0, 1.0)
		_shelf.gain = db_to_linear(-9.0 + 9.0 * pow(x, 1.4) * (0.7 + 0.3 * _load))
	for pair in [[_on, sqrt(_load)], [_off, sqrt(1.0 - _load)]]:
		var set: Array[Layer] = pair[0]
		var g_set: float = pair[1]
		var w := _weights(set, sr)
		for i in set.size():
			set[i].player.volume_db = linear_to_db(maxf(w[i] * g_set * master, 0.0001))
			set[i].player.pitch_scale = clampf(sr / set[i].rpm, 0.1, 8.0)


## Boost builds with throttle at higher revs (spooling ~1 s) and drops fast when you lift: then "pssh".
func _update_turbo(dt: float, car: DriftCar) -> void:
	if _whistle == null or car.turbo <= 0.0:
		return
	var want := car.throttle * clampf((car.rpm - car.redline * 0.4) / (car.redline * 0.35), 0.0, 1.0)
	var rate := 1.6 if want > _boost else 7.0
	_boost = lerpf(_boost, want, 1.0 - exp(-rate * dt))
	_whistle.volume_db = linear_to_db(maxf(car.turbo * 0.035 * pow(_boost, 1.5), 0.0001))   # subtle: under the engine
	_whistle.pitch_scale = 0.55 + 0.45 * _boost
	if car.throttle > 0.6:
		_bov_ready = true
	if _bov and _bov_ready and car.throttle < 0.25 and _boost > 0.4:
		_bov_ready = false
		_bov.pitch_scale = randf_range(0.9, 1.1)
		_bov.volume_db = linear_to_db(car.turbo * 0.45 * minf(1.0, _boost * 1.3))
		_bov.play()


func stop() -> void:
	if not _running:
		return
	_running = false
	if _whistle:
		_whistle.queue_free()
		_whistle = null
	if _bov:
		_bov.queue_free()
		_bov = null
	for l in _on + _off:
		l.player.queue_free()
	_on.clear()
	_off.clear()
