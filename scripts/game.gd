extends Node2D
## Runs a session on a track: a car per player, inputs, bumps, grass, laps
## and the race itself.
##
## Race flow:  LOBBY (free driving, players join)  ->  COUNTDOWN (cars on the
## grid, 3-2-1)  ->  RACE (first to finish the laps wins; the rest get 30 s to
## finish)  ->  RESULTS  ->  back to LOBBY.
##
## Players come from controllers (phones via net_host.gd, or the keyboard):
## add_player / set_player_input / remove_player.
##
## Modes (picked on the start menu, start_menu.gd):
##   ""        the start menu is showing
##   "single"  one car on this screen, keyboard or gamepad, against the clock
##   "multi"   phones join with the QR code (net_host.gd only runs here)

signal track_changed
signal race_state_changed

enum State { LOBBY, COUNTDOWN, RACE, RESULTS }

const PALETTE := [
	Color(1.0, 0.75, 0.1), Color(0.9, 0.12, 0.15), Color(0.12, 0.45, 0.95), Color(0.15, 0.8, 0.3),
	Color(0.65, 0.25, 0.9), Color(1.0, 0.45, 0.05), Color(0.1, 0.8, 0.85), Color(0.95, 0.4, 0.7),
	Color(0.95, 0.95, 0.95), Color(0.2, 0.2, 0.22),
]
const COUNTDOWN_SECS := 3.0
const END_SECS := 30.0              # the last ones get this long once only they're left (or stuck)
const FINISH_DRIVE := 8.0           # after the line, drive on this long, then the car brakes to a stop
const RESULTS_SECS := 25.0

@onready var cars_root: Node2D = $Cars
@onready var ground: Node2D = $Ground
@onready var skid_layer: Node2D = $SkidLayer
@onready var scores: Label = $HUD/Scores

var players := {}   # id -> {car, name, idx, cp, laps, lap_start, best, finish_time, finish_pos, lap_times}
                    # (in the order they joined: the first is the race host, with the Start button)
var track: Track
var track_files: Array[String] = []
var track_index := 0
var laps := 3
var walls_on := true                # TV toggle; only matters on tracks that have walls
var state := State.LOBBY
var state_time := 0.0               # seconds in the current state
var race_time := 0.0
var finishers: Array[String] = []
var end_left := -1.0                # race-end countdown, seconds (-1: not started)
var _stuck_time := 0.0              # how long every car still racing has been (nearly) standing
var director := Director.new(self)  # the TV's spectator camera during a race
var chrome_visible := true          # the join panel and the TV's buttons (hidden while racing; Tab)
var _callout: Label                 # "Alice  1st!!"
var _callout_t := 0.0
var _shot_label: Label              # what the camera is showing
var _end_label: Label               # "Race ends in 23"
var _table: PanelContainer          # results
var _table_box: CenterContainer     # keeps it in the middle of the screen
var _options_btn: Button            # brings the buttons back mid-race (no Tab on a tablet)
var _view_bar: HBoxContainer        # < View: Leader · behind > (while racing)
var _angle_bar: HBoxContainer       # Behind | Side | Front | Mixed (3D, while racing)
var _angle_btns := {}
var _view_label: Label
var mode := ""                      # "", "single" or "multi"
var view3d: View3D
var editing_now := false
var solo_id := ""                   # single player: the one car ("solo" = keyboard/gamepad, else a phone's id)
var solo_phone := false             # single player driven by a phone
var solo_ctl := ""                  # "wheel" / "tilt": the phone opens straight into this
var _last_records := {}             # single player: which records the last race beat

# keyboard test players: id -> key map
const KEYBOARD := {
	"kb1": {"left": KEY_A, "right": KEY_D, "gas": KEY_W, "brake": KEY_S, "hand": KEY_SPACE, "name": "Keys WASD"},
	"kb2": {"left": KEY_LEFT, "right": KEY_RIGHT, "gas": KEY_UP, "brake": KEY_DOWN, "hand": KEY_ENTER, "name": "Keys Arrows"},
}
var _kb_state := {}
# Multiplayer: whoever runs the TV/PC can race too ("Drive here"): one car on this PC's keys and
# gamepad, and this screen rides with it in 3D (the others drive on their phones or PCs)
const HOST_ID := "host"
var _drive_button: Button


## The car this PC drives: yours in single player, the host's in multiplayer (or none).
func local_car() -> DriftCar:
	if mode == "single":
		return players[solo_id].car if players.has(solo_id) else null
	return players[HOST_ID].car if players.has(HOST_ID) else null


func toggle_host_drive() -> void:
	if players.has(HOST_ID):
		remove_player(HOST_ID)
	else:
		# the car, handling and colour last picked on the single-player setup screen
		var col: Variant = $StartMenu.solo_color
		for id in players:
			if (players[id].car as DriftCar).paint_color.is_equal_approx(col):
				col = null                 # someone already has it: the next free colour
		var car: DriftCar = add_player(HOST_ID, "Host", col)
		car.apply_tune($StartMenu.solo_type, {"body": $StartMenu.solo_body})
	_update_controls()

var _center: Label
var _controls: HBoxContainer
var _track_label: Label
var _laps_label: Label
var _laps_buttons: Array[Button] = []
var _start_button: Button
var _walls_button: Button
var _multi_only: Array[Control] = []    # bottom-bar buttons only shown in multiplayer
var _results: HBoxContainer             # single player: buttons after a race


func _ready() -> void:
	add_child(Fullscreen.new())        # full-screen button and F key
	view3d = View3D.new()             # 3d branch: draw the race in 3D
	add_child(view3d)
	view3d.setup(self, $Camera)
	if OS.has_environment("DM_CAM"):        # testing: start in this camera view
		view3d.cam_mode = int(OS.get_environment("DM_CAM"))
	if OS.has_environment("DM_SHOT_TRACK"):   # testing: show this track (file name) and maybe zoom out
		get_tree().create_timer(0.3).timeout.connect(func():
			load_track("res://tracks/" + OS.get_environment("DM_SHOT_TRACK"))
			if OS.has_environment("DM_SHOT_ZOOM"):
				var cam := $Camera as Camera2D
				cam.set("manual", true)
				cam.zoom = Vector2.ONE * float(OS.get_environment("DM_SHOT_ZOOM"))
				cam.position = track.bounds.get_center() * DriftCar.METRE)
	if OS.has_environment("DM_SHOT_DRIVE"):   # testing: every car floors it and slides
		get_tree().process_frame.connect(func():
			if state == State.RACE:
				for id in players:
					players[id].car.set_inputs(0.8, true, 1.0, 0.0, race_time > 2.5))
	for a in OS.get_cmdline_user_args():     # --shot=file.png: save a screenshot after a few seconds (testing)
		if a.begins_with("--shot="):
			var file := a.substr(7)
			get_tree().create_timer(float(OS.get_environment("DM_SHOT_AFTER")) if OS.has_environment("DM_SHOT_AFTER") else 4.0).timeout.connect(func():
				if not OS.has_environment("DM_SHOT_MENU"):
					$StartMenu.visible = false
				if OS.has_environment("DM_SHOT_SIDE") and not players.is_empty():   # testing: car this far off the centreline
					var car: DriftCar = players[players.keys()[0]].car
					var pose := track.pose_at(track.start_dist() + 40.0)
					car.position = (pose.origin + Vector2(pose.x.y, -pose.x.x) * float(OS.get_environment("DM_SHOT_SIDE"))) * DriftCar.METRE
					car.rotation = pose.x.angle()
					car.velocity = Vector2.ZERO
					for k in 40:
						await get_tree().process_frame
				await get_tree().process_frame
				await get_tree().process_frame
				get_viewport().get_texture().get_image().save_png(file); get_tree().quit())
	_build_controls()
	reload_track_list()
	if not track_files.is_empty():
		load_track(track_files[0])   # shown behind the menu
	var menu = $StartMenu
	menu.start_single.connect(_start_single)
	menu.start_multi.connect(_start_multi)
	menu.join_pc.connect(func(): get_tree().change_scene_to_file.call_deferred("res://scenes/pc_client.tscn"))
	if OS.has_feature("web") and preload("res://scripts/pc_client.gd").code_from_url() != "":
		get_tree().change_scene_to_file.call_deferred("res://scenes/pc_client.tscn")   # ?join=CODE: straight to driving
	menu.open_editor.connect(func():
		menu.visible = false
		$Editor.open(track))
	_show_menu()
	# for the automatic build test: jump straight into a mode
	for arg in OS.get_cmdline_user_args():
		match arg:
			"--autostart=single":
				_start_single(track_files[0], 2, true)
			"--autostart=single-phone":
				_start_single(track_files[0], 2, true, "tilt")
			"--autostart=multi":
				_start_multi(track_files[0], 2, true)
				add_player("kb1", "Test car")
				start_race()
			"--autostart=lobby":      # multiplayer, free driving, waiting for someone to start
				_start_multi(track_files[0], 2, true)
				if OS.has_environment("DM_TEST_STOP_AFTER"):   # testing: end the race after a while
					race_state_changed.connect(func():
						if state == State.COUNTDOWN:
							get_tree().create_timer(float(OS.get_environment("DM_TEST_STOP_AFTER"))).timeout.connect(to_lobby))
			"--autostart=bodies":     # every car body on the grid at once
				_start_multi(track_files[0], 2, true)
				var bodies: Array = DriftCar.cars_data().get("bodies", [])
				for i in bodies.size():
					var b: Dictionary = bodies[i]
					add_player("b%d" % i, String(b.name)).apply_tune("street", {"body": String(b.id)})
				start_race()
			"--autostart=editor":
				menu.open_editor.emit()
			"--autostart=setup":      # the track carousel on the setup page
				$StartMenu.show_setup("single")
				$StartMenu._step(1)
				$StartMenu._step(-2)
			"--autostart=mountain":   # a point-to-point road with hills and terrain
				for f: String in track_files:
					if f.contains("akina_downhill"):
						_start_single(f, 1, true)


# ---------------------------------------------------------------- modes
func _start_single(file: String, p_laps: int, walls: bool, phone_mode: String = "") -> void:
	var use_phone := phone_mode != ""
	$NetHost.stop()
	_clear_players()
	mode = "single"
	laps = p_laps
	walls_on = walls
	solo_phone = use_phone
	solo_ctl = phone_mode
	reload_track_list()
	load_track(file)
	if use_phone:
		solo_id = ""            # waiting for the phone: net_host.gd calls solo_phone_joined
		$NetHost.start()
	else:
		solo_id = "solo"
		var car: DriftCar = add_player("solo", "You", $StartMenu.solo_color)
		car.apply_tune($StartMenu.solo_type, {"body": $StartMenu.solo_body})   # the car picked on the setup screen
		start_race()
	_apply_mode_ui()


## Single player with a phone: the phone has joined, off we go.
func solo_phone_joined(id: String) -> void:
	solo_id = id
	# the car picked on the TV's setup screen; the phone's tuning sliders still apply
	if players.has(id):
		var car: DriftCar = players[id].car
		var t: Dictionary = car.tune.duplicate()
		t.erase("drive")                 # the picked car's own drivetrain
		t["body"] = $StartMenu.solo_body
		car.apply_tune($StartMenu.solo_type, t)
		car.paint_color = $StartMenu.solo_color
	start_race()
	_apply_mode_ui()


## Single player with a phone: the phone left; wait for it (or another) to come back.
func solo_phone_left() -> void:
	solo_id = ""
	to_lobby()
	_apply_mode_ui()


func _start_multi(file: String, p_laps: int, walls: bool) -> void:
	_clear_players()
	mode = "multi"
	laps = p_laps
	walls_on = walls
	reload_track_list()
	load_track(file)
	$NetHost.start()
	_apply_mode_ui()


func back_to_menu() -> void:
	$NetHost.stop()       # phones wait ("TV disconnected") and come back with the lobby
	_clear_players()
	mode = ""
	to_lobby()
	_show_menu()


func _show_menu() -> void:
	$StartMenu.show_main()
	_apply_mode_ui()


func _clear_players() -> void:
	for id in players.keys():
		remove_player(id)


## Called by the editor when it closes.
func on_editor_closed(applied: bool) -> void:
	if mode == "":
		if applied and track and track.path != "":
			_start_single(track.path, laps, true)   # "Drive it!" from the menu: try it alone
		else:
			_show_menu()


func _apply_mode_ui() -> void:
	var in_game := mode != ""
	scores.visible = in_game
	_controls.visible = in_game and (mode != "multi" or chrome_visible)
	_center.visible = in_game
	$HUD/Hint.visible = mode == "multi" and chrome_visible
	for c in _multi_only:
		c.visible = mode == "multi"
	_results.visible = mode == "single" and state == State.RESULTS
	_update_controls()


# ---------------------------------------------------------------- tracks
func reload_track_list() -> void:
	track_files = Track.list_files()


func load_track(file: String) -> void:
	var t := Track.load_file(file)
	if t:
		set_track(t)
		track_index = maxi(0, track_files.find(file))


func set_track(t: Track) -> void:
	track = t
	if t.open:
		laps = 1          # point to point: one run
	elif t.fixed_laps > 0:
		laps = t.fixed_laps
	ground.walls = active_walls()
	ground.set_track(t)
	for c in skid_layer.get_children():
		c.queue_free()
	to_lobby()
	_place_all_on_grid()
	_update_controls()
	track_changed.emit()


func next_track(step: int) -> void:
	if state == State.COUNTDOWN or state == State.RACE:
		return
	reload_track_list()
	if track_files.is_empty():
		return
	track_index = posmod(track_index + step, track_files.size())
	load_track(track_files[track_index])


# ---------------------------------------------------------------- players
func add_player(id: String, player_name: String, color: Variant = null) -> DriftCar:
	if players.has(id):
		return players[id].car
	var car := DriftCar.new()
	car.player_name = player_name
	car.paint_color = color if color != null else _free_colour()
	cars_root.add_child(car)
	players[id] = {"car": car, "name": player_name, "idx": 0, "cp": 3, "laps": -1,
			"lap_start": 0.0, "best": 0.0, "finish_time": 0.0, "finish_pos": 0}
	players[id].lap_times = []
	_place_on_grid(id, _free_slot())
	# multiplayer: everyone waits on the grid for the start (revving allowed, no driving off)
	if state == State.COUNTDOWN or mode == "multi":
		car.frozen = true
	return car


## A driver's chosen colour, unless another car already wears it (then the closest free one).
func set_chosen_colour(id: String, c: Color) -> void:
	if not players.has(id):
		return
	var taken := func(col: Color) -> bool:
		for pid in players:
			var pc: Color = players[pid].car.paint_color
			if pid != id and Vector3(pc.r - col.r, pc.g - col.g, pc.b - col.b).length() < 0.02:
				return true
		return false
	if taken.call(c):
		var best := Color.WHITE
		var best_d := INF
		for p in PALETTE:
			var d := Vector3(p.r - c.r, p.g - c.g, p.b - c.b).length()
			if not taken.call(p) and d < best_d:
				best_d = d
				best = p
		c = best if best_d < INF else c
	players[id].car.paint_color = c


func _free_colour() -> Color:
	for c in PALETTE:
		var used := false
		for p in players.values():
			if p.car.paint_color.is_equal_approx(c):
				used = true
				break
		if not used:
			return c
	return Color.from_hsv(randf(), 0.75, 0.95)


func remove_player(id: String) -> void:
	if not players.has(id):
		return
	players[id].car.queue_free()
	players.erase(id)
	_kb_state.erase(id)
	finishers.erase(id)


func set_player_input(id: String, steer: float, touching: bool, throttle: float, brake: float, handbrake: bool) -> void:
	if players.has(id) and not parked(id):
		players[id].car.set_inputs(steer, touching, throttle, brake, handbrake)


func _free_slot() -> int:
	if track == null:
		return 0
	for k in 16:
		var spot := track.grid_slot(k).origin * DriftCar.METRE
		var clear := true
		for p in players.values():
			if p.car.position.distance_to(spot) < 4.0 * DriftCar.METRE:
				clear = false
				break
		if clear:
			return k
	return randi() % 16


func _place_on_grid(id: String, slot: int) -> void:
	if track == null:
		return
	var p: Dictionary = players[id]
	var car: DriftCar = p.car
	var pose := track.grid_slot(slot)
	car.position = pose.origin * DriftCar.METRE
	car.rotation = pose.get_rotation()
	car.velocity = Vector2.ZERO
	car.yaw_rate = 0.0
	car.steer_angle = 0.0
	car.drift_score = 0.0
	p.idx = track.nearest(pose.origin)
	p.cp = 3            # next thing to cross is the start line
	p.laps = -1         # crossing it starts lap 1
	p.lap_start = race_time
	p.finish_time = 0.0
	p.finish_pos = 0
	p.lap_times = []


## Back on the grid: the last race's finishing order first (the winner on pole), then the rest in
## the order they joined.
func _place_all_on_grid() -> void:
	var ids := players.keys()
	var order := {}
	for k in ids.size():
		var fp: int = players[ids[k]].finish_pos
		order[ids[k]] = (fp if fp > 0 else 1000) * 1000 + k
	ids.sort_custom(func(a, b): return order[a] < order[b])
	for k in ids.size():
		_place_on_grid(ids[k], k)


## The player who can start the race: the first to join who is still here (phones and PC drivers).
func race_host(net_ids: Array) -> String:
	for id in players:
		if net_ids.has(id):
			return id
	return ""


# ---------------------------------------------------------------- race flow
func start_race() -> void:
	if track == null or players.is_empty():
		return
	for c in skid_layer.get_children():
		c.queue_free()
	var from_grid := mode == "multi" and state == State.LOBBY
	finishers.clear()
	race_time = 0.0
	end_left = -1.0
	_stuck_time = 0.0
	director.reset()
	if from_grid:
		# everyone is already waiting on the grid: start from where they are
		for id in players:
			var car: DriftCar = players[id].car
			_place_on_grid(id, _slot_of(car))
			car.frozen = true
	else:
		_place_all_on_grid()
		for p in players.values():
			p.car.frozen = true
	_set_state(State.COUNTDOWN)


## Which grid box a car is sitting in (the nearest).
func _slot_of(car: DriftCar) -> int:
	var best := 0
	var bd := INF
	for k in 16:
		var d := (track.grid_slot(k).origin * DriftCar.METRE).distance_to(car.position)
		if d < bd:
			bd = d
			best = k
	return best


func to_lobby() -> void:
	if mode == "multi":
		if state != State.LOBBY:
			_place_all_on_grid()
		for p in players.values():
			p.car.frozen = true          # wait on the grid for the next start
	else:
		for p in players.values():
			p.car.frozen = false
	_set_state(State.LOBBY)


func _set_state(s: State) -> void:
	state = s
	if s == State.COUNTDOWN:
		$Camera.manual = false        # a race starting: back to following the cars
	if mode == "multi":
		# racing: just the race on the TV (Tab or the corner button brings the buttons back)
		set_chrome(s == State.LOBBY)
	if _table_box:
		_table_box.visible = false
	if s == State.RESULTS and mode == "multi":
		_show_results()
	state_time = 0.0
	_update_controls()
	race_state_changed.emit()


## Past the line: drive on for a bit, then the car brakes itself to a stop and waits.
func _park_finished() -> void:
	if mode != "multi":
		return
	for id in players:
		var p: Dictionary = players[id]
		if p.finish_pos != 0 and race_time - p.finish_time > FINISH_DRIVE and not p.car.frozen:
			p.car.set_inputs(0.0, false, 0.0, 1.0, false)
			if p.car.speed < 0.4:
				p.car.frozen = true


## Done driving (parked after the finish): phone inputs are ignored.
func parked(id: String) -> bool:
	if not players.has(id):
		return false
	var p: Dictionary = players[id]
	return mode == "multi" and p.finish_pos != 0 and race_time - p.finish_time > FINISH_DRIVE


func _update_race(dt: float) -> void:
	state_time += dt
	if mode == "multi":
		director.update(dt)
	match state:
		State.COUNTDOWN:
			if state_time >= COUNTDOWN_SECS:
				race_time = 0.0
				for p in players.values():
					p.car.frozen = false
					p.lap_start = 0.0
				_set_state(State.RACE)
		State.RACE:
			race_time += dt
			var running := 0
			var moving := false
			for id in players:
				if players[id].finish_pos == 0:
					running += 1
					if players[id].car.speed > 2.0:
						moving = true
			_stuck_time = 0.0 if moving else _stuck_time + dt
			# everyone else is home and the last car(s) stopped moving: 30 s, then the race ends
			# (also if the last one is still out two minutes after the one before it finished)
			var last_in: float = players[finishers[-1]].finish_time if not finishers.is_empty() and players.has(finishers[-1]) else race_time
			if end_left < 0.0 and not finishers.is_empty() and running > 0 \
					and (_stuck_time > 3.0 or (running == 1 and race_time - last_in > 120.0)):
				end_left = END_SECS
			if end_left >= 0.0:
				end_left = maxf(0.0, end_left - dt)
			if running == 0 or end_left == 0.0:
				if mode == "single" and players.has(solo_id):
					var me: Dictionary = players[solo_id]
					_last_records = Records.submit(track.name, me.best, me.finish_time, laps)
				_set_state(State.RESULTS)
				_apply_mode_ui()
		State.RESULTS:
			if mode != "single" and state_time >= RESULTS_SECS:
				to_lobby()


## Follow each car along the track: which bit of track it's on, grass or not,
## checkpoints and laps.
func _track_cars() -> void:
	if track == null:
		return
	var n := track.sample_count()
	var hw := track.width * 0.5
	for id in players:
		var p: Dictionary = players[id]
		var car: DriftCar = p.car
		var pos := car.position / DriftCar.METRE
		var idx := track.nearest(pos, p.idx, 30)
		var dist := track.distance_from_centre(pos, idx)
		if dist > track.width * 2.5:
			idx = track.nearest(pos)       # lost (far off on the grass): search everywhere
			dist = track.distance_from_centre(pos, idx)
		car.on_grass = dist > hw + 0.4
		# hills: gravity along the road, projected onto the way the car points
		if track.grade.size() == n and track.grade[idx] != 0.0:
			var nrm := track.normals[idx]
			car.slope_accel = -9.81 * track.grade[idx] * car.forward().dot(Vector2(-nrm.y, nrm.x))
		else:
			car.slope_accel = 0.0
		if active_walls() > 0.0:
			var on_left := (pos - track.closest_on_centre(pos, idx)).dot(track.normals[idx]) >= 0.0
			var lim := track.wall_limit(idx, 1 if on_left else -1)
			if lim > 0.0 and dist > lim - 1.0:
				_hit_wall(car, pos, idx, lim - 1.0)
		var prev: int = p.idx
		p.idx = idx
		if state != State.RACE or p.finish_pos != 0:
			continue
		if track.open:
			_open_road_progress(id, p, idx)
			continue
		# checkpoints a third and two thirds round, then the line
		var f := float(idx) / n
		if p.cp == 1 and f > 0.30 and f < 0.50:
			p.cp = 2
		elif p.cp == 2 and f > 0.63 and f < 0.85:
			p.cp = 3
		elif p.cp == 3 and float(prev) / n > 0.8 and f < 0.2:
			p.laps += 1
			p.cp = 1
			if p.laps >= 1:
				var lap_time: float = race_time - p.lap_start
				p.lap_times.append(lap_time)
				if p.best == 0.0 or lap_time < p.best:
					p.best = lap_time
			p.lap_start = race_time
			if p.laps >= laps:
				_finished(id, p)


## Point-to-point road: cross the start line, pass both checkpoints, reach the finish.
func _open_road_progress(id: String, p: Dictionary, idx: int) -> void:
	var f := track.progress(idx)
	if p.laps < 0:
		if f >= 0.0:
			p.laps = 0
			p.cp = 1
			p.lap_start = race_time
	elif p.cp == 1 and f > 0.33 and f < 0.6:
		p.cp = 2
	elif p.cp == 2 and f > 0.66:
		p.cp = 3
	elif p.cp == 3 and f >= 1.0:
		p.laps = 1
		p.best = race_time - p.lap_start
		p.lap_times = [p.best]
		_finished(id, p)


func _finished(id: String, p: Dictionary) -> void:
	finishers.append(id)
	p.finish_pos = finishers.size()
	p.finish_time = race_time
	if mode == "multi":
		_callout.text = "%s  %s" % [p.name, Director.place(p.finish_pos)]
		_callout_t = 4.0


## Distance from the centreline to the walls in use (0 = no walls).
func active_walls() -> float:
	return track.wall_distance() if track and walls_on else 0.0


func toggle_walls() -> void:
	walls_on = not walls_on
	ground.walls = active_walls()      # (redraws the road)
	_update_controls()
	track_changed.emit()      # phones redraw the track with/without walls


## Keep a car inside the walls: push it back, bounce off a little, scrub speed.
func _hit_wall(car: DriftCar, pos: Vector2, idx: int, limit: float) -> void:
	var c := track.closest_on_centre(pos, idx)
	var out := (pos - c).normalized()
	car.position = (c + out * limit) * DriftCar.METRE
	_glance(car, out)


## A car meeting a wall (out = unit vector pointing out through the wall): it glances off and
## slides along it. Speed is lost in proportion to how hard it hit, never just for touching,
## and a car pointing into the wall is turned towards the wall's line so it doesn't jam.
func _glance(car: DriftCar, out: Vector2) -> void:
	var v_out := car.velocity.dot(out)
	if v_out <= 0.0:
		return
	car.add_impact(v_out)
	var along := Vector2(-out.y, out.x)
	var v_along := car.velocity.dot(along)
	v_along = signf(v_along) * maxf(0.0, absf(v_along) - 0.35 * v_out)   # scrape: harder hit, more lost
	car.velocity = along * v_along - out * v_out * 0.2                    # small bounce
	var fwd := car.forward()
	if fwd.dot(out) > 0.0:                         # nose into the wall: turn it to run along it
		var line := along if fwd.dot(along) >= 0.0 else -along
		car.rotation += fwd.angle_to(line) * clampf(0.25 + v_out * 0.04, 0.0, 0.6)
	car.yaw_rate *= 0.8


## Race order: finishers first, then by laps done and distance round the lap.
func standings() -> Array:
	var ids := players.keys()
	var n := float(track.sample_count()) if track else 1.0
	ids.sort_custom(func(a, b):
		var pa: Dictionary = players[a]
		var pb: Dictionary = players[b]
		if pa.finish_pos != 0 or pb.finish_pos != 0:
			if pa.finish_pos == 0:
				return false
			if pb.finish_pos == 0:
				return true
			return pa.finish_pos < pb.finish_pos
		return _progress(pa, n) > _progress(pb, n))
	return ids


func _progress(p: Dictionary, n: float) -> float:
	if track.open:
		return track.progress(p.idx) + (1.0 if p.finish_pos != 0 else 0.0)
	var frac := float(p.idx) / n
	if p.cp == 3 and frac < 0.5:
		frac = 0.0                     # crossed the line backwards: doesn't count
	if p.cp == 3 and p.laps < 0 and frac > 0.5:
		frac -= 1.0                    # still behind the start line on the grid
	return p.laps + frac


func countdown_left() -> int:
	return ceili(COUNTDOWN_SECS - state_time) if state == State.COUNTDOWN else 0


## Lap shown to players: 1..laps while racing.
func lap_display(id: String) -> int:
	var p: Dictionary = players[id]
	return clampi(p.laps + 1, 1, laps)


func race_position(id: String) -> int:
	return standings().find(id) + 1


## Metres to the finish line for a car on its way there (INF when not racing).
func metres_to_finish(id: String) -> float:
	var p: Dictionary = players[id]
	if state != State.RACE or p.finish_pos != 0 or track == null or p.laps < 0:
		return INF
	if track.open:
		return (1.0 - track.progress(p.idx)) * (track.finish_dist() - track.start_dist())
	return (laps - _progress(p, float(track.sample_count()))) * track.length


## Metres along the road between two cars.
func gap_metres(a: String, b: String) -> float:
	var n := float(track.sample_count())
	var span := (track.finish_dist() - track.start_dist()) if track.open else track.length
	return absf(_progress(players[a], n) - _progress(players[b], n)) * span


## Laps still to go for a driver ("final lap" = 1).
func laps_left(id: String) -> int:
	var p: Dictionary = players[id]
	return laps - lap_display(id) + 1


# ---------------------------------------------------------------- frame
const MAX_STEP := 1.0 / 120.0

func _process(dt: float) -> void:
	# single player in 3D drives from behind the car (multiplayer keeps the TV's overhead view)
	editing_now = $Editor.editing
	view3d.chase = local_car()
	if OS.has_environment("DM_CHASE") and not players.is_empty():   # testing: ride in the first car
		view3d.chase = players[players.keys()[int(OS.get_environment("DM_CHASE"))]].car
	# Simulate every rendered frame (split into small steps) rather than at a
	# fixed physics rate: no stepping/judder on 120-144 Hz screens.
	dt = minf(dt, 0.1)
	_read_keyboards(dt)
	_park_finished()
	var n := maxi(1, ceili(dt / MAX_STEP))
	var h := dt / n
	for i in n:
		_track_cars()
		for car: DriftCar in cars_root.get_children():
			car.step(h)
		_collide_cars()
		_walls()
	_update_race(dt)
	_update_hud()
	_update_tach_and_sound(dt)


## Single player in 3D: driving views behind your car (C / gamepad Y), then the TV's overhead view.
func _cycle_camera() -> void:
	view3d.cam_mode = (view3d.cam_mode + 1) % (View3D.CHASE_VIEWS.size() + 1)


func _unhandled_input(event: InputEvent) -> void:
	if $Editor.editing or mode == "":
		return
	if local_car() != null and event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_Y:
		_cycle_camera()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			back_to_menu()
			return
		if mode == "single":
			if event.physical_keycode == KEY_R or event.physical_keycode == KEY_F5:
				_race_again()
			elif event.physical_keycode == KEY_C:
				_cycle_camera()
			return
		match event.physical_keycode:
			KEY_F1:
				if players.has("kb1"):
					remove_player("kb1")
				else:
					add_player("kb1", KEYBOARD.kb1.name)
			KEY_F2:
				if players.has("kb2"):
					remove_player("kb2")
				else:
					add_player("kb2", KEYBOARD.kb2.name)
			KEY_F5:
				_on_start_pressed()
			KEY_C:
				if players.has(HOST_ID):
					_cycle_camera()
			KEY_TAB:
				set_chrome(not chrome_visible)
			# TV views: PageUp / PageDown always, the arrows too unless a keyboard driver uses them
			KEY_PAGEUP:
				_step_view(-1)
			KEY_PAGEDOWN:
				_step_view(1)
			KEY_LEFT:
				if not players.has("kb2") and not players.has(HOST_ID):
					_step_view(-1)
			KEY_RIGHT:
				if not players.has("kb2") and not players.has(HOST_ID):
					_step_view(1)
			KEY_UP:
				if not players.has("kb2") and not players.has(HOST_ID):
					_step_angle(-1)
			KEY_DOWN:
				if not players.has("kb2") and not players.has(HOST_ID):
					_step_angle(1)
			KEY_BRACKETLEFT:
				next_track(-1)
			KEY_BRACKETRIGHT:
				next_track(1)
			KEY_R:
				if state == State.LOBBY:
					_place_all_on_grid()


func _read_keyboards(dt: float) -> void:
	if mode == "single":
		if solo_id == "solo":
			_read_solo(dt)
		return
	if players.has(HOST_ID):
		_read_solo(dt, HOST_ID)          # the host driving on this PC: keys or a gamepad, like single player
	for id in KEYBOARD:
		if not players.has(id):
			continue
		var k: Dictionary = KEYBOARD[id]
		var st: Dictionary = _kb_state.get(id, {"steer": 0.0, "throttle": 0.0, "brake": 0.0})
		var dir := (1.0 if Input.is_physical_key_pressed(k.left) else 0.0) \
				- (1.0 if Input.is_physical_key_pressed(k.right) else 0.0)
		var touching := dir != 0.0
		var car: DriftCar = players[id].car
		if touching:
			if st.steer * dir < 0.0:
				st.steer = 0.0                  # the other way: straight from the middle
			st.steer = move_toward(st.steer, dir, 3.5 * dt)
		else:
			st.steer = rad_to_deg(car.steer_angle) / car.max_steer_deg   # follow the self-centring wheel
		st.throttle = move_toward(st.throttle, 1.0 if Input.is_physical_key_pressed(k.gas) else 0.0, 4.0 * dt)
		st.brake = move_toward(st.brake, 1.0 if Input.is_physical_key_pressed(k.brake) else 0.0, 6.0 * dt)
		_kb_state[id] = st
		car.set_inputs(st.steer, touching, st.throttle, st.brake, Input.is_physical_key_pressed(k.hand))


## Single player: WASD or arrow keys + Space, or a gamepad (left stick,
## right trigger = gas, left trigger = brake, A/B = handbrake).
func _read_solo(dt: float, id := "solo") -> void:
	if not players.has(id):
		return
	var car: DriftCar = players[id].car
	var st: Dictionary = _kb_state.get(id, {"steer": 0.0, "throttle": 0.0, "brake": 0.0})
	var key := func(a: Key, b: Key) -> bool: return Input.is_physical_key_pressed(a) or Input.is_physical_key_pressed(b)
	var dir := (1.0 if key.call(KEY_A, KEY_LEFT) else 0.0) - (1.0 if key.call(KEY_D, KEY_RIGHT) else 0.0)
	var pad_x := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var touching := dir != 0.0 or absf(pad_x) > 0.15
	if dir != 0.0:
		if st.steer * dir < 0.0:
			st.steer = 0.0                  # the other way: straight from the middle
		st.steer = move_toward(st.steer, dir, 3.5 * dt)
	elif absf(pad_x) > 0.15:
		st.steer = -signf(pad_x) * inverse_lerp(0.15, 1.0, absf(pad_x))   # stick left = steer left
	else:
		st.steer = rad_to_deg(car.steer_angle) / car.max_steer_deg
	st.throttle = move_toward(st.throttle, 1.0 if key.call(KEY_W, KEY_UP) else 0.0, 4.0 * dt)
	st.brake = move_toward(st.brake, 1.0 if key.call(KEY_S, KEY_DOWN) else 0.0, 6.0 * dt)
	_kb_state[id] = st
	var gas := maxf(st.throttle, Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT))
	var brake := maxf(st.brake, Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT))
	var hand := Input.is_physical_key_pressed(KEY_SPACE) or Input.is_joy_button_pressed(0, JOY_BUTTON_A) \
			or Input.is_joy_button_pressed(0, JOY_BUTTON_B)
	car.set_inputs(st.steer, touching, gas, brake, hand)


# ---------------------------------------------------------------- bumping
const CAR_CIRCLES: Array[Vector2] = [Vector2(1.25, 0.0), Vector2(-1.25, 0.0)]   # metres, along the car
const CAR_RADIUS := 0.95
const BOUNCE := 0.35

func _collide_cars() -> void:
	var cars: Array = cars_root.get_children()
	for i in cars.size():
		for j in range(i + 1, cars.size()):
			var a: DriftCar = cars[i]
			var b: DriftCar = cars[j]
			if a.position.distance_to(b.position) > 6.0 * DriftCar.METRE:
				continue
			for ca: Vector2 in CAR_CIRCLES:
				for cb: Vector2 in CAR_CIRCLES:
					var pa := a.position / DriftCar.METRE + ca.rotated(a.rotation)
					var pb := b.position / DriftCar.METRE + cb.rotated(b.rotation)
					var d := pb - pa
					var dist := d.length()
					if dist >= CAR_RADIUS * 2.0 or dist < 0.0001:
						continue
					var n := d / dist
					var push := (CAR_RADIUS * 2.0 - dist) * 0.5
					a.position -= n * push * DriftCar.METRE
					b.position += n * push * DriftCar.METRE
					var rel := (b.velocity - a.velocity).dot(n)
					if rel < 0.0:
						a.add_impact(-rel)
						b.add_impact(-rel)
						var impulse := -(1.0 + BOUNCE) * rel * 0.5
						a.velocity -= n * impulse
						b.velocity += n * impulse
						# a knock unsettles both cars a little
						a.yaw_rate += randf_range(-0.6, 0.6)
						b.yaw_rate += randf_range(-0.6, 0.6)


func _walls() -> void:
	if track == null:
		return
	var arena := track.bounds
	for car: DriftCar in cars_root.get_children():
		var p := car.position / DriftCar.METRE
		if p.x < arena.position.x + 1.5 or p.x > arena.end.x - 1.5:
			_glance(car, Vector2(-1.0 if p.x < arena.position.x + 1.5 else 1.0, 0.0))
			p.x = clampf(p.x, arena.position.x + 1.5, arena.end.x - 1.5)
		if p.y < arena.position.y + 1.5 or p.y > arena.end.y - 1.5:
			_glance(car, Vector2(0.0, -1.0 if p.y < arena.position.y + 1.5 else 1.0))
			p.y = clampf(p.y, arena.position.y + 1.5, arena.end.y - 1.5)
		car.position = p * DriftCar.METRE


# ---------------------------------------------------------------- TV screen
func _update_hud() -> void:
	if mode == "single":
		_update_single_hud()
		return
	var lines: PackedStringArray = []
	var title := track.name if track else "No track"
	match state:
		State.LOBBY:
			lines.append("%s  ·  free driving" % title)
		State.COUNTDOWN, State.RACE:
			lines.append("%s  ·  %s  ·  %s" % [title, _laps_text(), _fmt_time(race_time)])
		State.RESULTS:
			lines.append("%s  ·  results" % title)
	var pos := 1
	for id in standings():
		var p: Dictionary = players[id]
		var status := ""
		if state == State.RACE or state == State.COUNTDOWN:
			status = "finished" if p.finish_pos != 0 else "lap %d/%d" % [lap_display(id), laps]
		elif state == State.RESULTS:
			status = _fmt_time(p.finish_time) if p.finish_pos != 0 else "DNF"
		var best := "   best %s" % _fmt_time(p.best) if p.best > 0.0 else ""
		lines.append("%d. %s   %s%s" % [pos, p.name, status, best])
		pos += 1
	scores.text = "\n".join(lines)

	match state:
		State.COUNTDOWN:
			_center.text = str(ceili(COUNTDOWN_SECS - state_time))
		State.RACE:
			_center.text = "GO!" if race_time < 1.0 else ""
		State.RESULTS:
			_center.text = ""            # the results table says it all
		_:
			_center.text = ""
	# a driver over the line: "Alice  1st!!"
	_callout_t = maxf(0.0, _callout_t - get_process_delta_time())
	_callout.visible = _callout_t > 0.0 and state == State.RACE
	_callout.modulate.a = clampf(_callout_t / 0.5, 0.0, 1.0)
	_shot_label.text = director.caption() if state == State.RACE and not $Camera.manual and local_car() == null else ""
	_shot_label.visible = _shot_label.text != ""
	_end_label.visible = state == State.RACE and end_left >= 0.0
	if _end_label.visible:
		_end_label.text = "Race ends in %d" % ceili(end_left)
	_options_btn.visible = mode == "multi" and not chrome_visible and state != State.RESULTS
	_view_bar.visible = mode == "multi" and state == State.RACE and local_car() == null   # not while driving here
	_angle_bar.visible = _view_bar.visible and get("view3d") != null
	if _angle_bar.visible:
		var cur := director.angle_pick if director.angle_pick in _angle_btns else ""
		for k in _angle_btns:
			(_angle_btns[k] as Button).set_pressed_no_signal(k == cur)
	if _view_bar.visible:
		var txt := "View: " + director.mode_name()
		if $Camera.manual:
			txt = "View: yours (double-tap to give it back)"
		elif director.mode != "auto" and director.shot.kind != "all" and get("view3d") != null:
			txt += "  ·  " + director.angle_name()
		_view_label.text = txt


func _update_single_hud() -> void:
	if track == null:
		return
	if not players.has(solo_id):
		scores.text = "%s  ·  %s" % [track.name, _laps_text()]
		_center.text = "Scan the QR code\nwith your phone"
		_center.add_theme_font_size_override("font_size", 64)
		return
	_center.add_theme_font_size_override("font_size", 140)
	var me: Dictionary = players[solo_id]
	var rec := Records.get_for(track.name)
	var lines: PackedStringArray = []
	lines.append("%s  ·  %s" % [track.name, _laps_text()])
	match state:
		State.COUNTDOWN:
			lines.append("Get ready…")
		State.RACE:
			lines.append("Lap %d/%d     %s" % [lap_display(solo_id), laps, _fmt_time(race_time)])
			if me.laps >= 0:
				lines.append("This lap  %s" % _fmt_time(race_time - me.lap_start))
		State.RESULTS:
			lines.append("Finished in %s" % _fmt_time(me.finish_time))
	if me.best > 0.0:
		lines.append("Best lap  %s" % _fmt_time(me.best))
	if rec.has("lap"):
		lines.append("Record lap  %s" % Records.fmt(float(rec.lap)))
	scores.text = "\n".join(lines)
	match state:
		State.COUNTDOWN:
			_center.text = str(ceili(COUNTDOWN_SECS - state_time))
		State.RACE:
			_center.text = "GO!" if race_time < 1.0 else ""
		State.RESULTS:
			var msg := _fmt_time(me.finish_time)
			if _last_records.get("race", false):
				msg += "\nNEW RECORD!"
			elif _last_records.get("lap", false):
				msg += "\nNew lap record!"
			_center.text = msg
		_:
			_center.text = ""


var _tach: Tachometer
var _engine: EngineAudio

func _update_tach_and_sound(dt: float) -> void:
	var car: DriftCar = local_car()
	_tach.visible = car != null
	if car == null:
		_engine.stop()
		return
	_tach.show_car(car.rpm, car.redline, car.speed * 3.6, car.gear_label())
	if solo_phone:
		_engine.stop()   # the phone plays its own engine
		return
	_engine.setup()
	_engine.update(dt, car)
	_engine.crash(car.take_impact())


## "3 laps", or "Start to finish" on a point-to-point road.
func _laps_text() -> String:
	if track and track.open:
		return "Start to finish"
	return "1 lap" if laps == 1 else "%d laps" % laps


static func _fmt_time(t: float) -> String:
	return "%d:%05.2f" % [int(t) / 60, fmod(t, 60.0)]


func _build_controls() -> void:
	var hud: CanvasLayer = $HUD
	# single player on the TV: rev counter and engine sound (a phone driver gets them on the phone)
	_tach = Tachometer.new()
	_tach.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)   # tucked into the bottom-right corner
	_tach.offset_left = -440
	_tach.offset_right = -24
	_tach.offset_top = -234
	_tach.offset_bottom = -24
	_tach.visible = false
	hud.add_child(_tach)
	_engine = EngineAudio.new()
	add_child(_engine)
	var mm := MiniMap.new()
	mm.game = self
	hud.add_child(mm)
	_center = Label.new()
	_center.set_anchors_preset(Control.PRESET_CENTER)
	_center.offset_left = -500
	_center.offset_right = 500
	_center.offset_top = -120
	_center.offset_bottom = 120
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_center.add_theme_font_size_override("font_size", 140)
	_center.add_theme_constant_override("outline_size", 24)
	_center.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	hud.add_child(_center)
	_callout = _big_label(96, 0.27)
	hud.add_child(_callout)
	_shot_label = _big_label(30, 0.06)
	_shot_label.add_theme_constant_override("outline_size", 10)
	hud.add_child(_shot_label)
	_end_label = _big_label(44, 0.85)
	_end_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	hud.add_child(_end_label)
	_options_btn = Button.new()
	# icons drawn here: the web build has no font fallback for ☰ ◀ ▶ (they showed as boxes)
	_options_btn.text = "Menu"
	_options_btn.icon = _ui_icon("menu")
	_options_btn.focus_mode = Control.FOCUS_NONE
	_options_btn.add_theme_font_size_override("font_size", 20)
	_options_btn.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_options_btn.offset_left = 24
	_options_btn.offset_top = -76
	_options_btn.offset_bottom = -24
	_options_btn.offset_right = 190
	_options_btn.modulate.a = 0.75
	_options_btn.visible = false
	_options_btn.pressed.connect(func(): set_chrome(true))
	hud.add_child(_options_btn)
	# what the TV camera shows while racing: step through the views (the arrow keys do the same)
	_view_bar = HBoxContainer.new()
	_view_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_view_bar.offset_top = -76
	_view_bar.offset_bottom = -24
	_view_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_view_bar.add_theme_constant_override("separation", 10)
	_view_bar.modulate.a = 0.8
	_view_bar.visible = false
	for step in [-1, 1]:
		var b := Button.new()
		b.icon = _ui_icon("left" if step < 0 else "right")
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(56, 52)
		b.add_theme_font_size_override("font_size", 24)
		b.pressed.connect(_step_view.bind(step))
		if step > 0:
			_view_label = Label.new()
			_view_label.add_theme_font_size_override("font_size", 22)
			_view_label.add_theme_constant_override("outline_size", 8)
			_view_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
			_view_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			_view_bar.add_child(_view_label)
		_view_bar.add_child(b)
	hud.add_child(_view_bar)
	# the camera angle, one tap each (the Up / Down keys step through all of them)
	_angle_bar = HBoxContainer.new()
	_angle_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_angle_bar.offset_top = -136
	_angle_bar.offset_bottom = -88
	_angle_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_angle_bar.add_theme_constant_override("separation", 8)
	_angle_bar.modulate.a = 0.8
	_angle_bar.visible = false
	for a in [["chase", "Behind"], ["side", "Side"], ["front", "Front"], ["", "Mixed"]]:
		var ab := Button.new()
		ab.text = a[1]
		ab.toggle_mode = true
		ab.focus_mode = Control.FOCUS_NONE
		ab.custom_minimum_size = Vector2(96, 44)
		ab.add_theme_font_size_override("font_size", 20)
		ab.pressed.connect(func():
			$Camera.manual = false
			director.set_angle(a[0]))
		_angle_bar.add_child(ab)
		_angle_btns[a[0]] = ab
	hud.add_child(_angle_bar)
	_table_box = CenterContainer.new()
	_table_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_table_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_table_box.visible = false
	hud.add_child(_table_box)
	_table = PanelContainer.new()
	_table_box.add_child(_table)

	_controls = HBoxContainer.new()
	_controls.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_controls.offset_left = 24
	_controls.offset_top = -120
	_controls.offset_bottom = -64
	_controls.add_theme_constant_override("separation", 10)
	hud.add_child(_controls)

	_multi_only.append(_add_button("<", func(): next_track(-1)))
	_track_label = Label.new()
	_track_label.custom_minimum_size = Vector2(240, 0)
	_track_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_track_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_track_label.add_theme_font_size_override("font_size", 22)
	_controls.add_child(_track_label)
	_multi_only.append(_add_button(">", func(): next_track(1)))
	_laps_buttons.append(_add_button("-", func(): _change_laps(-1)))
	_multi_only.append(_laps_buttons[0])
	_laps_label = Label.new()
	_laps_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_laps_label.add_theme_font_size_override("font_size", 22)
	_controls.add_child(_laps_label)
	_multi_only.append(_laps_label)
	_laps_buttons.append(_add_button("+", func(): _change_laps(1)))
	_multi_only.append(_laps_buttons[1])
	_walls_button = _add_button("Walls: on", func(): toggle_walls())
	_multi_only.append(_walls_button)
	_start_button = _add_button("Start race", _on_start_pressed)
	_drive_button = _add_button("Drive here", toggle_host_drive)
	_multi_only.append(_drive_button)
	_multi_only.append(_add_button("Track editor", func(): $Editor.open(track)))
	_add_button("Menu", back_to_menu)

	# single player: what next after a race
	_results = HBoxContainer.new()
	_results.set_anchors_preset(Control.PRESET_CENTER)
	_results.offset_left = -330
	_results.offset_right = 330
	_results.offset_top = 150
	_results.offset_bottom = 220
	_results.alignment = BoxContainer.ALIGNMENT_CENTER
	_results.add_theme_constant_override("separation", 16)
	_results.visible = false
	hud.add_child(_results)
	for item in [["Race again", _race_again], ["Change track", _change_track], ["Menu", back_to_menu]]:
		var b := Button.new()
		b.text = item[0]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(200, 64)
		b.add_theme_font_size_override("font_size", 26)
		b.pressed.connect(item[1])
		_results.add_child(b)


## The TV camera's next / previous view (director.gd), and its angle (3D).
func _step_view(step: int) -> void:
	$Camera.manual = false
	director.step_mode(step)


func _step_angle(step: int) -> void:
	$Camera.manual = false
	director.step_angle(step)


## A small white icon for a HUD button: "left", "right" (triangles) or "menu" (three bars).
func _ui_icon(kind: String) -> ImageTexture:
	var n := 28
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in n:
		for x in n:
			var a := 0.0
			var fx := x + 0.5
			var fy := y + 0.5
			match kind:
				"left", "right":
					var u := fx if kind == "right" else n - fx      # tip at u = 22
					var half := (22.0 - u) * 0.62                     # height shrinks to the tip
					if u >= 7.0 and u <= 22.0:
						a = clampf(half - absf(fy - n / 2.0) + 0.5, 0.0, 1.0)
				"menu":
					if fx >= 4 and fx <= n - 4:
						for c in [8.0, 14.0, 20.0]:
							a = maxf(a, clampf(1.75 - absf(fy - c) + 0.5, 0.0, 1.0))
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


## A centred line of big outlined text, `at` of the way down the screen.
func _big_label(size: int, at: float) -> Label:
	var l := Label.new()
	l.anchor_left = 0.0
	l.anchor_right = 1.0
	l.anchor_top = at
	l.anchor_bottom = at
	l.offset_top = -size
	l.offset_bottom = size
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_constant_override("outline_size", maxi(8, size / 5))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.visible = false
	return l


## The join panel (QR code) and the TV's buttons: shown while waiting, hidden while racing.
func set_chrome(on: bool) -> void:
	chrome_visible = on
	_controls.visible = mode != "" and (mode != "multi" or on)
	$HUD/Hint.visible = mode == "multi" and on
	$NetHost.set_panel_shown(on)


# ---------------------------------------------------------------- results table
## Everyone's result: place, time, every lap, best lap (theirs in green, the fastest of all in purple).
func _show_results() -> void:
	for c in _table.get_children():
		c.queue_free()
	var nlaps := 1
	for id in players:
		nlaps = maxi(nlaps, players[id].lap_times.size())
	var fastest := INF
	for id in players:
		if players[id].best > 0.0:
			fastest = minf(fastest, players[id].best)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.09, 0.88)
	sb.set_corner_radius_all(16)
	sb.set_content_margin_all(28)
	_table.add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_table.add_child(box)
	var title := Label.new()
	title.text = "%s  ·  results" % (track.name if track else "")
	title.add_theme_font_size_override("font_size", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var open := track != null and track.open
	var grid := GridContainer.new()
	grid.columns = 3 + (0 if open else nlaps + 1)
	grid.add_theme_constant_override("h_separation", 34)
	grid.add_theme_constant_override("v_separation", 10)
	box.add_child(grid)
	var head := ["", "Driver", "Time"]
	if not open:
		for k in nlaps:
			head.append("Lap %d" % (k + 1))
		head.append("Best lap")
	for h in head:
		grid.add_child(_cell(h, Color(0.62, 0.66, 0.74), 22))
	var pos := 1
	for id in standings():
		var p: Dictionary = players[id]
		var col := Color.WHITE
		grid.add_child(_cell(Director.place(pos).trim_suffix("!").trim_suffix("!") if p.finish_pos != 0 else "–", Color(1.0, 0.85, 0.3) if pos == 1 and p.finish_pos != 0 else col, 30))
		var name_cell := _cell(p.name, col, 30)
		name_cell.add_theme_color_override("font_outline_color", p.car.paint_color)
		name_cell.add_theme_constant_override("outline_size", 3)
		grid.add_child(name_cell)
		grid.add_child(_cell(_fmt_time(p.finish_time) if p.finish_pos != 0 else "DNF", col, 30))
		if not open:
			var times: Array = p.lap_times
			for k in nlaps:
				if k < times.size():
					var t: float = times[k]
					var c := col
					if is_equal_approx(t, p.best):
						c = Color(0.75, 0.45, 1.0) if is_equal_approx(t, fastest) else Color(0.35, 0.95, 0.5)
					grid.add_child(_cell(_fmt_time(t), c, 28))
				else:
					grid.add_child(_cell("–", Color(0.5, 0.52, 0.58), 28))
			var bc := Color(0.75, 0.45, 1.0) if p.best > 0.0 and is_equal_approx(p.best, fastest) else Color(0.35, 0.95, 0.5)
			grid.add_child(_cell(_fmt_time(p.best) if p.best > 0.0 else "–", bc, 30))
		pos += 1
	if not open:
		var key := Label.new()
		key.text = "green: each driver's best lap   ·   purple: fastest lap of the race"
		key.add_theme_font_size_override("font_size", 18)
		key.add_theme_color_override("font_color", Color(0.62, 0.66, 0.74))
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(key)
	_table_box.visible = true


func _cell(text: String, col: Color, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _add_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE     # keep the keyboard for driving
	b.add_theme_font_size_override("font_size", 22)
	b.custom_minimum_size = Vector2(56, 52)
	b.pressed.connect(cb)
	_controls.add_child(b)
	return b


func _race_again() -> void:
	if not players.has(solo_id):
		return
	start_race()
	_apply_mode_ui()


func _change_track() -> void:
	$NetHost.stop()
	_clear_players()
	mode = ""
	to_lobby()
	_apply_mode_ui()
	$StartMenu.show_setup("single")


func _change_laps(d: int) -> void:
	if (state == State.LOBBY or state == State.RESULTS) and not (track and track.open):
		laps = clampi(laps + d, 1, 20)
		_update_controls()


func _on_start_pressed() -> void:
	if mode == "single":
		_race_again()
		return
	match state:
		State.LOBBY, State.RESULTS:
			start_race()
		State.COUNTDOWN, State.RACE:
			to_lobby()
			_place_all_on_grid()


func _update_controls() -> void:
	if _track_label == null:
		return
	_track_label.text = track.name if track else "-"
	_laps_label.text = _laps_text()
	for b in _laps_buttons:      # a point-to-point road is one run: no lap buttons
		b.disabled = track != null and (track.open or track.fixed_laps > 0)
		b.modulate.a = 0.0 if b.disabled else 1.0
	_start_button.text = "Stop race" if state == State.COUNTDOWN or state == State.RACE else "Start race"
	if _drive_button:
		_drive_button.text = "Stop driving" if players.has(HOST_ID) else "Drive here"
	if mode == "single":
		_start_button.text = "Restart"
	var has_walls := track != null and track.walls > 0.0
	_walls_button.disabled = not has_walls
	_walls_button.text = ("Walls: on" if walls_on else "Walls: off") if has_walls else "No walls"
