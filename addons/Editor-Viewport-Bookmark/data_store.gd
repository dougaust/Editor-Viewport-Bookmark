@tool
extends RefCounted
## Per-scene JSON persistence for camera points.
## One file per scene under res://EVB-points/, named by a sanitized version of the scene's res:// path.
## Schema (v1): { "version": 1, "scene_path": String, "points": [ ... ] }
## Point records:
##   3D: { id, name, note, viewport_index (0-3), view_type="3d", position=[x,y,z], rotation_deg=[rx,ry,rz], created_at }
##   2D: { id, name, note, viewport_index=-1, view_type="2d", transform_2d={origin=[x,y], rotation_deg, scale}, created_at }
## NOTE: method names deliberately avoid GDScript builtins (e.g. "load") — unqualified calls inside this class
## resolve to the global builtin, not to a same-named static method of this script.

const FOLDER := "res://EVB-points/"
const SCHEMA_VERSION := 1

## Sanitizes a scene res:// path into a safe filename (e.g. "scenes__level1.tscn.json").
static func file_name_for(scene_path: String) -> String:
	var name := scene_path
	if name.begins_with("res://"):
		name = name.substr(6)
	# Replace any path separator / unsafe char with "_" (keep dots and dashes for readability).
	var out := ""
	for i in range(name.length()):
		var c := name[i]
		if c == "/" or c == "\\" or c == ":" or c == "*" or c == "?" or c == "\"" or c == "<" or c == ">" or c == "|":
			out += "_"
		else:
			out += c
	if out.is_empty():
		out = "unknown_scene"
	return out + ".json"

static func file_path_for(scene_path: String) -> String:
	return FOLDER + file_name_for(scene_path)

## Ensures the storage folder exists (creates it if missing). Returns true on success.
static func ensure_folder() -> bool:
	var dir := DirAccess.open("res://")
	if dir == null:
		return false
	if not dir.dir_exists("EVB-points"):
		var err := dir.make_dir("EVB-points")
		if err != OK and err != ERR_ALREADY_EXISTS:
			return false
	return true

## Loads points for a scene. Never crashes on missing/corrupt files — returns { ok, error?, data }.
static func load_points(scene_path: String) -> Dictionary:
	if scene_path == "" or not ensure_folder():
		return { "ok": false, "error": "Cannot access res://EVB-points/ (no scene open?)." }
	var path := file_path_for(scene_path)
	if not FileAccess.file_exists(path):
		return { "ok": true, "data": _empty_document(scene_path) }
	var text := FileAccess.get_file_as_string(path)
	if text == null or text.is_empty():
		return { "ok": false, "error": "File is empty or unreadable: %s" % path }
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return { "ok": false, "error": "Corrupt JSON in %s — file will not be overwritten; fix or delete it manually." % path }
	var doc := _validate(parsed, scene_path)
	if not doc["valid"]:
		return { "ok": false, "error": "Invalid schema in %s: %s" % [path, doc["reason"]] }
	var data := doc["data"] as Dictionary
	var warnings := []
	if doc.has("warning"):
		warnings.append(str(doc["warning"]))
	if str(data.get("scene_path", "")) != scene_path:
		# Non-fatal mismatch (e.g. scene renamed/moved since the file was written) — warn but still load.
		warnings.append("Stored scene_path '%s' does not match current scene '%s' — points may belong to a renamed/moved scene." % [str(data.get("scene_path")), scene_path])
	var result := { "ok": true, "data": data }
	if not warnings.is_empty():
		result["warning"] = "; ".join(warnings)
	return result

## Filters points for the given target viewport (0-3 = 3D slots, -1 = 2D view).
## 3D targets share one list across all four slots — any saved 3D point can be applied to whichever
## 3D viewport is selected; only the stored capture slot (provenance) differs per record.
## The 2D target shows only 2D points (there is a single 2D view, so no sharing applies).
static func filter_points(points: Array, target_viewport_index: int) -> Array:
	var view_type := "3d" if target_viewport_index != -1 else "2d"
	var filtered := []
	for p in points:
		if typeof(p) == TYPE_DICTIONARY and str(p.get("view_type", "")) == view_type:
			filtered.append(p)
	return filtered

## Validates and normalizes a parsed document. Returns { valid, reason?, data }.
static func _validate(parsed: Dictionary, expected_scene_path: String) -> Dictionary:
	if not parsed.has("version") or int(parsed["version"]) != SCHEMA_VERSION:
		return { "valid": false, "reason": "missing/unsupported version (expected %d)" % SCHEMA_VERSION }
	if not parsed.has("points") or typeof(parsed["points"]) != TYPE_ARRAY:
		return { "valid": false, "reason": "missing 'points' array" }
	var points := []
	var dropped := 0
	for p in parsed["points"]:
		if typeof(p) != TYPE_DICTIONARY:
			dropped += 1
			continue
		var norm := _normalize_point(p)
		if norm.is_empty():
			dropped += 1
		else:
			points.append(norm)
	var data := {
			"version": SCHEMA_VERSION,
			"scene_path": str(parsed.get("scene_path", expected_scene_path)),
			"points": points,
		}
	if dropped > 0:
		return { "valid": true, "data": data, "warning": "Dropped %d invalid point record(s) during load." % dropped }
	return { "valid": true, "data": data }

## Normalizes one raw point dict; returns {} if it is unusable.
static func _normalize_point(p: Dictionary) -> Dictionary:
	var id := str(p.get("id", ""))
	var name := str(p.get("name", "")).strip_edges()
	if id == "" or name == "":
		return {}
	var view_type := str(p.get("view_type", ""))
	var viewport_index = p.get("viewport_index", null)
	# JSON round-trip parses all numbers as float — accept both int and float, then cast to int.
	if typeof(viewport_index) != TYPE_INT and typeof(viewport_index) != TYPE_FLOAT:
		return {}
	viewport_index = int(viewport_index)
	var note := str(p.get("note", ""))
	var created_at := str(p.get("created_at", ""))
	if view_type == "3d":
		var pos = p.get("position", null)
		var rot = p.get("rotation_deg", null)
		if typeof(pos) != TYPE_ARRAY or pos.size() != 3:
			return {}
		if typeof(rot) != TYPE_ARRAY or rot.size() != 3:
			return {}
		var out := {
			"id": id, "name": name, "note": note, "view_type": "3d",
			"viewport_index": viewport_index,
			"position": [float(pos[0]), float(pos[1]), float(pos[2])],
			"rotation_deg": [float(rot[0]), float(rot[1]), float(rot[2])],
			"created_at": created_at,
		}
		_apply_color(out, p)
		return out
	if view_type == "2d":
		var t = p.get("transform_2d", null)
		if typeof(t) != TYPE_DICTIONARY:
			return {}
		var origin = t.get("origin", null)
		if typeof(origin) != TYPE_ARRAY or origin.size() != 2:
			return {}
		var rot_deg = t.get("rotation_deg", null)
		var scale = t.get("scale", null)
		if typeof(rot_deg) != TYPE_FLOAT and typeof(rot_deg) != TYPE_INT:
			return {}
		if typeof(scale) != TYPE_FLOAT and typeof(scale) != TYPE_INT:
			return {}
		var out := {
			"id": id, "name": name, "note": note, "view_type": "2d",
			"viewport_index": viewport_index,
			"transform_2d": {
				"origin": [float(origin[0]), float(origin[1])],
				"rotation_deg": float(rot_deg),
				"scale": float(scale),
			},
			"created_at": created_at,
		}
		_apply_color(out, p)
		return out
	return {}

static func _empty_document(scene_path: String) -> Dictionary:
	return { "version": SCHEMA_VERSION, "scene_path": scene_path, "points": [] }

## Saves a full document. Returns true on success. Never overwrites corrupt files — callers must load first.
static func write_points(scene_path: String, data: Dictionary) -> bool:
	if not ensure_folder():
		return false
	var path := file_path_for(scene_path)
	var out := {
		"version": SCHEMA_VERSION,
		"scene_path": scene_path,
		"points": data.get("points", []),
	}
	var text := JSON.stringify(out, "\t")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true

## Appends a new point (capture data from viewport_camera.read_transform + name/note).
## Returns { ok, error?, warning?, point? } — never throws on bad input.
static func add_point(scene_path: String, capture: Dictionary, name: String, note: String) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	if not capture.get("ok", false):
		return { "ok": false, "error": str(capture.get("reason", "Capture failed.")) }
	var trimmed_name := name.strip_edges()
	if trimmed_name == "":
		return { "ok": false, "error": "Point name is required." }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var point := _build_point(capture, trimmed_name, note.strip_edges())
	data["points"].append(point)
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "point": point, "count": data["points"].size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

## Updates the name/note of an existing point by id. Returns { ok, error?, warning?, point? }.
static func update_point(scene_path: String, point_id: String, new_name: String, new_note: String) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	var trimmed := new_name.strip_edges()
	if trimmed == "":
		return { "ok": false, "error": "Point name is required." }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var points = data.get("points", [])
	var idx := -1
	for i in range(points.size()):
		if typeof(points[i]) == TYPE_DICTIONARY and str(points[i].get("id", "")) == point_id:
			idx = i
			break
	if idx < 0:
		return { "ok": false, "error": "Point no longer exists — refresh the list." }
	points[idx]["name"] = trimmed
	points[idx]["note"] = new_note.strip_edges()
	data["points"] = points
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "point": points[idx], "count": points.size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

## Deletes a point by id. Returns { ok, error?, warning?, deleted?, count? }.
static func delete_point(scene_path: String, point_id: String) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var points = data.get("points", [])
	var idx := -1
	for i in range(points.size()):
		if typeof(points[i]) == TYPE_DICTIONARY and str(points[i].get("id", "")) == point_id:
			idx = i
			break
	if idx < 0:
		return { "ok": false, "error": "Point no longer exists — refresh the list." }
	var removed = points[idx]
	points.remove_at(idx)
	data["points"] = points
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "deleted": removed, "count": points.size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

## Moves a point one position earlier (direction = -1) or later (direction = +1) within its view_type group.
## Only same-view_type neighbours are swapped, so the visible list order is preserved exactly.
## Returns { ok: true, moved: bool, reason?, point?, count? } — never throws on bad input.
static func move_point(scene_path: String, point_id: String, direction: int) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var points = data.get("points", [])
	var idx := -1
	for i in range(points.size()):
		if typeof(points[i]) == TYPE_DICTIONARY and str(points[i].get("id", "")) == point_id:
			idx = i
			break
	if idx < 0:
		return { "ok": false, "error": "Point no longer exists — refresh the list." }
	var view_type := str(points[idx].get("view_type", ""))
	var j := idx + direction
	while j >= 0 and j < points.size():
		if typeof(points[j]) == TYPE_DICTIONARY and str(points[j].get("view_type", "")) == view_type:
			break
		j += direction
	if j < 0 or j >= points.size():
		return { "ok": true, "moved": false, "reason": "Already at the %s of the list." % ("top" if direction < 0 else "bottom") }
	var tmp = points[idx]
	points[idx] = points[j]
	points[j] = tmp
	data["points"] = points
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "moved": true, "point": points[j], "count": points.size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

## Applies an optional "color" (#RRGGBB, uppercase) from raw record `p` onto the normalized dict `out`.
## Invalid or missing colours are silently dropped (treated as unset).
static func _apply_color(out: Dictionary, p: Dictionary) -> void:
	var color := str(p.get("color", "")).strip_edges().to_upper()
	if color == "":
		return
	if color.length() == 7 and color.begins_with("#"):
		var valid := true
		for c in color.substr(1):
			if c not in "0123456789ABCDEF":
				valid = false
				break
		if valid:
			out["color"] = color

## Sets (or clears, with an empty color_hex) the background colour of an existing point.
## Returns { ok: true, point?, count?, warning? } — never throws on bad input.
static func set_point_color(scene_path: String, point_id: String, color_hex: String) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var points = data.get("points", [])
	var idx := -1
	for i in range(points.size()):
		if typeof(points[i]) == TYPE_DICTIONARY and str(points[i].get("id", "")) == point_id:
			idx = i
			break
	if idx < 0:
		return { "ok": false, "error": "Point no longer exists — refresh the list." }
	var trimmed := color_hex.strip_edges()
	if trimmed == "":
		points[idx].erase("color")
	else:
		var hex := trimmed.to_upper()
		if hex.length() != 7 or not hex.begins_with("#"):
			return { "ok": false, "error": "Invalid colour '%s' — expected #RRGGBB." % trimmed }
		var valid := true
		for c in hex.substr(1):
			if c not in "0123456789ABCDEF":
				valid = false
				break
		if not valid:
			return { "ok": false, "error": "Invalid colour '%s' — expected #RRGGBB." % trimmed }
		points[idx]["color"] = hex
	data["points"] = points
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "point": points[idx], "count": points.size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

## Updates only the stored location of an existing point (position/rotation for 3D, transform_2d for 2D) plus its provenance slot.
## id/name/note/created_at are kept unchanged. Returns { ok, error?, warning?, point? } — never throws on bad input.
static func update_location(scene_path: String, point_id: String, capture: Dictionary) -> Dictionary:
	if scene_path == "":
		return { "ok": false, "error": "No scene open — cannot save points." }
	if not capture.get("ok", false):
		return { "ok": false, "error": str(capture.get("reason", "Capture failed.")) }
	var loaded := load_points(scene_path)
	if not loaded["ok"]:
		return { "ok": false, "error": loaded["error"] }
	var data := loaded["data"] as Dictionary
	var points = data.get("points", [])
	var idx := -1
	for i in range(points.size()):
		if typeof(points[i]) == TYPE_DICTIONARY and str(points[i].get("id", "")) == point_id:
			idx = i
			break
	if idx < 0:
		return { "ok": false, "error": "Point no longer exists — refresh the list." }
	var point := points[idx] as Dictionary
	if str(point.get("view_type", "")) != str(capture.get("view_type", "")):
		return { "ok": false, "error": "Point is a %s point but the selected target is the other view type — cannot update location." % str(point.get("view_type", "?")) }
	if capture["view_type"] == "3d":
		point["position"] = [float(capture["position"][0]), float(capture["position"][1]), float(capture["position"][2])]
		point["rotation_deg"] = [float(capture["rotation_deg"][0]), float(capture["rotation_deg"][1]), float(capture["rotation_deg"][2])]
	else:
		var t = capture["transform_2d"]
		point["transform_2d"] = {
			"origin": [float(t["origin"][0]), float(t["origin"][1])],
			"rotation_deg": float(t["rotation_deg"]),
			"scale": float(t["scale"]),
		}
	point["viewport_index"] = int(capture["viewport_index"])
	points[idx] = point
	data["points"] = points
	if not write_points(scene_path, data):
		return { "ok": false, "error": "Failed to write %s — check file permissions / disk space." % file_path_for(scene_path) }
	var result := { "ok": true, "point": point, "count": points.size() }
	if loaded.has("warning"):
		result["warning"] = loaded["warning"]
	return result

static func _build_point(capture: Dictionary, name: String, note: String) -> Dictionary:
	var point := {
		"id": _new_id(),
		"name": name,
		"note": note,
		"view_type": capture["view_type"],
		"viewport_index": int(capture["viewport_index"]),
		"created_at": _now_iso(),
	}
	if capture["view_type"] == "3d":
		point["position"] = [float(capture["position"][0]), float(capture["position"][1]), float(capture["position"][2])]
		point["rotation_deg"] = [float(capture["rotation_deg"][0]), float(capture["rotation_deg"][1]), float(capture["rotation_deg"][2])]
	else:
		var t = capture["transform_2d"]
		point["transform_2d"] = {
			"origin": [float(t["origin"][0]), float(t["origin"][1])],
			"rotation_deg": float(t["rotation_deg"]),
			"scale": float(t["scale"]),
		}
	return point

static func _new_id() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var hex := "0123456789abcdef"
	var out := ""
	for i in range(32):
		out += hex[rng.randi_range(0, 15)]
	return "%s-%s-4%s-%s-%s" % [out.substr(0, 8), out.substr(8, 4), out.substr(13, 3), hex[rng.randi_range(8, 11)] + out.substr(17, 3), out.substr(20, 12)]

static func _now_iso() -> String:
	var t := Time.get_datetime_dict_from_system()
	return "%04d-%02d-%02dT%02d:%02d:%02dZ" % [t["year"], t["month"], t["day"], t["hour"], t["minute"], t["second"]]
