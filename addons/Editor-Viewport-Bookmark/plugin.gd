@tool
extends EditorPlugin

const DOCK_TITLE := "Editor Viewport Bookmark"

var _dock: EditorDock = null
var _panel: VBoxContainer = null

func _enter_tree() -> void:
	var dock := EditorDock.new()
	dock.title = DOCK_TITLE
	dock.default_slot = EditorDock.DOCK_SLOT_LEFT_UL
	dock.available_layouts = EditorDock.DOCK_LAYOUT_VERTICAL | EditorDock.DOCK_LAYOUT_FLOATING

	_panel = preload("res://addons/Editor-Viewport-Bookmark/panel.gd").new()
	dock.add_child(_panel)
	add_dock(dock)
	_dock = dock

	scene_changed.connect(_on_scene_changed)
	_refresh_status()

func _exit_tree() -> void:
	if scene_changed.is_connected(_on_scene_changed):
		scene_changed.disconnect(_on_scene_changed)
	if _dock != null and is_instance_valid(_dock):
		remove_dock(_dock)
		_dock.queue_free()
	_dock = null
	_panel = null

func _on_scene_changed(root: Node) -> void:
	if _panel != null and is_instance_valid(_panel):
		# Auto-switch the viewport selector to match the new scene's type (Phase 5.6) before refreshing.
		_panel.auto_select_for_scene(root)
	_refresh_status()
	if _panel != null and is_instance_valid(_panel):
		_panel.refresh()

func _refresh_status() -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var root := EditorInterface.get_edited_scene_root()
	var scene_path := "(no scene open)"
	if root != null and root.scene_file_path != "":
		scene_path = root.scene_file_path
	_panel.set_status("Scene: %s" % scene_path)
