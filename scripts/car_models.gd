class_name CarModels
extends Node
## The 3D car models, loaded in the background so the game opens without waiting for them.
##
## In the web build they're a separate file next to the game (cars.pck, tools/ci_build.sh): it
## downloads while people are in the menu or picking a track, is kept in the browser for the next
## visit (per build), and then every model is read in on a background thread. Until a model is
## ready, View3D draws a stand-in car in the player's paint. Elsewhere (the editor, a desktop
## build) the models are already in the game's own files.

signal models_ready

const PACK := "cars.pck"
const BODIES := ["gt", "ae86", "civic", "nsx", "r34", "gtr", "rx7", "supra", "evo6", "impreza"]
const MODELS_DIR := "res://assets/models/cars/"
const MARKER := "res://assets/models/cars/pack.txt"

static var instance: CarModels
static var pack_loaded := false
static var progress := 0.0            ## 0..1 while downloading
static var _scenes := {}              # model path -> PackedScene, once read
static var status := ""               ## for the stand-in's name tag: "downloading", "reading", "failed (…)"
static var _asked_at := {}            # model path -> when its background read was asked for (s)
static var _retry_at := {}            # model path -> earliest time (s) to try reading it again after a failure
var _queue: Array[String] = []        # no threads (the web build): models still to read, one a frame
var _http: HTTPRequest
var _tries := 0
var _requested := {}                  # model path -> true (background load asked for)


func _ready() -> void:
	instance = self
	if OS.has_environment("DM_TEST_CARS_PACK"):
		# testing: the models arrive from this file after a few seconds (as if downloaded)
		get_tree().create_timer(float(OS.get_environment("DM_TEST_CARS_DELAY")) if OS.has_environment("DM_TEST_CARS_DELAY") else 3.0) \
			.timeout.connect(func(): _mount(OS.get_environment("DM_TEST_CARS_PACK")))
		return
	if _pack_needed() or OS.has_environment("DM_TEST_CARS_URL"):     # (testing: fetch from this address)
		_fetch()
	else:
		pack_loaded = true
		_read_all()


func _process(_dt: float) -> void:
	if _http and _http.get_body_size() > 0:
		progress = clampf(float(_http.get_downloaded_bytes()) / _http.get_body_size(), 0.0, 1.0)
	if not _queue.is_empty():
		var p: String = _queue.pop_front()
		if not _scenes.has(p):
			var loaded: Resource = load(p)
			if loaded != null:
				_scenes[p] = loaded
			else:
				_retry_at[p] = Time.get_ticks_msec() / 1000.0 + 3.0   # not ready yet: try again in a bit, don't give up for the session
		if _queue.is_empty():
			status = ""


## Background threads (not in the web build, which runs on one thread).
static func _threads() -> bool:
	if OS.has_environment("DM_TEST_NOTHREADS"):
		return false                          # testing the web build's way
	return not OS.has_feature("web") or OS.has_feature("threads")


## Web build without the models in its own files: they come from cars.pck.
## (The main file may still list the models' names without their contents, so ask for a file
## that only comes with them.)
static func _pack_needed() -> bool:
	return OS.has_feature("web") and not FileAccess.file_exists(MARKER)


static func path_for(body: String) -> String:
	for ext: String in ["glb", "gltf"]:
		var p := MODELS_DIR + body + "/model." + ext
		if ResourceLoader.exists(p):
			return p
	return ""


## The model, if it's in and read (else null: draw a stand-in for now).
static func scene(body: String) -> PackedScene:
	if not pack_loaded:
		return null
	var p := path_for(body)
	if p == "":
		p = path_for("gt")
		if p == "":
			return null
	if _scenes.has(p):
		return _scenes[p]
	if Time.get_ticks_msec() / 1000.0 < float(_retry_at.get(p, 0.0)):
		return null                           # a recent read failed (e.g. import not ready): wait, then retry
	if not _threads():
		var now: Resource = load(p)           # wanted now: read it now
		if now != null:
			_scenes[p] = now
		else:
			_retry_at[p] = Time.get_ticks_msec() / 1000.0 + 3.0
		return now
	var st := ResourceLoader.load_threaded_get_status(p)
	# still reading in the background (but never more than a few seconds: then read it now)
	if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS and Time.get_ticks_msec() / 1000.0 - float(_asked_at.get(p, 0.0)) < 8.0:
		return null
	# finished in the background (taken once: keep it), or never asked / failed: read it now
	var got: Resource = ResourceLoader.load_threaded_get(p) if st == ResourceLoader.THREAD_LOAD_LOADED else load(p)
	if got != null:
		_scenes[p] = got
	else:
		_retry_at[p] = Time.get_ticks_msec() / 1000.0 + 3.0   # failed reads are retried, not remembered as "no model"
	return got


func _fetch() -> void:
	# the build number (tools/ci_build.sh writes it into net_host.gd): a new build, a new file
	var build := String((load("res://scripts/net_host.gd") as GDScript).get_script_constant_map().get("BUILD", "dev"))
	var cached := "user://cars-%s.pck" % build.validate_filename()
	# a copy from an earlier visit to this same build: no download at all
	if FileAccess.file_exists(cached) and _mount(cached):
		return
	for f in DirAccess.get_files_at("user://"):          # older builds' copies
		if f.begins_with("cars-") and f.ends_with(".pck"):
			DirAccess.remove_absolute("user://" + f)
	_http = HTTPRequest.new()
	# into memory, then written out and closed here (a download_file isn't always finished and
	# closed when the request says it's done, and then it won't open)
	_http.download_chunk_size = 1 << 20
	_http.use_threads = true
	# GitHub Pages sends it gzipped and the browser has already unpacked it: Godot unpacking it
	# again fails (RESULT_BODY_DECOMPRESS_FAILED)
	_http.accept_gzip = false
	add_child(_http)
	_http.request_completed.connect(func(result: int, code: int, _h, body: PackedByteArray) -> void:
		_http.queue_free()
		_http = null
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and body.size() > 0:
			var f := FileAccess.open(cached, FileAccess.WRITE)
			if f:
				f.store_buffer(body)
				f.close()
				if _mount(cached):
					return
			else:
				status = "couldn't save the download (%d)" % FileAccess.get_open_error()
		push_warning("car models: download failed (%d / %d)" % [result, code])
		status = "download failed (%d/%d)" % [result, code]
		DirAccess.remove_absolute(cached)
		_tries += 1
		if _tries < 3:
			get_tree().create_timer(4.0 * _tries).timeout.connect(_fetch))
	# HTTPRequest wants a full address: cars.pck sits next to the page (index.html)
	var base := String(JavaScriptBridge.eval("new URL('%s', document.baseURI).href" % PACK)) if OS.has_feature("web") else PACK
	if OS.has_environment("DM_TEST_CARS_URL"):
		base = OS.get_environment("DM_TEST_CARS_URL")
	var err := _http.request("%s?v=%s" % [base, build.uri_encode()])
	status = "downloading"
	if err != OK:
		push_warning("car models: couldn't ask for %s (%d)" % [base, err])
		status = "couldn't download (%d)" % err


func _mount(file: String) -> bool:
	# replace: the game's own file may still list these names (without the models in them)
	if not ProjectSettings.load_resource_pack(file, true):
		status = "couldn't open the download (%d bytes)" % (FileAccess.get_file_as_bytes(file).size() if FileAccess.file_exists(file) else -1)
		push_warning("car models: " + status)
		return false
	pack_loaded = true
	progress = 1.0
	_read_all()
	print("car models: in (%s)" % file.get_file())
	return true


## Read every model on a background thread, so a race starting doesn't stall on them.
func _read_all() -> void:
	status = "reading"
	for b: String in BODIES:
		var p := path_for(b)
		if p == "" or _requested.has(p):
			continue
		_requested[p] = true
		if not _threads():
			_queue.append(p)                    # one a frame, so the game keeps running
		elif ResourceLoader.load_threaded_request(p, "", true) == OK:
			_asked_at[p] = Time.get_ticks_msec() / 1000.0
	if _threads():
		status = ""
	models_ready.emit()
