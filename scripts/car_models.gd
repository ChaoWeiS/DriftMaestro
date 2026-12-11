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
const BODIES := ["gt", "ae86", "civic", "nsx", "r34", "gtr", "rx7"]
const MODELS_DIR := "res://assets/models/cars/"

static var instance: CarModels
static var pack_loaded := false
static var progress := 0.0            ## 0..1 while downloading
static var _scenes := {}              # model path -> PackedScene, once read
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


## Web build without the models in its own files: they come from cars.pck.
static func _pack_needed() -> bool:
	return OS.has_feature("web") and path_for("gt") == ""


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
	var st := ResourceLoader.load_threaded_get_status(p)
	if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return null
	# finished in the background (taken once: keep it), or never asked / failed: read it now
	_scenes[p] = ResourceLoader.load_threaded_get(p) if st == ResourceLoader.THREAD_LOAD_LOADED else load(p)
	return _scenes[p]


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
	_http.download_file = cached
	_http.use_threads = true
	add_child(_http)
	_http.request_completed.connect(func(result: int, code: int, _h, _b) -> void:
		_http.queue_free()
		_http = null
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and _mount(cached):
			return
		push_warning("car models: download failed (%d / %d)" % [result, code])
		DirAccess.remove_absolute(cached)
		_tries += 1
		if _tries < 3:
			get_tree().create_timer(4.0 * _tries).timeout.connect(_fetch))
	# HTTPRequest wants a full address: cars.pck sits next to the page (index.html)
	var base := String(JavaScriptBridge.eval("new URL('%s', document.baseURI).href" % PACK)) if OS.has_feature("web") else PACK
	if OS.has_environment("DM_TEST_CARS_URL"):
		base = OS.get_environment("DM_TEST_CARS_URL")
	var err := _http.request("%s?v=%s" % [base, build.uri_encode()])
	if err != OK:
		push_warning("car models: couldn't ask for %s (%d)" % [base, err])


func _mount(file: String) -> bool:
	if not ProjectSettings.load_resource_pack(file, false):
		return false
	pack_loaded = true
	progress = 1.0
	_read_all()
	print("car models: in (%s)" % file.get_file())
	return true


## Read every model on a background thread, so a race starting doesn't stall on them.
func _read_all() -> void:
	for b: String in BODIES:
		var p := path_for(b)
		if p != "" and not _requested.has(p):
			if ResourceLoader.load_threaded_request(p, "", true) == OK:
				_requested[p] = true
	models_ready.emit()
