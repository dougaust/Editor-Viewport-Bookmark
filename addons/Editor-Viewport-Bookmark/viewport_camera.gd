@tool
extends RefCounted
## Helper for reading the current camera/view transform of an editor viewport.
## 3D slots (0-3) read via Viewport.get_camera_3d(); the 2D view reads via
## Viewport.global_canvas_transform (it has no camera).
##
## Returns plain dictionaries so callers never touch engine objects directly:
##   { ok = true, view_type = "3d"|"2d", viewport_index = int, ... }
##   { ok = false, reason = String }

const VIEWPORT_2D := -1
const NUM_3D_SLOTS := 4

static func view_type(viewport_index: int) -> String:
	if viewport_index == VIEWPORT_2D:
		return "2d"
	return "3d"

static func is_valid_index(viewport_index: int) -> bool:
	return (viewport_index >= 0 and viewport_index < NUM_3D_SLOTS) or viewport_index == VIEWPORT_2D

## Returns the Viewport for a target index (0-3 = 3D slots, -1 = 2D view).
## May return null if the editor has no such viewport available — callers must check.
static func get_viewport(viewport_index: int) -> Viewport:
	if not is_valid_index(viewport_index):
		return null
	if viewport_index == VIEWPORT_2D:
		return EditorInterface.get_editor_viewport_2d()
	return EditorInterface.get_editor_viewport_3d(viewport_index)

## Reads the current transform of the given target. Never caches engine objects;
## always re-queries the live viewport/camera on each call.
static func read_transform(viewport_index: int) -> Dictionary:
	if not is_valid_index(viewport_index):
		return { "ok": false, "reason": "Invalid viewport index %d" % viewport_index }
	var vp := get_viewport(viewport_index)
	if vp == null or not is_instance_valid(vp):
		return { "ok": false, "reason": _slot_label(viewport_index) + " is unavailable (no viewport instance). It may be hidden in single-view mode — switch the editor layout or pick another target." }
	if viewport_index == VIEWPORT_2D:
		return _read_2d(vp, viewport_index)
	return _read_3d(vp, viewport_index)

static func _slot_label(viewport_index: int) -> String:
	if viewport_index == VIEWPORT_2D:
		return "2D View"
	return "3D Viewport %d" % viewport_index

static func _read_3d(vp: Viewport, viewport_index: int) -> Dictionary:
	var cam := vp.get_camera_3d()
	if cam == null or not is_instance_valid(cam):
		return { "ok": false, "reason": _slot_label(viewport_index) + " has no active camera (or the Camera Override system is active — get_camera_3d() returns null/override in that mode). Check the editor layout and try again." }
	var pos := cam.position
	var rot := cam.rotation_degrees
	return {
		"ok": true,
		"view_type": "3d",
		"viewport_index": viewport_index,
		"position": [pos.x, pos.y, pos.z],
		"rotation_deg": [rot.x, rot.y, rot.z],
	}

static func _read_2d(vp: Viewport, viewport_index: int) -> Dictionary:
	var t := vp.global_canvas_transform
	if not t.is_finite():
		return { "ok": false, "reason": _slot_label(viewport_index) + " returned a non-finite canvas transform — refusing to capture it." }
	var scale := t.get_scale()
	# v1 stores uniform scale (outline §6.3 example schema); non-uniform 2D scales are not supported yet.
	if absf(scale.x - scale.y) > 0.001:
		return { "ok": false, "reason": _slot_label(viewport_index) + " has a non-uniform canvas scale (%s) — v1 only supports uniform scale; refusing to capture it lossily." % str(scale) }
	return {
		"ok": true,
		"view_type": "2d",
		"viewport_index": viewport_index,
		"transform_2d": {
			"origin": [t.get_origin().x, t.get_origin().y],
			"rotation_deg": rad_to_deg(t.get_rotation()),
			"scale": scale.x,
		},
	}

## Applies a saved point to the given target viewport. Never caches engine objects;
## always re-queries the live viewport/camera on each call. Returns { ok, reason? }.
static func apply_transform(viewport_index: int, point: Dictionary) -> Dictionary:
	if not is_valid_index(viewport_index):
		return { "ok": false, "reason": "Invalid viewport index %d" % viewport_index }
	var vp := get_viewport(viewport_index)
	if vp == null or not is_instance_valid(vp):
		return { "ok": false, "reason": _slot_label(viewport_index) + " is unavailable (no viewport instance). It may be hidden in single-view mode — switch the editor layout or pick another target." }
	if viewport_index == VIEWPORT_2D:
		return _apply_2d(vp, point, viewport_index)
	return _apply_3d(vp, point, viewport_index)

## Resets the given target viewport to its default state (Phase 5.6) — position/rotation zeroed for 3D;
## origin (0, 0) / rotation 0 / scale-zoom 1.0 for 2D. Works like any list item but with a hardcoded all-defaults record:
## it operates on the currently selected target and never touches saved points or JSON data.
## Never caches engine objects; always re-queries the live viewport/camera on each call. Returns { ok, reason? }.
static func reset_to_zero(viewport_index: int) -> Dictionary:
	if not is_valid_index(viewport_index):
		return { "ok": false, "reason": "Invalid viewport index %d" % viewport_index }
	var vp := get_viewport(viewport_index)
	if vp == null or not is_instance_valid(vp):
		return { "ok": false, "reason": _slot_label(viewport_index) + " is unavailable (no viewport instance). It may be hidden in single-view mode — switch the editor layout or pick another target." }
	if viewport_index == VIEWPORT_2D:
		# Identity default view: origin (0, 0), rotation 0, scale/zoom 1.0. The editor's canvas transform is recomputed each draw from zoom + view_offset, so driving the widget state directly (same path as apply) yields a zeroed view; there is no stored rotation state to reset.
		if not _set_editor_view(Vector2(0, 0), 1.0):
			return { "ok": false, "reason": "Could not find the CanvasItemEditor viewport/scrollbars — internal path unavailable." }
		return { "ok": true }
	var cam := vp.get_camera_3d()
	if cam == null or not is_instance_valid(cam):
		return { "ok": false, "reason": _slot_label(viewport_index) + " has no active camera (or the Camera Override system is active — get_camera_3d() returns null/override in that mode). Check the editor layout and try again." }
	cam.position = Vector3(0, 0, 0)
	cam.rotation_degrees = Vector3(0, 0, 0)
	return { "ok": true }

static func _apply_3d(vp: Viewport, point: Dictionary, viewport_index: int) -> Dictionary:
	var cam := vp.get_camera_3d()
	if cam == null or not is_instance_valid(cam):
		return { "ok": false, "reason": _slot_label(viewport_index) + " has no active camera (or the Camera Override system is active — get_camera_3d() returns null/override in that mode). Check the editor layout and try again." }
	var pos = point.get("position", null)
	var rot = point.get("rotation_deg", null)
	if typeof(pos) != TYPE_ARRAY or pos.size() != 3:
		return { "ok": false, "reason": "Saved point is missing a valid position array — cannot apply it." }
	if typeof(rot) != TYPE_ARRAY or rot.size() != 3:
		return { "ok": false, "reason": "Saved point is missing a valid rotation_deg array — cannot apply it." }
	cam.position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	cam.rotation_degrees = Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
	return { "ok": true }

## Opt-in alternative apply path (Phase 5.5 test) — drives the editor's own 2D view state via tree traversal + bound methods instead of a one-shot write to global_canvas_transform.
## Limitations (verified against engine source, Phases 5.4/5.5): only `center_at()` and `update_viewport()` are exposed to ClassDB on CanvasItemEditor; neither can restore zoom or rotation — the view is recentered at the CURRENT zoom only. The blue box will still be wrong-sized if the saved scale differs from current zoom. Not wired into the panel by default.
static func apply_transform_internal(viewport_index: int, point: Dictionary) -> Dictionary:
	if viewport_index != VIEWPORT_2D:
		return { "ok": false, "reason": "Internal path only supports the 2D view." }
	var t = point.get("transform_2d", null)
	if typeof(t) != TYPE_DICTIONARY:
		return { "ok": false, "reason": "Saved 2D point is missing its transform_2d data — cannot apply it." }
	var origin = t.get("origin", null)
	if typeof(origin) != TYPE_ARRAY or origin.size() != 2:
		return { "ok": false, "reason": "Saved 2D point is missing a valid origin — cannot apply it." }
	var rot_deg = t.get("rotation_deg", null)
	var scale = t.get("scale", null)
	if typeof(rot_deg) != TYPE_FLOAT and typeof(rot_deg) != TYPE_INT:
		return { "ok": false, "reason": "Saved 2D point is missing a valid rotation — cannot apply it." }
	if typeof(scale) != TYPE_FLOAT and typeof(scale) != TYPE_INT:
		return { "ok": false, "reason": "Saved 2D point is missing a valid scale — cannot apply it." }
	var s := float(scale)
	if not is_finite(s) or absf(s) < 0.0001:
		return { "ok": false, "reason": "Saved 2D point has an invalid scale (%s) — cannot apply it." % str(scale) }
	var editor := _find_canvas_item_editor()
	if editor == null or not is_instance_valid(editor):
		return { "ok": false, "reason": "Could not find the CanvasItemEditor instance in the editor tree — internal path unavailable." }
	if not editor.has_method("center_at"):
		return { "ok": false, "reason": "Found CanvasItemEditor but it has no center_at() method — internal path unavailable (engine version mismatch?)." }
	# Anchor choice: the saved record stores origin/rotation/scale of the canvas transform, not a scene point, so there is no natural anchor to recenter on. Centering on the scene origin (0, 0) is an arbitrary but stable default — see phase-5.5.md for details and limitations.
	editor.center_at(Vector2(0, 0))
	return { "ok": true }

## Finds the editor's internal CanvasItemEditor instance by walking the editor main screen tree (class name match). Returns null if not found or invalid.
static func _find_canvas_item_editor() -> Node:
	var root := EditorInterface.get_editor_main_screen()
	if root == null or not is_instance_valid(root):
		return null
	return _walk_for_class(root, "CanvasItemEditor")

static func _walk_for_class(p_node: Node, p_class_name: String) -> Node:
	if p_node == null or not is_instance_valid(p_node):
		return null
	var cls := str(p_node.get_class())
	if cls == p_class_name or cls.contains(p_class_name):
		return p_node
	for child in p_node.get_children():
		var found := _walk_for_class(child, p_class_name)
		if found != null and is_instance_valid(found):
			return found
	return null

static func _apply_2d(vp: Viewport, point: Dictionary, viewport_index: int) -> Dictionary:
	var t = point.get("transform_2d", null)
	if typeof(t) != TYPE_DICTIONARY:
		return { "ok": false, "reason": "Saved 2D point is missing its transform_2d data — cannot apply it." }
	var origin = t.get("origin", null)
	if typeof(origin) != TYPE_ARRAY or origin.size() != 2:
		return { "ok": false, "reason": "Saved 2D point is missing a valid origin — cannot apply it." }
	var rot_deg = t.get("rotation_deg", null)
	var scale = t.get("scale", null)
	if typeof(rot_deg) != TYPE_FLOAT and typeof(rot_deg) != TYPE_INT:
		return { "ok": false, "reason": "Saved 2D point is missing a valid rotation — cannot apply it." }
	if typeof(scale) != TYPE_FLOAT and typeof(scale) != TYPE_INT:
		return { "ok": false, "reason": "Saved 2D point is missing a valid scale — cannot apply it." }
	var s := float(scale)
	if not is_finite(s) or absf(s) < 0.0001:
		return { "ok": false, "reason": "Saved 2D point has an invalid scale (%s) — cannot apply it." % str(scale) }
	
	# The saved origin is NOT a scene coordinate — it is the translation column of global_canvas_transform,
	# which equals -view_offset * zoom (see CanvasItemEditor::_draw_viewport in engine source).
	# Restore exactly what was captured: view_offset = -origin / scale; scrollbar values ARE view_offset
	# in scene coords (see _update_scroll), so no half-size subtraction is needed here.
	var target_offset := Vector2(-float(origin[0]) / s, -float(origin[1]) / s)

	if not _set_editor_view(target_offset, s):
		return { "ok": false, "reason": "Could not find the CanvasItemEditor viewport/scrollbars — internal path unavailable." }

	return { "ok": true }


## Sets the editor's 2D view to a given top-left scene offset and zoom by driving the widget + scrollbar state directly (the only public handles available from GDScript). Returns false if any required node is missing or not in an editor context.
static func _set_editor_view(offset: Vector2, zoom: float) -> bool:
	if not Engine.is_editor_hint():
		return false

	var editor_viewport = EditorInterface.get_base_control().find_child("@CanvasItemEditorViewport*", true, false)
	if editor_viewport == null or not is_instance_valid(editor_viewport):
		return false

	var zoomer = editor_viewport.find_child("@EditorZoomWidget*", true, false)
	if zoomer == null or not is_instance_valid(zoomer):
		return false

	# set_zoom only updates the widget label — it does NOT propagate to the editor; emitting zoom_changed
	# triggers CanvasItemEditor::_update_zoom → _zoom_on_position, which applies the new zoom (re-anchoring around screen center).
	zoomer.set_zoom(zoom)
	zoomer.zoom_changed.emit(zoom)

	var hscroll = editor_viewport.find_child("@HScrollBar*", true, false)
	if hscroll == null or not is_instance_valid(hscroll):
		return false
	var vscroll = editor_viewport.find_child("@VScrollBar*", true, false)
	if vscroll == null or not is_instance_valid(vscroll):
		return false

	# Scrollbar values ARE view_offset in scene coords — set them LAST so they win over the zoom re-anchor.
	hscroll.value = offset.x
	vscroll.value = offset.y
	return true
