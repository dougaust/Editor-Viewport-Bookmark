extends VBoxContainer
## Docked GUI panel for Scene Camera Bookmarks.
## Viewport selector + Add-point flow (name/note -> capture -> save) + points list
## shared across all four 3D slots (2D view keeps its own single-view list) + "Apply to this viewport" jump.
## Edit name/note inline + delete (two-step confirm) are implemented here; scene-change refresh wiring lives in plugin.gd.
## Phase 5.7: the capture form and the edit area are collapsible sections — collapsing them lets the points list expand to fill the panel.
## The whole panel sits inside an outer scroll pane so it fits smaller screen sections; the inner content sizes to its children and scrolls when needed.
## Section B also has an "Update location" button (between Save and Delete) that re-captures the current target viewport transform into the selected point, keeping name/note unchanged.

const VIEWPORT_CAMERA := preload("res://addons/Editor-Viewport-Bookmark/viewport_camera.gd")
const DATA_STORE := preload("res://addons/Editor-Viewport-Bookmark/data_store.gd")

# Option index -> target viewport index (0..3 = 3D slots, -1 = 2D view)
const TARGETS: Array[int] = [0, 1, 2, 3, VIEWPORT_CAMERA.VIEWPORT_2D]

var _status_label: Label = null        # scene line (set by plugin on scene change)
var _result_label: Label = null         # last capture/apply result / errors
var _selector: OptionButton = null
var _name_edit: LineEdit = null
var _note_edit: TextEdit = null
var _capture_button: Button = null

var _empty_label: Label = null          # shown when the filtered list is empty
var _list_scroll: ScrollContainer = null
var _list_container: VBoxContainer = null
var _detail_name_edit: LineEdit = null
var _detail_summary: Label = null
var _detail_note_edit: TextEdit = null
var _detail_source: Label = null
var _list_hint: Label = null
var _save_button: Button = null
var _update_button: Button = null
var _apply_button: Button = null
var _reset_button: Button = null
var _delete_button: Button = null
var _footer_label: Label = null         # count + file path (+ load warning)
var _pending_delete: bool = false       # delete-confirm armed state for the selected row

var _points: Array = []                # filtered points for the current target/scene
var _selected_row: int = -1            # index into _points; -1 = none selected
var _style_normal: StyleBoxFlat = null
var _style_selected: StyleBoxFlat = null

## Creates a flat full-width header button that toggles `content`'s visibility (Phase 5.7).
## The marker flips between "▼" (open) and "▶" (closed); the title is stored in meta so it survives rebuilds.
func _make_section_header(title: String, content: Control) -> Button:
	var header := Button.new()
	header.text = "▼  %s" % title
	header.flat = true
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.set_meta("section_title", title)
	header.pressed.connect(func() -> void: _toggle_section(header, content))
	return header

func _toggle_section(header: Button, content: Control) -> void:
	var open := content.visible
	content.visible = not open
	header.text = ("▶  " if open else "▼  ") + str(header.get_meta("section_title", ""))

func _ready() -> void:
	# --- Outer scroll pane (Phase 5.7 alteration): the whole panel fits smaller screen sections; inner content sizes to its children and scrolls when needed. ---
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)

	#var title := Label.new()
	#title.text = "Scene Camera Bookmarks"
	#title.add_theme_font_size_override("font_size", 16)
	#content.add_child(title)

	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.text = "Scene: (no scene open)"
	content.add_child(_status_label)

	var selector_row := HBoxContainer.new()
	var selector_label := Label.new()
	selector_label.text = "Viewport:"
	selector_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	selector_row.add_child(selector_label)
	_selector = OptionButton.new()
	for i in range(TARGETS.size()):
		var idx: int = TARGETS[i]
		if idx == VIEWPORT_CAMERA.VIEWPORT_2D:
			_selector.add_item("2D View", i)
		else:
			_selector.add_item("3D Viewport %d" % idx, i)
	# Default = slot 0 (no documented active-viewport API; manual pick is the fallback per outline §5/§10)
	_selector.selected = 0
	_selector.item_selected.connect(_on_selector_changed)
	selector_row.add_child(_selector)
	content.add_child(selector_row)

	# --- Section A (collapsible): capture form — name, note, capture button ---
	var capture_content := VBoxContainer.new()
	capture_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	capture_content.add_theme_constant_override("separation", 2)
	var name_label := Label.new()
	name_label.text = "Name:"
	capture_content.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "e.g. Hero shot framing"
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	capture_content.add_child(_name_edit)

	var note_label := Label.new()
	note_label.text = "Note:"
	capture_content.add_child(note_label)
	_note_edit = TextEdit.new()
	_note_edit.placeholder_text = "Why does this point exist? (optional)"
	_note_edit.custom_minimum_size = Vector2(0, 48)
	_note_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	capture_content.add_child(_note_edit)

	_capture_button = Button.new()
	_capture_button.text = "Capture current camera"
	_capture_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_capture_button.pressed.connect(_on_capture_pressed)
	capture_content.add_child(_capture_button)
	content.add_child(_make_section_header("Capture new point", capture_content))
	content.add_child(capture_content)

	# --- Points list (filtered by selected viewport) ---
	var list_header := Label.new()
	list_header.text = "Saved points:"
	list_header.add_theme_font_size_override("font_size", 12)
	content.add_child(list_header)
	_list_hint = Label.new()
	_list_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list_hint.add_theme_font_size_override("font_size", 10)
	content.add_child(_list_hint)

	_empty_label = Label.new()
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.text = "No points saved yet — capture one above."
	_empty_label.visible = false
	content.add_child(_empty_label)

	_list_scroll = ScrollContainer.new()
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.custom_minimum_size = Vector2(0, 120)
	content.add_child(_list_scroll)
	_list_container = VBoxContainer.new()
	_list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_container.add_theme_constant_override("separation", 4)
	_list_scroll.add_child(_list_container)

	# --- Apply + Return-to-zero buttons (between the points list and the edit fields section) ---
	var action_row := HBoxContainer.new()
	action_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_theme_constant_override("separation", 6)
	_apply_button = Button.new()
	_apply_button.text = "Apply to this viewport"
	_apply_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_button.disabled = true
	_apply_button.pressed.connect(_on_apply_pressed)
	action_row.add_child(_apply_button)
	_reset_button = Button.new()
	_reset_button.text = "Return to zero"
	_reset_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reset_button.pressed.connect(_on_reset_pressed)
	action_row.add_child(_reset_button)
	content.add_child(action_row)

	# --- Section B (collapsible): edit area for the selected point + Save/Delete buttons ---
	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 2)
	_detail_name_edit = LineEdit.new()
	_detail_name_edit.placeholder_text = "Point name (select a point above)"
	_detail_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_child(_detail_name_edit)
	_detail_summary = Label.new()
	_detail_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_summary.text = ""
	_detail_summary.add_theme_font_size_override("font_size", 10)
	detail.add_child(_detail_summary)
	_detail_note_edit = TextEdit.new()
	_detail_note_edit.placeholder_text = "Why does this point exist? (optional)"
	_detail_note_edit.custom_minimum_size = Vector2(0, 48)
	_detail_note_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_child(_detail_note_edit)
	_detail_source = Label.new()
	_detail_source.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_source.text = ""
	_detail_source.add_theme_font_size_override("font_size", 10)
	detail.add_child(_detail_source)
	var buttons := HBoxContainer.new()
	buttons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_theme_constant_override("separation", 6)
	_save_button = Button.new()
	_save_button.text = "Save changes"
	_save_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_button.disabled = true
	_save_button.pressed.connect(_on_save_pressed)
	buttons.add_child(_save_button)
	_update_button = Button.new()
	_update_button.text = "Update location"
	_update_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_update_button.disabled = true
	_update_button.pressed.connect(_on_update_location_pressed)
	buttons.add_child(_update_button)
	_delete_button = Button.new()
	_delete_button.text = "Delete"
	_delete_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_delete_button.disabled = true
	_delete_button.pressed.connect(_on_delete_pressed)
	buttons.add_child(_delete_button)
	detail.add_child(buttons)
	content.add_child(_make_section_header("Edit selected point", detail))
	content.add_child(detail)

	_result_label = Label.new()
	_result_label.add_theme_font_size_override("font_size", 11)
	_result_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result_label.text = "Ready — pick a viewport, enter a name, and capture."
	content.add_child(_result_label)

	_footer_label = Label.new()
	_footer_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer_label.text = ""
	_footer_label.add_theme_font_size_override("font_size", 10)
	content.add_child(_footer_label)

	# Selection styles (created once; reused across rebuilds)
	_style_normal = StyleBoxFlat.new()
	_style_normal.bg_color = Color(1, 1, 1, 0.05)
	_style_normal.set_corner_radius_all(4)
	_style_normal.content_margin_left = 6
	_style_normal.content_margin_right = 6
	_style_normal.content_margin_top = 4
	_style_normal.content_margin_bottom = 4
	_style_selected = StyleBoxFlat.new()
	_style_selected.bg_color = Color(0.35, 0.55, 0.85, 0.45)
	_style_selected.set_corner_radius_all(4)
	_style_selected.content_margin_left = 6
	_style_selected.content_margin_right = 6
	_style_selected.content_margin_top = 4
	_style_selected.content_margin_bottom = 4

	auto_select_for_scene(EditorInterface.get_edited_scene_root())
	refresh()

func set_status(text: String) -> void:
	if _status_label != null and is_instance_valid(_status_label):
		_status_label.text = text

## Auto-switches the viewport selector based on the open scene's type (Phase 5.6):
## - a 2D scene selects "2D View";
## - a 3D scene with the 2D view currently selected switches to "3D Viewport 0".
## Anything else leaves the selection unchanged (e.g. switching between two 3D scenes keeps the chosen slot).
## Called on scene change and once at ready — never from refresh(), so manual user picks are preserved.
func auto_select_for_scene(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	var target := _current_target()
	if root is CanvasItem:
		# 2D scene — always select the 2D view.
		if target != VIEWPORT_CAMERA.VIEWPORT_2D:
			_selector.selected = TARGETS.find(VIEWPORT_CAMERA.VIEWPORT_2D)
			_set_result("Auto-selected 2D View — this is a 2D scene.", false)
	elif root is Node3D:
		# 3D scene — only force the switch when the user has the 2D view selected.
		if target == VIEWPORT_CAMERA.VIEWPORT_2D:
			_selector.selected = TARGETS.find(0)
			_set_result("Auto-selected 3D Viewport 0 — this is a 3D scene (was on the 2D view).", false)

## Reloads points for the current scene + selected viewport and rebuilds the list.
## Called on ready, selector change, capture success, and scene change (via plugin).
func refresh() -> void:
	# Any pending delete confirmation is disarmed on every refresh.
	_pending_delete = false
	var target := _current_target()
	if _list_hint != null and is_instance_valid(_list_hint):
		if target == VIEWPORT_CAMERA.VIEWPORT_2D:
			_list_hint.text = "Showing 2D view points (single 2D view — no sharing applies)."
		else:
			_list_hint.text = "Shared across all 3D viewports — any point can be applied to the selected slot."
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not is_instance_valid(root) or root.scene_file_path == "":
		_points = []
		_selected_row = -1
		_rebuild_list()
		_footer_label.text = "(no scene open) — points are saved per scene once a scene is open."
		return
	var scene_path := root.scene_file_path
	var loaded := DATA_STORE.load_points(scene_path)
	if not loaded["ok"]:
		_points = []
		_selected_row = -1
		_rebuild_list()
		_footer_label.text = "Could not load points — %s" % str(loaded["error"])
		return
	var data := loaded["data"] as Dictionary
	# 3D targets share one list across all four slots; the 2D target shows only 2D points.
	var filtered := DATA_STORE.filter_points(data["points"], target)
	_points = filtered
	_selected_row = -1
	_rebuild_list()
	var file_path := DATA_STORE.file_path_for(scene_path)
	var footer := "%d point%s saved · %s" % [filtered.size(), "s" if filtered.size() != 1 else "", file_path]
	if loaded.has("warning"):
		footer += "\nWarning: " + str(loaded["warning"])
	_footer_label.text = footer

func _current_target() -> int:
	var idx := _selector.selected
	if idx < 0 or idx >= TARGETS.size():
		return 0
	return TARGETS[idx]

func _on_selector_changed(_index: int) -> void:
	var target := _current_target()
	if target == VIEWPORT_CAMERA.VIEWPORT_2D:
		_set_result("Targeting 2D View — captures global canvas transform (origin + rotation + scale).", false)
	else:
		_set_result("Targeting 3D Viewport %d — captures camera position + rotation." % target, false)
	refresh()

## Restyles the live (non-queued-for-deletion) rows. Rows are queued for deletion during refresh(),
## so the container temporarily holds both old and new rows — the running index must skip those.
func _restyle_rows(selected_index: int) -> void:
	var j := 0
	for child in _list_container.get_children():
		if child == null or not is_instance_valid(child):
			continue
		if child.is_queued_for_deletion():
			continue
		var row := child as PanelContainer
		if row == null:
			continue
		row.add_theme_stylebox_override("panel", _row_style(j, j == selected_index))
		j += 1

## Minimal flat stylebox for the colour swatch — no border/margins so the colour preview fills the control.
func _swatch_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.set_corner_radius_all(3)
	return s

## Validates a #RRGGBB hex string (uppercase or lowercase).
func _is_valid_color_hex(hex: String) -> bool:
	var h := hex.strip_edges().to_upper()
	if h.length() != 7 or not h.begins_with("#"):
		return false
	for c in h.substr(1):
		if c not in "0123456789ABCDEF":
			return false
	return true

## StyleBox for list row `index`: stored-colour background (with white border when selected),
## falling back to the normal/selected styles for uncoloured rows.
func _row_style(index: int, selected: bool) -> StyleBoxFlat:
	if index < 0 or index >= _points.size():
		return _style_selected if selected else _style_normal
	var stored := str(_points[index].get("color", "")).strip_edges().to_upper()
	if not _is_valid_color_hex(stored):
		return _style_selected if selected else _style_normal
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color.html(stored)
	bg.set_corner_radius_all(4)
	bg.content_margin_left = 6
	bg.content_margin_right = 6
	bg.content_margin_top = 4
	bg.content_margin_bottom = 4
	if selected:
		bg.set_border_width_all(2)
		bg.border_color = Color(1, 1, 1, 0.8)
	return bg

func _rebuild_list() -> void:
	for child in _list_container.get_children():
		child.queue_free()
	var empty := _points.is_empty()
	_empty_label.visible = empty
	_list_scroll.visible = not empty
	for i in range(_points.size()):
		var point: Dictionary = _points[i]
		var stored_color := str(point.get("color", "")).strip_edges().to_upper()
		var has_color := _is_valid_color_hex(stored_color)
		var row_color := Color(0.5, 0.5, 0.5, 1.0)
		if has_color:
			row_color = Color.html(stored_color)
		var text_color := Color(0.92, 0.92, 0.92)
		if has_color:
			var luminance := 0.2126 * row_color.r + 0.7152 * row_color.g + 0.0722 * row_color.b
			if luminance > 0.55:
				text_color = Color(0.12, 0.12, 0.12)
		var row := PanelContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		row.custom_minimum_size = Vector2(0, 40)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_stylebox_override("panel", _row_style(i, i == _selected_row))
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", 2)
		var l1 := Label.new()
		l1.text = str(point["name"])
		l1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(l1)
		var l_summary := Label.new()
		l_summary.text = _summary_line(point)
		l_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l_summary.add_theme_font_size_override("font_size", 10)
		v.add_child(l_summary)
		var note := str(point.get("note", "")).strip_edges()
		if note == "":
			note = "(no note)"
		else:
			var first_line := note.split("\n")[0]
			if first_line.length() > 80:
				first_line = first_line.substr(0, 77) + "..."
			note = first_line
		var l2 := Label.new()
		l2.text = note
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.add_theme_font_size_override("font_size", 10)
		v.add_child(l2)
		if has_color:
			l1.add_theme_color_override("font_color", text_color)
			l_summary.add_theme_color_override("font_color", text_color)
			l2.add_theme_color_override("font_color", text_color)
		var hbox := HBoxContainer.new()
		hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_theme_constant_override("separation", 6)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hbox.add_child(v)
		var row_index := i
		var move_col := VBoxContainer.new()
		move_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		move_col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		move_col.add_theme_constant_override("separation", 2)
		var up_btn := Button.new()
		up_btn.text = "\u25B2"
		up_btn.flat = true
		up_btn.custom_minimum_size = Vector2(24, 18)
		up_btn.disabled = (i == 0)
		up_btn.pressed.connect(func() -> void: _on_move_pressed(row_index, -1))
		move_col.add_child(up_btn)
		var down_btn := Button.new()
		down_btn.text = "\u25BC"
		down_btn.flat = true
		down_btn.custom_minimum_size = Vector2(24, 18)
		down_btn.disabled = (i == _points.size() - 1)
		down_btn.pressed.connect(func() -> void: _on_move_pressed(row_index, 1))
		move_col.add_child(down_btn)
		hbox.add_child(move_col)
		var swatch_col := VBoxContainer.new()
		swatch_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch_col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		swatch_col.add_theme_constant_override("separation", 2)
		var swatch := ColorPickerButton.new()
		swatch.flat = true
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		swatch.custom_minimum_size = Vector2(32, 32)
		swatch.add_theme_stylebox_override("normal", _swatch_style())
		swatch.edit_alpha = false
		swatch.edit_intensity = false
		swatch.set_pick_color(row_color)
		swatch.tooltip_text = "Change colour"
		swatch.popup_closed.connect(func() -> void: _on_swatch_closed(row_index, swatch))
		swatch_col.add_child(swatch)
		var clear_btn := Button.new()
		clear_btn.text = "\u2715"
		clear_btn.flat = true
		clear_btn.custom_minimum_size = Vector2(32, 18)
		clear_btn.visible = has_color
		clear_btn.tooltip_text = "Clear colour"
		clear_btn.pressed.connect(func() -> void: _on_clear_color_pressed(row_index))
		if has_color:
			# Keep the buttons readable on light row backgrounds — same treatment as the labels.
			for btn in [up_btn, down_btn, clear_btn]:
				btn.add_theme_color_override("font_color", text_color)
				btn.add_theme_color_override("font_color_disabled", text_color)
		swatch_col.add_child(clear_btn)
		hbox.add_child(swatch_col)
		row.add_child(hbox)
		row.gui_input.connect(func(event: InputEvent) -> void: _on_row_clicked(row_index, event))
		_list_container.add_child(row)
	_update_detail()

## Moves the point at `index` one position earlier (direction = -1) or later (direction = +1) in its view_type group.
## Selection follows the moved point by id so the edit area stays on it after the rebuild.
func _on_move_pressed(index: int, direction: int) -> void:
	if index < 0 or index >= _points.size():
		return
	var point: Dictionary = _points[index]
	var pid := str(point.get("id", ""))
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var result := DATA_STORE.move_point(scene_path, pid, direction)
	if not result["ok"]:
		_set_result("Move failed — " + str(result["error"]), true)
		return
	if not bool(result.get("moved", false)):
		_set_result(str(result.get("reason", "Already at the edge of the list.")), false)
		return
	var msg := "Moved '%s' %s." % [str(point["name"]), "up" if direction < 0 else "down"]
	if result.has("warning"):
		msg += " Warning: " + str(result["warning"])
	_set_result(msg, false)
	refresh()  # list rebuilds; selection cleared (consistent with other flows)
	_select_point_by_id(pid)

## Handles the colour swatch's picker closing: reads the chosen colour, saves it (or clears it), refreshes.
func _on_swatch_closed(index: int, swatch: ColorPickerButton) -> void:
	if index < 0 or index >= _points.size():
		return
	if swatch == null or not is_instance_valid(swatch):
		return
	var point: Dictionary = _points[index]
	var pid := str(point.get("id", ""))
	var color := swatch.get_pick_color()
	color.r = clampf(color.r, 0.0, 1.0)
	color.g = clampf(color.g, 0.0, 1.0)
	color.b = clampf(color.b, 0.0, 1.0)
	var hex := "#%02X%02X%02X" % [int(round(color.r * 255)), int(round(color.g * 255)), int(round(color.b * 255))]
	var current := str(point.get("color", "")).strip_edges().to_upper()
	if current == hex:
		return
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var result := DATA_STORE.set_point_color(scene_path, pid, hex)
	if not result["ok"]:
		_set_result("Colour change failed — " + str(result["error"]), true)
		return
	_set_result("Coloured '%s'." % str(point["name"]), false)
	refresh()
	_select_point_by_id(pid)

## Clears the colour from the point at `index`.
func _on_clear_color_pressed(index: int) -> void:
	if index < 0 or index >= _points.size():
		return
	var point: Dictionary = _points[index]
	var pid := str(point.get("id", ""))
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var result := DATA_STORE.set_point_color(scene_path, pid, "")
	if not result["ok"]:
		_set_result("Colour change failed — " + str(result["error"]), true)
		return
	_set_result("Cleared colour for '%s'." % str(point["name"]), false)
	refresh()
	_select_point_by_id(pid)

## Re-selects the point with id `pid` after a refresh and restyles rows + detail area.
func _select_point_by_id(pid: String) -> void:
	var found := -1
	for i in range(_points.size()):
		if str(_points[i].get("id", "")) == pid:
			found = i
			break
	if found < 0:
		return
	_selected_row = found
	_restyle_rows(found)
	_update_detail()
func _summary_line(point: Dictionary) -> String:
	if str(point.get("view_type", "")) == "2d":
		var t = point.get("transform_2d", {})
		var origin = t.get("origin", [0.0, 0.0])
		return "origin (%s, %s) · rot %s deg · scale %s" % [_fmt(float(origin[0])), _fmt(float(origin[1])), _fmt(float(t.get("rotation_deg", 0.0))), _fmt(float(t.get("scale", 1.0)))]
	var pos = point.get("position", [0.0, 0.0, 0.0])
	var rot = point.get("rotation_deg", [0.0, 0.0, 0.0])
	return "pos (%s, %s, %s) · rot (%s, %s, %s) deg" % [_fmt(float(pos[0])), _fmt(float(pos[1])), _fmt(float(pos[2])), _fmt(float(rot[0])), _fmt(float(rot[1])), _fmt(float(rot[2]))]

func _fmt(v: float) -> String:
	return "%.2f" % v

func _on_row_clicked(index: int, event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	_selected_row = index
	_restyle_rows(index)
	_update_detail()

func _update_detail() -> void:
	# Any selection change / rebuild disarms a pending delete confirmation.
	_pending_delete = false
	if _selected_row < 0 or _selected_row >= _points.size():
		_detail_name_edit.text = ""
		_detail_name_edit.editable = false
		_detail_summary.text = "No point selected"
		_detail_note_edit.text = ""
		_detail_note_edit.editable = false
		_detail_source.text = ""
		_save_button.disabled = true
		_update_button.disabled = true
		_apply_button.disabled = true
		_delete_button.disabled = true
		_delete_button.text = "Delete"
		return
	var point: Dictionary = _points[_selected_row]
	_detail_name_edit.text = str(point["name"])
	_detail_name_edit.editable = true
	_detail_summary.text = _summary_line(point)
	var note := str(point.get("note", "")).strip_edges()
	_detail_note_edit.text = note
	_detail_note_edit.editable = true
	_detail_source.text = _provenance_line(point)
	_save_button.disabled = false
	_update_button.disabled = false
	_apply_button.disabled = false
	_delete_button.disabled = false
	_delete_button.text = "Delete"

func _provenance_line(point: Dictionary) -> String:
	var view_type := str(point.get("view_type", ""))
	if view_type == "2d":
		return "Captured from: 2D View"
	var idx = point.get("viewport_index", null)
	if typeof(idx) != TYPE_INT and typeof(idx) != TYPE_FLOAT:
		return "Captured from: unknown viewport"
	var i := int(idx)
	if i >= 0 and i < VIEWPORT_CAMERA.NUM_3D_SLOTS:
		return "Captured from: 3D Viewport %d" % i
	return "Captured from: unknown viewport"


func _current_scene_path() -> String:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not is_instance_valid(root) or root.scene_file_path == "":
		return ""
	return root.scene_file_path

## Re-captures the current transform of the selected target viewport and overwrites the selected point's stored location (name/note kept).
## Provenance slot is updated to match the target used for the update.
func _on_update_location_pressed() -> void:
	if _selected_row < 0 or _selected_row >= _points.size():
		return
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var target := _current_target()
	var capture := VIEWPORT_CAMERA.read_transform(target)
	if not capture["ok"]:
		_set_result("Update failed — " + str(capture["reason"]), true)
		return
	var point: Dictionary = _points[_selected_row]
	var result := DATA_STORE.update_location(scene_path, str(point["id"]), capture)
	if not result["ok"]:
		_set_result("Update failed — " + str(result["error"]), true)
		return
	var label := "2D View" if target == VIEWPORT_CAMERA.VIEWPORT_2D else "3D Viewport %d" % target
	var msg := "Updated '%s' location from %s." % [str(result["point"]["name"]), label]
	if result.has("warning"):
		msg += " Warning: " + str(result["warning"])
	_set_result(msg, false)
	refresh()  # list rebuilds; selection cleared (consistent with capture/save flows)

func _on_save_pressed() -> void:
	if _selected_row < 0 or _selected_row >= _points.size():
		return
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var point: Dictionary = _points[_selected_row]
	var result := DATA_STORE.update_point(scene_path, str(point["id"]), _detail_name_edit.text, _detail_note_edit.text)
	if not result["ok"]:
		_set_result("Save failed — " + str(result["error"]), true)
		return
	var msg := "Updated '%s'." % str(result["point"]["name"])
	if result.has("warning"):
		msg += " Warning: " + str(result["warning"])
	_set_result(msg, false)
	refresh()  # list rebuilds; selection cleared (consistent with capture flow)

func _on_delete_pressed() -> void:
	if _selected_row < 0 or _selected_row >= _points.size():
		return
	var point: Dictionary = _points[_selected_row]
	if not _pending_delete:
		# First click arms the confirmation — second click deletes.
		_pending_delete = true
		_delete_button.text = "Confirm delete?"
		return
	var scene_path := _current_scene_path()
	if scene_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		_pending_delete = false
		_delete_button.text = "Delete"
		return
	var result := DATA_STORE.delete_point(scene_path, str(point["id"]))
	if not result["ok"]:
		_set_result("Delete failed — " + str(result["error"]), true)
		_pending_delete = false
		_delete_button.text = "Delete"
		return
	var msg := "Deleted '%s' (%d point%s remaining)." % [str(result["deleted"]["name"]), int(result["count"]), "s" if int(result["count"]) != 1 else ""]
	if result.has("warning"):
		msg += " Warning: " + str(result["warning"])
	_set_result(msg, false)
	refresh()  # list rebuilds; selection cleared (consistent with capture flow)

func _on_capture_pressed() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not is_instance_valid(root) or root.scene_file_path == "":
		_set_result("No scene open — cannot save points. Open a saved scene first.", true)
		return
	var scene_path := root.scene_file_path
	var target := _current_target()
	var capture := VIEWPORT_CAMERA.read_transform(target)
	if not capture["ok"]:
		_set_result("Capture failed — " + str(capture["reason"]), true)
		return
	var name := _name_edit.text
	var note := _note_edit.text
	if name.strip_edges() == "":
		_set_result("Enter a point name before capturing.", true)
		return
	var result := DATA_STORE.add_point(scene_path, capture, name, note)
	if not result["ok"]:
		_set_result("Save failed — " + str(result["error"]), true)
		return
	var msg := "Saved '%s' (%d point%s total for this scene)." % [str(result["point"]["name"]), int(result["count"]), "s" if int(result["count"]) != 1 else ""]
	if result.has("warning"):
		msg += " Warning: " + str(result["warning"])
	_set_result(msg, false)
	# Clear the form for the next capture; keep viewport selection.
	_name_edit.text = ""
	_note_edit.text = ""
	refresh()  # new point appears in the list immediately (F3)

func _on_apply_pressed() -> void:
	if _selected_row < 0 or _selected_row >= _points.size():
		return
	var target := _current_target()
	var point: Dictionary = _points[_selected_row]
	var result := VIEWPORT_CAMERA.apply_transform(target, point)
	if not result["ok"]:
		_set_result("Apply failed — " + str(result["reason"]), true)
		return
	var label := "2D View" if target == VIEWPORT_CAMERA.VIEWPORT_2D else "3D Viewport %d" % target
	_set_result("Applied '%s' to %s." % [str(point["name"]), label], false)

func _on_reset_pressed() -> void:
	var target := _current_target()
	var result := VIEWPORT_CAMERA.reset_to_zero(target)
	if not result["ok"]:
		_set_result("Reset failed — " + str(result["reason"]), true)
		return
	var label := "2D View" if target == VIEWPORT_CAMERA.VIEWPORT_2D else "3D Viewport %d" % target
	if target == VIEWPORT_CAMERA.VIEWPORT_2D:
		_set_result("Reset %s to default (origin 0,0 · rotation 0 · scale 1.0)." % label, false)
	else:
		_set_result("Reset %s to origin (position/rotation zeroed)." % label, false)

func _set_result(text: String, is_error: bool) -> void:
	if _result_label == null or not is_instance_valid(_result_label):
		return
	_result_label.text = text
	# Tint errors red-ish via theme override; keep it simple and readable in the editor.
	if is_error:
		_result_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	else:
		_result_label.remove_theme_color_override("font_color")
