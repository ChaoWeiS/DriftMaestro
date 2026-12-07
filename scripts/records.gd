extends RefCounted
class_name Records
## Single-player records per track, saved on this PC / browser (user://records.json):
##   {"Hairpin Circuit": {"lap": 31.42, "race_3": 98.7, ...}, ...}

const FILE := "user://records.json"

static var _data := {}
static var _loaded := false


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	if FileAccess.file_exists(FILE):
		var d = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		if typeof(d) == TYPE_DICTIONARY:
			_data = d


static func _save() -> void:
	var f := FileAccess.open(FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_data, " "))


static func get_for(track_name: String) -> Dictionary:
	_load()
	var d = _data.get(track_name, {})
	return d if typeof(d) == TYPE_DICTIONARY else {}


## Record a finished race. Returns {"lap": true/false, "race": true/false}
## saying which records were beaten.
static func submit(track_name: String, best_lap: float, race_time: float, laps: int) -> Dictionary:
	_load()
	var rec := get_for(track_name)
	var key := "race_%d" % laps
	var new_lap := best_lap > 0.0 and (not rec.has("lap") or best_lap < float(rec.lap))
	var new_race := race_time > 0.0 and (not rec.has(key) or race_time < float(rec[key]))
	if new_lap:
		rec["lap"] = snappedf(best_lap, 0.01)
	if new_race:
		rec[key] = snappedf(race_time, 0.01)
	if new_lap or new_race:
		_data[track_name] = rec
		_save()
	return {"lap": new_lap, "race": new_race}


static func fmt(t: float) -> String:
	if t <= 0.0:
		return "–"
	return "%d:%05.2f" % [int(t) / 60, fmod(t, 60.0)]
