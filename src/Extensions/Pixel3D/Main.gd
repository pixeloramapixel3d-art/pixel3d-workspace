extends Node
## Pixel3D entry point. Adds a top-level "Pixel3D" menu to Pixelorama's menu bar,
## right before "View". The extension API can only add items to existing menus, so the
## bar is located in the scene tree; if that fails we fall back to the Window menu.

const WorkspaceWindow = preload("res://src/Extensions/Pixel3D/UI/WorkspaceWindow.gd")
const MENU_TITLE := "Pixel3D"

var api: Node
var window: Window
var menu_item_id := -1
var menu_type := 6  # MenuAPI WINDOW (fallback only)
var _top_popup: PopupMenu
var _top_button: MenuButton
var _tries := 0
var _fallback_used := false


func _enter_tree() -> void:
	api = get_node_or_null("/root/ExtensionsApi")
	if api == null:
		push_warning("Pixel3D: ExtensionsApi not found – is this running inside Pixelorama?")
		return
	window = WorkspaceWindow.new()
	window.setup(api)
	add_child(window)
	_install_menu()


func _install_menu() -> void:
	if not is_inside_tree():
		return
	if _insert_top_level():
		return
	_tries += 1
	if _tries < 4:
		get_tree().create_timer(0.4).timeout.connect(_install_menu)
	else:
		_install_fallback()


static func _is_view(name_: String, title: String) -> bool:
	var n := name_.to_lower()
	var t := title.to_lower()
	if t == "view" or n == "view" or n == "viewmenu" or n == "view_menu":
		return true
	return n.contains("view") and not n.contains("preview") and not n.contains("overview")


func _insert_top_level() -> bool:
	var root := get_tree().root
	# 1) MenuBar with PopupMenu children (Godot 4.2+ style)
	for node in root.find_children("*", "MenuBar", true, false):
		var bar := node as MenuBar
		if bar == null:
			continue
		var menu_idx := 0
		for i in bar.get_child_count():
			var c := bar.get_child(i)
			if c is PopupMenu:
				var title := bar.get_menu_title(menu_idx) if menu_idx < bar.get_menu_count() else ""
				if _is_view(str(c.name), title):
					_top_popup = PopupMenu.new()
					_top_popup.name = MENU_TITLE
					_top_popup.add_item("Open Workspace", 0)
					_top_popup.id_pressed.connect(_on_menu_id)
					bar.add_child(_top_popup)
					bar.move_child(_top_popup, i)
					return true
				menu_idx += 1
	# 2) a row of MenuButtons
	for node in root.find_children("*", "MenuButton", true, false):
		var mb := node as MenuButton
		if mb == null or mb.get_parent() == null or mb.get_parent() is MenuBar:
			continue
		if _is_view(str(mb.name), mb.text):
			var nb := MenuButton.new()
			nb.name = MENU_TITLE
			nb.text = MENU_TITLE
			nb.flat = mb.flat
			nb.switch_on_hover = mb.switch_on_hover
			nb.theme_type_variation = mb.theme_type_variation
			nb.size_flags_horizontal = mb.size_flags_horizontal
			nb.get_popup().add_item("Open Workspace", 0)
			nb.get_popup().id_pressed.connect(_on_menu_id)
			mb.get_parent().add_child(nb)
			mb.get_parent().move_child(nb, mb.get_index())
			_top_button = nb
			return true
	return false


func _install_fallback() -> void:
	var menu = api.get("menu")
	if menu == null:
		return
	var scr: Script = menu.get_script()
	if scr != null:
		menu_type = int(scr.get_script_constant_map().get("WINDOW", 6))
	menu_item_id = menu.add_menu_item(menu_type, "Pixel3D Workspace", window)
	_fallback_used = true
	push_warning("Pixel3D: top-level menu not found, added to the Window menu instead.")


func _on_menu_id(_id: int) -> void:
	if window != null:
		window.menu_item_clicked()


func _exit_tree() -> void:
	if _top_popup != null and is_instance_valid(_top_popup):
		_top_popup.queue_free()
	if _top_button != null and is_instance_valid(_top_button):
		_top_button.queue_free()
	if api != null and _fallback_used:
		var menu = api.get("menu")
		if menu != null and menu_item_id != -1:
			menu.remove_menu_item(menu_type, menu_item_id)
	if window != null:
		window.queue_free()
