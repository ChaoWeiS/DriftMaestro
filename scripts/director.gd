class_name Director
extends RefCounted
## The TV's spectator camera during a race: like a broadcast, it cuts between shots every 8 s.
##
## The rotation: everyone, then (in a random order) the leader, the last car, a car on its own and
## the closest battle, then everyone again, and so on. Each shot has an angle (the 3D view: from
## behind, in front, the side, above, circling), picked at random, always tracking the car.
## A car about to finish takes over: the camera zooms in on it as it crosses the line and stays
## on it for 8 s, unless the next car comes up to the line first (the next finisher always wins).
## A mouse drag / wheel on the TV takes the camera (double-click or double-tap gives it back).

const SHOT_SECS := 8.0
const ANGLES := ["chase", "front", "side", "top", "orbit", "chase", "side"]
const CLOSE_ANGLES := ["front", "side", "orbit", "chase"]
const BATTLE_GAP_M := 30.0          ## two cars this close on the road are a battle

var game                            # game.gd
## The current shot: kind ("all", "car", "pair", "finish"), ids (cars), angle, caption, t (seconds in),
## close (tight framing).
var shot := {"kind": "all", "ids": [], "angle": "top", "caption": "", "t": 0.0, "close": false}
var _queue: Array[String] = []
var _last_angle := ""


func _init(p_game) -> void:
	game = p_game


func reset() -> void:
	_queue.clear()
	_set_shot("all", [], "")


## Cars the camera is on (empty: frame everyone).
func subject_cars() -> Array[DriftCar]:
	var out: Array[DriftCar] = []
	if shot.kind == "all":
		return out
	for id: String in shot.ids:
		if game.players.has(id):
			out.append(game.players[id].car)
	return out


func caption() -> String:
	return String(shot.caption)


func update(dt: float) -> void:
	var st: int = game.state
	if st != 2:                                     # only while racing (State.RACE)
		if shot.kind != "all":
			reset()
		return
	shot.t = float(shot.t) + dt
	var f := _finish_focus()
	if f != "":
		if shot.kind != "finish" or shot.ids[0] != f:
			_set_shot("finish", [f], "", true)
		shot.caption = _finish_caption(f)
		return
	var gone := false
	for id: String in shot.ids:
		if not game.players.has(id):
			gone = true
	if shot.kind == "finish" or gone or float(shot.t) >= SHOT_SECS:
		_next()
	elif shot.kind == "car" or shot.kind == "pair":
		shot.caption = _caption_for(String(shot.get("role", "")), shot.ids)


# ------------------------------------------------------------------ finishing

## Who to watch finish: the car nearest the line on its last stretch, or the one that just crossed.
func _finish_focus() -> String:
	var holding := ""
	var latest := -INF
	for id: String in game.finishers:
		if not game.players.has(id):
			continue
		var ft: float = game.players[id].finish_time
		if game.race_time - ft < SHOT_SECS and ft > latest:
			latest = ft
			holding = id
	var coming := ""
	var nearest := INF
	for id: String in game.players:
		var left: float = game.metres_to_finish(id)
		var car: DriftCar = game.players[id].car
		# far enough out to see it come in: about 5 s of driving (closer if someone's celebrating)
		var reach := clampf(car.speed * (2.5 if holding != "" else 5.0), 30.0 if holding != "" else 50.0, 220.0)
		if left < reach and left < nearest:
			nearest = left
			coming = id
	return coming if coming != "" else holding


func _finish_caption(id: String) -> String:
	var p: Dictionary = game.players[id]
	if p.finish_pos != 0:
		return "%s  ·  %s" % [p.name, Director.place(int(p.finish_pos))]
	if game.track.open:
		return "%s  ·  heading for the finish" % p.name
	return "%s  ·  final lap" % p.name


static func place(n: int) -> String:
	var s := "th"
	if n % 100 < 11 or n % 100 > 13:
		s = {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th")
	return "%d%s%s" % [n, s, "!!" if n == 1 else "!"]


# ------------------------------------------------------------------ the rotation

func _next() -> void:
	for tries in 12:
		if _queue.is_empty():
			var rest: Array[String] = ["leader", "last", "solo", "battle"]
			rest.shuffle()
			_queue = ["all"]
			_queue.append_array(rest)
		var role: String = _queue.pop_front()
		if role == "all" and shot.kind == "all":
			continue                            # just had everyone: on to the next
		var ids := _pick(role)
		if role == "all":
			_set_shot("all", [], "")
			return
		if not ids.is_empty():
			_set_shot("pair" if ids.size() > 1 else "car", ids, _caption_for(role, ids))
			shot.role = role
			return
	_set_shot("all", [], "")


## Racing cars in race order (finished ones are parked, not worth a shot).
func _running() -> Array:
	return game.standings().filter(func(id): return game.players[id].finish_pos == 0)


func _pick(role: String) -> Array:
	var run := _running()
	if run.is_empty():
		return []
	match role:
		"all":
			return []
		"leader":
			return [run[0]]
		"last":
			return [run[-1]] if run.size() >= 2 else []
		"solo":
			# someone who isn't the leader or the last, if there is anyone
			var mid := run.slice(1, run.size() - 1) if run.size() > 2 else run
			return [mid.pick_random()]
		"battle":
			var best := []
			var gap := BATTLE_GAP_M
			for k in run.size() - 1:
				var d: float = game.gap_metres(run[k], run[k + 1])
				if d < gap:
					gap = d
					best = [run[k], run[k + 1]]
			return best
	return []


func _caption_for(role: String, ids: Array) -> String:
	if ids.is_empty():
		return ""
	var names := ids.map(func(id): return game.players[id].name if game.players.has(id) else "?")
	var pos: int = game.race_position(ids[0])
	match role:
		"leader":
			if pos == 1:
				return "Leading  ·  %s" % names[0]
		"last":
			return "P%d  ·  %s" % [pos, names[0]]
		"battle":
			return "Battle for P%d  ·  %s vs %s" % [pos, names[0], names[1]] if names.size() > 1 else ""
	return "P%d  ·  %s" % [pos, names[0]]


func _set_shot(kind: String, ids: Array, cap: String, close := false) -> void:
	var angles: Array = CLOSE_ANGLES if close else ANGLES
	var angle := "top"
	if kind != "all":
		angle = String(angles.pick_random())
		if angle == _last_angle:
			angle = String(angles.pick_random())
		_last_angle = angle
	shot = {"kind": kind, "ids": ids, "angle": angle, "caption": cap, "t": 0.0, "close": close}
