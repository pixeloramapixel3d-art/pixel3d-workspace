extends Window
## Floating, resizable window hosting the workspace. Opened from Pixelorama's Window menu.

const Workspace = preload("res://src/Extensions/Pixel3D/UI/Workspace.gd")

var workspace: Control


func _init() -> void:
	title = "Pixel3D Workspace"
	size = Vector2i(1360, 840)
	min_size = Vector2i(1060, 660)
	visible = false
	exclusive = false
	transient = false
	wrap_controls = false


## Must be called before the window enters the tree.
func setup(api: Node) -> void:
	var th = api.get("theme") if api != null else null
	if th != null and th.has_method("get_theme"):
		var t = th.get_theme()
		if t is Theme:
			theme = t
	workspace = Workspace.new()
	workspace.api = api
	add_child(workspace)
	close_requested.connect(func() -> void:
		if workspace != null:
			workspace.request_close()
		else:
			hide())
	visibility_changed.connect(_on_visibility)


func _on_visibility() -> void:
	if workspace == null:
		return
	if visible:
		workspace.on_shown()
	else:
		workspace.on_hidden()


## Called by Pixelorama's menu when the item is clicked.
func menu_item_clicked() -> void:
	popup_centered(Vector2i(1360, 840))
	grab_focus()
