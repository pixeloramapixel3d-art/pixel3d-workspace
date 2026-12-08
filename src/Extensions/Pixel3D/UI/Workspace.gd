extends Control
## The whole Pixel3D workspace: toolbar, parts list, 3D view, pixel preview,
## inspector / style / camera / output tabs, and the Pixelorama hand-off.

const ModelScene = preload("res://src/Extensions/Pixel3D/Core/ModelScene.gd")
const MeshBuilder = preload("res://src/Extensions/Pixel3D/Core/MeshBuilder.gd")
const Pipeline = preload("res://src/Extensions/Pixel3D/Core/Pipeline.gd")
const History = preload("res://src/Extensions/Pixel3D/Core/History.gd")
const PaletteBridge = preload("res://src/Extensions/Pixel3D/Core/PaletteBridge.gd")
const PixeloramaLink = preload("res://src/Extensions/Pixel3D/Core/PixeloramaLink.gd")
const MeshIO = preload("res://src/Extensions/Pixel3D/Core/MeshIO.gd")
const TextureLib = preload("res://src/Extensions/Pixel3D/Core/TextureLib.gd")
const AnimPresets = preload("res://src/Extensions/Pixel3D/Core/AnimPresets.gd")
const EditView = preload("res://src/Extensions/Pixel3D/UI/EditView.gd")
const PreviewRect = preload("res://src/Extensions/Pixel3D/UI/PreviewRect.gd")

const RES_LIST := [16, 24, 32, 48, 64, 96, 128, 192, 256]
const GRID_LIST := [0.125, 0.25, 0.5, 1.0, 2.0]
const ROT_LIST := [5.0, 15.0, 22.5, 30.0, 45.0, 90.0]
const CAM_PRESETS := [["Isometric (35.3°)", 45.0, 35.264], ["Pixel 2:1 (26.6°)", 45.0, 26.565],
	["Dimetric (30°)", 45.0, 30.0], ["3/4 view (25°)", 30.0, 25.0], ["Front", 0.0, 0.0],
	["Side", 90.0, 0.0], ["Top-down", 0.0, 89.0]]
const AUTOSAVE_PATH := "user://pixel3d_autosave.json"

var api: Node
var scene
var edit_view            ## the perspective view (toolbar view presets act on it)
var views := {}          ## kind -> EditView ("persp", "top", "front", "right")
var _active_view
var _views_grid: GridContainer
var _quad_check: CheckBox
var _live_check: CheckBox
var _live_timer: Timer
var preview
var history
var palette_bridge
var link
var palette := PackedColorArray()

var _busy := false
var _dirty := false
var _stale := false
var _updating_ui := false
var _from_ui := false
var _last_image: Image
var _last_color := Color("#4f8fba")
var _auto_apply := false

var _bound := {}
var _tool_buttons: Array = []
var _parts_list: ItemList
var _info: Label
var _status: Label
var _undo_btn: Button
var _redo_btn: Button
var _snap_check: CheckBox
var _grid_opt: OptionButton
var _rot_opt: OptionButton
var _ortho_check: CheckBox
var _tabs: TabContainer
var _part_box: VBoxContainer
var _p_name: LineEdit
var _p_shape: Label
var _p_pos: Array = []
var _p_rot: Array = []
var _p_size: Array = []
var _p_seg: SpinBox
var _p_rings: SpinBox
var _p_smooth: CheckBox
var _p_visible: CheckBox
var _p_flip: CheckBox
var _tex_opt: OptionButton
var _tex_scale: SpinBox
var _tex_off_x: SpinBox
var _tex_off_y: SpinBox
var _nmap_strength: SpinBox
var _tex_info: Label
var _anim_preset: OptionButton
var _anim_amp: SpinBox
var _anim_sel_only: CheckBox
var _anim_hint: Label
var _anim_frames: SpinBox
var _anim_fps: SpinBox
var _anim_scrub: HSlider
var _anim_play: Button
var _anim_timer: Timer
var _anim_playing := false
var _anim_i := 0
var _clip_opt: OptionButton
var _clip_label: Label
var _clip_src := {}
var _clip_part_ids: Array = []
var _layer_mode: OptionButton
var _merged_check: CheckBox
var _pass_normals: CheckBox
var _pass_depth: CheckBox
var _pass_flat: CheckBox
var _pass_outline: CheckBox
var _look_opt: OptionButton
var _light_preset: OptionButton
var _current_path := ""
var _doc_dirty := false
var _unsaved_dialog: ConfirmationDialog
var _pending_action := Callable()
var _after_save := Callable()
var _lib_opt: OptionButton
var _rename_dialog: ConfirmationDialog
var _rename_edit: LineEdit
var _face_check: CheckBox
var _face_single_check: CheckBox
var _ext_dist: SpinBox
var _inset_amt: SpinBox
var _anim_dirs: OptionButton
var _anim_sheet_normals: CheckBox
var _pending_sheet := {}
var _keep_others: CheckBox
var _mesh_info: Label
var _exp_scale: SpinBox
var _zup_check: CheckBox
var _p_color: ColorPickerButton
var _swatches: GridContainer
var _pal_label: Label
var _cam_preset: OptionButton
var _fit_opt: OptionButton
var _turn_n: SpinBox
var _sheet_cols: SpinBox
var _layer_name: LineEdit
var _file_dialog: FileDialog
var _file_kind := ""
var _pending_images: Array = []
var _autosave_timer: Timer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	palette_bridge = PaletteBridge.new(api)
	link = PixeloramaLink.new(api, get_tree())
	palette = palette_bridge.get_palette()
	scene = ModelScene.new()
	add_child(scene)
	history = History.new()
	_build_ui()
	scene.structure_changed.connect(_refresh_parts_list)
	scene.selection_changed.connect(_on_selection_changed)
	scene.changed.connect(_on_scene_changed)
	scene.face_selection_changed.connect(_refresh_mesh_info)
	_connect_pixelorama_signals()
	if not _load_autosave():
		_build_starter_model()
	history.reset(_state())
	_doc_dirty = false
	_update_title()
	_refresh_all_ui()
	_update_undo_buttons()
	for v in views.values():
		v.focus_selection()
	_autosave_timer = Timer.new()
	_autosave_timer.one_shot = true
	_autosave_timer.wait_time = 1.2
	_autosave_timer.timeout.connect(_autosave)
	add_child(_autosave_timer)
	_live_timer = Timer.new()
	_live_timer.one_shot = true
	_live_timer.wait_time = 0.45
	_live_timer.timeout.connect(_live_push)
	add_child(_live_timer)
	_request_refresh()


func on_shown() -> void:
	palette = palette_bridge.get_palette()
	_rebuild_swatches()
	# wait one frame so the Control tree knows its window is visible
	await get_tree().process_frame
	_request_refresh()


func on_hidden() -> void:
	_stop_anim()


func _window_visible() -> bool:
	var w := get_window()
	return w != null and w.visible


# ============================================================ UI helpers

func _row(parent: Control, label_text := "") -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 4)
	parent.add_child(r)
	if label_text != "":
		var l := Label.new()
		l.text = label_text
		l.custom_minimum_size.x = 70
		r.add_child(l)
	return r


func _btn(parent: Control, text: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _spin(parent: Control, label_text: String, mn: float, mx: float, step: float, val: float,
		cb: Callable) -> SpinBox:
	var r := _row(parent, label_text)
	var s := SpinBox.new()
	s.min_value = mn
	s.max_value = mx
	s.step = step
	s.value = val
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(cb)
	r.add_child(s)
	return s


func _vec3(parent: Control, label_text: String, mn: float, mx: float, step: float, cb: Callable) -> Array:
	var r := _row(parent, label_text)
	var out: Array = []
	for i in 3:
		var s := SpinBox.new()
		s.min_value = mn
		s.max_value = mx
		s.step = step
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.custom_minimum_size.x = 62
		s.value_changed.connect(func(v: float) -> void: cb.call(i, v))
		r.add_child(s)
		out.append(s)
	return out


func _option(parent: Control, label_text: String, items: Array, cb: Callable) -> OptionButton:
	var r := _row(parent, label_text)
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(cb)
	r.add_child(o)
	return o


func _check(parent: Control, text: String, val: bool, cb: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = val
	c.toggled.connect(cb)
	parent.add_child(c)
	return c


func _section(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(0.6, 0.75, 1.0))
	parent.add_child(l)


func _tab_box(name_: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = name_
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(sc)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 4)
	sc.add_child(vb)
	return vb


# ---- style bindings (control <-> scene.style[key])

func _bind_spin(parent: Control, label_text: String, key: String, mn: float, mx: float, step: float) -> SpinBox:
	var s := _spin(parent, label_text, mn, mx, step, float(scene.style[key]), func(v: float) -> void: _set_style(key, v))
	_bound[key] = s
	return s


func _bind_check(parent: Control, text: String, key: String) -> CheckBox:
	var c := _check(parent, text, bool(scene.style[key]), func(v: bool) -> void: _set_style(key, v))
	_bound[key] = c
	return c


func _bind_option(parent: Control, label_text: String, key: String, items: Array) -> OptionButton:
	var o := _option(parent, label_text, items, func(i: int) -> void: _set_style(key, i))
	_bound[key] = o
	return o


func _set_style(key: String, v) -> void:
	if _updating_ui:
		return
	if scene.style[key] is int:
		v = int(v)
	_from_ui = true
	scene.set_style(key, v)
	_from_ui = false
	_commit("style_" + key)
	_refresh_info()


func _bind_color(parent: Control, label_text: String, key: String) -> ColorPickerButton:
	var r := _row(parent, label_text)
	var cb := ColorPickerButton.new()
	cb.custom_minimum_size = Vector2(60, 26)
	cb.edit_alpha = false
	cb.color = scene.style[key]
	cb.color_changed.connect(func(c: Color) -> void: _set_style(key, c))
	r.add_child(cb)
	var reset := Button.new()
	reset.text = "Reset"
	reset.pressed.connect(func() -> void:
		cb.color = Color.WHITE
		_set_style(key, Color.WHITE))
	r.add_child(reset)
	_bound[key] = cb
	return cb


func _set_light_pos(axis: int, v: float) -> void:
	if _updating_ui:
		return
	var t: Vector3 = scene.style.light_pos
	t[axis] = v
	_from_ui = true
	scene.set_style("light_pos", t)
	_from_ui = false
	_commit("style_light_pos")


func _apply_light_preset(i: int) -> void:
	if i <= 0:
		return
	var presets := [[0.0, 0.0], [-40.0, 45.0], [40.0, 45.0], [0.0, 30.0], [160.0, 35.0], [0.0, 85.0], [-80.0, 15.0]]
	scene.style["light_az"] = presets[i][0]
	scene.set_style("light_el", presets[i][1])
	_refresh_style_ui()
	_commit("light_preset")


func _set_target(axis: int, v: float) -> void:
	if _updating_ui:
		return
	var t: Vector3 = scene.style.target
	t[axis] = v
	_from_ui = true
	scene.set_style("target", t)
	_from_ui = false
	_commit("style_target")


# ============================================================ build UI

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.13, 0.14, 0.18)
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 4)
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)
	_build_topbar(root)
	var main := HBoxContainer.new()
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 6)
	root.add_child(main)
	_build_left(main)
	_views_grid = GridContainer.new()
	_views_grid.columns = 1
	_views_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_views_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_views_grid.add_theme_constant_override("h_separation", 3)
	_views_grid.add_theme_constant_override("v_separation", 3)
	main.add_child(_views_grid)
	for k in ["top", "persp", "front", "right"]:
		var v := EditView.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.size_flags_vertical = Control.SIZE_EXPAND_FILL
		v.custom_minimum_size = Vector2(200, 150)
		_views_grid.add_child(v)
		v.setup(scene, k)
		v.committed.connect(func(key: String) -> void:
			if key == "light":
				_refresh_style_ui()
			_commit(key))
		v.view_changed.connect(_on_view_changed)
		v.activated.connect(_on_view_activated)
		views[k] = v
	edit_view = views["persp"]
	_active_view = edit_view
	edit_view.active = true
	_set_quad(false)
	_build_right(main)
	_status = Label.new()
	_status.text = "Orbit: MMB / RMB / Alt+LMB drag  •  Pan: Shift+MMB  •  Zoom: wheel  •  Drag a part to move it (Shift = vertical)  •  Q W E R = tools"
	_status.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	root.add_child(_status)
	_unsaved_dialog = ConfirmationDialog.new()
	_unsaved_dialog.title = "Unsaved changes"
	_unsaved_dialog.ok_button_text = "Save"
	_unsaved_dialog.cancel_button_text = "Cancel"
	_unsaved_dialog.add_button("Don't save", false, "discard")
	_unsaved_dialog.confirmed.connect(_on_unsaved_save)
	_unsaved_dialog.custom_action.connect(func(action: StringName) -> void:
		if action == "discard":
			_unsaved_dialog.hide()
			_run_pending())
	add_child(_unsaved_dialog)
	_rename_dialog = ConfirmationDialog.new()
	_rename_dialog.title = "Rename object"
	_rename_dialog.ok_button_text = "Rename"
	_rename_edit = LineEdit.new()
	_rename_edit.custom_minimum_size = Vector2(300, 0)
	_rename_edit.text_submitted.connect(func(_t: String) -> void:
		_do_rename()
		_rename_dialog.hide())
	_rename_dialog.add_child(_rename_edit)
	_rename_dialog.confirmed.connect(_do_rename)
	add_child(_rename_dialog)
	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


func _build_topbar(parent: Control) -> void:
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override("h_separation", 4)
	bar.add_theme_constant_override("v_separation", 2)
	parent.add_child(bar)
	_btn(bar, "New", _new_clicked, "Start an empty model (Ctrl+N)")
	_btn(bar, "Open…", func() -> void: _guard(func() -> void: _open_dialog("open_model")), "Open a .pixel3d model or any 3D file (OBJ, GLB, glTF, FBX, VOX) (Ctrl+O)")
	_btn(bar, "Import…", func() -> void: _open_dialog("import_mesh"), "Add a 3D file (OBJ, GLB, glTF, FBX, MagicaVoxel .vox) to the scene")
	_btn(bar, "Save", _save, "Save the model (Ctrl+S)")
	_btn(bar, "Save As…", _save_as, "Save under a new name (Ctrl+Shift+S)")
	_undo_btn = _btn(bar, "Undo", _undo, "Ctrl+Z")
	_redo_btn = _btn(bar, "Redo", _redo, "Ctrl+Shift+Z / Ctrl+Y")
	bar.add_child(VSeparator.new())
	var group := ButtonGroup.new()
	var names := ["Select (Q)", "Move (W)", "Rotate (E)", "Scale (R)"]
	for i in 4:
		var b := Button.new()
		b.text = names[i]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = (i == 1)
		b.pressed.connect(func() -> void: _set_tool(i))
		bar.add_child(b)
		_tool_buttons.append(b)
	bar.add_child(VSeparator.new())
	_snap_check = CheckBox.new()
	_snap_check.text = "Snap"
	_snap_check.button_pressed = true
	_snap_check.toggled.connect(func(v: bool) -> void: _set_style("snap", v))
	bar.add_child(_snap_check)
	_bound["snap"] = _snap_check
	var gl := Label.new()
	gl.text = "Grid"
	bar.add_child(gl)
	_grid_opt = OptionButton.new()
	for g in GRID_LIST:
		_grid_opt.add_item(str(g))
	_grid_opt.item_selected.connect(func(i: int) -> void: _set_style("grid_step", GRID_LIST[i]))
	bar.add_child(_grid_opt)
	var rl := Label.new()
	rl.text = "Rot°"
	bar.add_child(rl)
	_rot_opt = OptionButton.new()
	for r in ROT_LIST:
		_rot_opt.add_item(str(r))
	_rot_opt.item_selected.connect(func(i: int) -> void: _set_style("rot_step", ROT_LIST[i]))
	bar.add_child(_rot_opt)
	bar.add_child(VSeparator.new())
	_quad_check = CheckBox.new()
	_quad_check.text = "4 views"
	_quad_check.tooltip_text = "Show Top / Perspective / Front / Right at once (V)"
	_quad_check.toggled.connect(_set_quad)
	bar.add_child(_quad_check)
	_ortho_check = CheckBox.new()
	_ortho_check.text = "Ortho"
	_ortho_check.toggled.connect(func(v: bool) -> void: edit_view.set_ortho(v))
	bar.add_child(_ortho_check)
	for v in [["Front", "front"], ["Right", "right"], ["Top", "top"], ["Iso", "iso"], ["Render cam", "render"]]:
		var key: String = v[1]
		_btn(bar, v[0], func() -> void: edit_view.view_preset(key))
	_btn(bar, "Focus (F)", func() -> void: _active_view.focus_selection())
	var fr := CheckBox.new()
	fr.text = "Frame"
	fr.tooltip_text = "Show the render camera frame"
	fr.button_pressed = true
	fr.toggled.connect(func(v: bool) -> void:
		edit_view.show_frame = v
		edit_view.overlay.queue_redraw())
	bar.add_child(fr)
	bar.add_child(VSeparator.new())
	var send := _btn(bar, "→ Pixelorama", _send_main,
		"Render and put the result on a Pixelorama layer (updates the same layer next time)")
	send.add_theme_color_override("font_color", Color(0.6, 1.0, 0.7))
	_live_check = CheckBox.new()
	_live_check.text = "Live"
	_live_check.tooltip_text = "Keep the Pixelorama layer updated automatically while you model"
	_live_check.toggled.connect(func(v: bool) -> void:
		if v:
			_live_timer.start())
	bar.add_child(_live_check)


func _build_left(parent: Control) -> void:
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 170
	left.add_theme_constant_override("separation", 4)
	parent.add_child(left)
	_section(left, "Add part")
	var grid := GridContainer.new()
	grid.columns = 2
	left.add_child(grid)
	for s in MeshBuilder.SHAPES:
		var shape: String = s
		var b := _btn(grid, MeshBuilder.SHAPE_NAMES[s], func() -> void: _add_part(shape))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_section(left, "Selected")
	var r1 := HBoxContainer.new()
	left.add_child(r1)
	_btn(r1, "Duplicate", _duplicate, "Ctrl+D").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r1, "Delete", _delete, "Del").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r2 := HBoxContainer.new()
	left.add_child(r2)
	for a in 3:
		var ax: int = a
		var b := _btn(r2, "Mirror " + ["X", "Y", "Z"][a], func() -> void: _mirror(ax), "Mirror copy across the world plane")
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r3 := HBoxContainer.new()
	left.add_child(r3)
	_btn(r3, "Merge", _merge, "Join the selected parts into one mesh (Shift/Ctrl+click to multi-select)").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r3, "To mesh", _convert_selected, "Convert primitives to an editable triangle mesh").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r4 := HBoxContainer.new()
	left.add_child(r4)
	_btn(r4, "Add", func() -> void: _boolean("add"), "Boolean union: fuse the selected parts into the LAST selected one").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r4, "Subtract", func() -> void: _boolean("subtract"), "Boolean: cut the other selected parts out of the LAST selected one").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lib_opt = OptionButton.new()
	_lib_opt.add_item("Add from library…")
	for n in LIBRARY:
		_lib_opt.add_item(n)
	_lib_opt.item_selected.connect(func(i: int) -> void:
		_add_library(i)
		_lib_opt.select(0))
	left.add_child(_lib_opt)
	_btn(left, "Rename (F2)", _ask_rename, "Rename the selected object. Double-click an entry in the list works too.")
	_section(left, "Parts (Shift/Ctrl = multi)")
	_parts_list = ItemList.new()
	_parts_list.select_mode = ItemList.SELECT_MULTI
	_parts_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_parts_list.multi_selected.connect(_on_list_multi)
	_parts_list.item_activated.connect(func(_i: int) -> void: _ask_rename())
	left.add_child(_parts_list)


func _build_right(parent: Control) -> void:
	var right := VBoxContainer.new()
	right.custom_minimum_size.x = 390
	right.add_theme_constant_override("separation", 4)
	parent.add_child(right)
	preview = PreviewRect.new()
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.custom_minimum_size = Vector2(300, 270)
	right.add_child(preview)
	_info = Label.new()
	_info.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	right.add_child(_info)
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_tabs)
	_build_part_tab()
	_build_mesh_tab()
	_build_texture_tab()
	_build_anim_tab()
	_build_style_tab()
	_build_camera_tab()
	_build_output_tab()


func _build_part_tab() -> void:
	var box := _tab_box("Part")
	_part_box = box
	var nr := _row(box, "Name")
	_p_name = LineEdit.new()
	_p_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_p_name.text_submitted.connect(_on_name)
	_p_name.focus_exited.connect(func() -> void: _on_name(_p_name.text))
	nr.add_child(_p_name)
	_p_shape = Label.new()
	box.add_child(_p_shape)
	_p_pos = _vec3(box, "Position", -500, 500, 0.125, func(i: int, v: float) -> void: _part_vec("position", i, v))
	_p_rot = _vec3(box, "Rotation°", -360, 360, 1.0, func(i: int, v: float) -> void: _part_vec("rotation_deg", i, v))
	_p_size = _vec3(box, "Size", 0.05, 200, 0.125, func(i: int, v: float) -> void: _part_vec("size", i, v))
	_p_seg = _spin(box, "Segments", 3, 24, 1, 8, func(v: float) -> void: _part_int("segments", int(v)))
	_p_rings = _spin(box, "Rings", 2, 16, 1, 4, func(v: float) -> void: _part_int("rings", int(v)))
	_p_smooth = _check(box, "Smooth normals (curved)", false, func(v: bool) -> void: _part_bool("smooth", v, true))
	_p_visible = _check(box, "Visible", true, func(v: bool) -> void: _part_bool("visible", v, false))
	_p_flip = _check(box, "Flip normals (meshes)", false, func(v: bool) -> void: _part_bool("flip", v, true))
	var cr := _row(box, "Colour")
	_p_color = ColorPickerButton.new()
	_p_color.custom_minimum_size = Vector2(60, 26)
	_p_color.edit_alpha = false
	_p_color.color_changed.connect(func(c: Color) -> void: _apply_color(c, "part_color"))
	cr.add_child(_p_color)
	_btn(cr, "Use Pixelorama colour", _use_pxo_color).tooltip_text = "Apply Pixelorama's current left-click colour"
	_check(box, "Auto-apply Pixelorama colour", false, func(v: bool) -> void: _auto_apply = v)
	_pal_label = Label.new()
	box.add_child(_pal_label)
	var sc := ScrollContainer.new()
	sc.custom_minimum_size.y = 110
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(sc)
	_swatches = GridContainer.new()
	_swatches.columns = 12
	_swatches.add_theme_constant_override("h_separation", 2)
	_swatches.add_theme_constant_override("v_separation", 2)
	sc.add_child(_swatches)
	_rebuild_swatches()


func _build_mesh_tab() -> void:
	var box := _tab_box("Mesh")
	_section(box, "Face editing")
	_face_check = _check(box, "Face mode (click faces in any view)", false, _on_face_mode)
	_face_single_check = _check(box, "Single triangle (not the whole flat face)", false,
		func(v: bool) -> void: scene.face_single = v)
	_ext_dist = _spin(box, "Distance", 0.0, 50.0, 0.25, 1.0, func(_v: float) -> void: pass)
	var r := HBoxContainer.new()
	box.add_child(r)
	_btn(r, "Extrude  +", func() -> void: _extrude(1.0), "Push the picked face straight out (the face keeps its size)").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r, "Intrude  −", func() -> void: _extrude(-1.0), "Push the picked face straight into the part").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inset_amt = _spin(box, "Inset width", 0.05, 20.0, 0.05, 0.25, func(_v: float) -> void: pass)
	_btn(box, "Inset", _inset, "Pulls the picked face's border inward by the Inset width (a frame), ready to extrude")
	_btn(box, "Paint picked faces with the Part colour", _paint_faces)
	_section(box, "Add / subtract parts (boolean)")
	var bl := Label.new()
	bl.text = "Select 2+ parts. The LAST one you select is the base."
	bl.add_theme_color_override("font_color", Color(0.6, 0.65, 0.75))
	box.add_child(bl)
	var rb := HBoxContainer.new()
	box.add_child(rb)
	_btn(rb, "Add (union)", func() -> void: _boolean("add"), "Fuse the other selected parts into the base").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(rb, "Subtract", func() -> void: _boolean("subtract"), "Cut the other selected parts out of the base").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(rb, "Intersect", func() -> void: _boolean("intersect"), "Keep only the volume shared with the base").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_keep_others = _check(box, "Keep the other parts (don't consume them)", false, func(_v: bool) -> void: pass)
	_section(box, "Whole parts")
	var r2 := HBoxContainer.new()
	box.add_child(r2)
	_btn(r2, "Convert to mesh", _convert_selected).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r2, "Merge selected", _merge).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mesh_info = Label.new()
	_mesh_info.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	box.add_child(_mesh_info)
	var hint := Label.new()
	hint.text = "Primitives convert to a mesh automatically when you extrude\nor paint a face. Extrude again from the new end face to\nbuild up shapes; Intrude pushes a face into the part.\nSubtract is how you cut holes (cutter = last-but-base)."
	hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.75))
	box.add_child(hint)
	_section(box, "Import options")
	_zup_check = _check(box, "OBJ files are Z-up (swap to Y-up)", false, func(_v: bool) -> void: pass)


func _build_style_tab() -> void:
	var box := _tab_box("Style")
	_section(box, "Look presets")
	var lk: Array = ["Custom"]
	lk.append_array(LOOKS.keys())
	_look_opt = _option(box, "Look", lk, _apply_look)
	var lr := HBoxContainer.new()
	box.add_child(lr)
	_btn(lr, "Save look…", func() -> void: _open_dialog("save_look")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(lr, "Load look…", func() -> void: _open_dialog("load_look")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_section(box, "Shading (palette ramp per part)")
	_bind_spin(box, "Bands", "bands", 2, 6, 1)
	_bind_spin(box, "Hue shift", "hue_shift", 0, 1, 0.05)
	_bind_spin(box, "Contrast", "contrast", 0.3, 2.5, 0.05)
	_section(box, "Dithering (light and shadow separately)")
	_bind_spin(box, "Dither light", "dither_light", 0, 1, 0.05).tooltip_text = "Ordered dither on the transitions toward the highlights"
	_bind_spin(box, "Dither shadow", "dither_shadow", 0, 1, 0.05).tooltip_text = "Ordered dither on the transitions toward the shadows"
	_section(box, "Light source")
	_bind_option(box, "Type", "light_type", ["Directional (sun)", "Point light"])
	_bind_check(box, "Follows the camera", "light_follow")
	_bind_check(box, "Show the light in the views (drag it)", "show_light")
	_light_preset = _option(box, "Direction", ["Custom", "Top-left", "Top-right", "Front", "Back (rim)", "Top-down", "Low side"], _apply_light_preset)
	_bind_spin(box, "Azimuth°", "light_az", -180, 180, 1)
	_bind_spin(box, "Elevation°", "light_el", -90, 90, 1)
	var lp: Array = _vec3(box, "Position", -60, 60, 0.5, _set_light_pos)
	_bound["light_pos"] = lp
	_bind_spin(box, "Range", "light_range", 1, 80, 1)
	_bind_spin(box, "Balance", "light_bias", -0.5, 0.5, 0.05).tooltip_text = "Shifts the whole image toward light (+) or shadow (-)"
	_bind_color(box, "Light colour", "light_color")
	_bind_color(box, "Shadow colour", "shadow_color")
	_section(box, "Outline")
	_bind_option(box, "Outer", "outline", ["None", "Outside the silhouette", "Inside the silhouette"])
	var cr := _row(box, "Colour")
	var oc := ColorPickerButton.new()
	oc.custom_minimum_size = Vector2(60, 26)
	oc.edit_alpha = false
	oc.color = scene.style.outline_color
	oc.color_changed.connect(func(c: Color) -> void: _set_style("outline_color", c))
	cr.add_child(oc)
	_bound["outline_color"] = oc
	_bind_check(box, "Selective outline (part's dark shade)", "outline_part_shade")
	_bind_option(box, "Inner", "inner", ["None", "Depth edges", "Between all parts"])
	_bind_spin(box, "Depth thr.", "depth_thr", 0.05, 5, 0.05)
	_section(box, "Colours")
	_bind_check(box, "Snap to the Pixelorama palette", "palette_snap")
	_btn(box, "Reload Pixelorama palette", func() -> void:
		palette = palette_bridge.get_palette()
		_rebuild_swatches()
		_request_refresh())


func _build_camera_tab() -> void:
	var box := _tab_box("Camera")
	_section(box, "Render camera (orthographic)")
	var ro := _option(box, "Resolution", RES_LIST, func(i: int) -> void: _set_style("res", RES_LIST[i]))
	_bound["res"] = ro
	_bind_spin(box, "Pixels/unit", "ppu", 1, 64, 0.5)
	_cam_preset = _option(box, "Preset", CAM_PRESETS.map(func(p: Array) -> String: return p[0]),
		func(i: int) -> void:
			_from_ui = true
			scene.set_style("cam_az", CAM_PRESETS[i][1])
			scene.set_style("cam_el", CAM_PRESETS[i][2])
			_from_ui = false
			_commit("cam_preset")
			_refresh_style_ui())
	_bind_spin(box, "Azimuth°", "cam_az", -360, 360, 5)
	_bind_spin(box, "Elevation°", "cam_el", -89, 89, 1)
	var t: Array = _vec3(box, "Target", -100, 100, 0.125, _set_target)
	_bound["target"] = t
	_btn(box, "Fit camera to model", _fit_camera, "Centres the render camera on the model and chooses a pixels/unit that fits it")
	_section(box, "Reference")
	var rr := HBoxContainer.new()
	box.add_child(rr)
	_btn(rr, "From current cel", _reference_from_cel, "Show the current Pixelorama cel as a blueprint plane")
	_btn(rr, "Clear", func() -> void: scene.set_reference(null, 1.0))
	_check(box, "Show grid", true, func(v: bool) -> void: scene.set_grid_visible(v))


func _build_texture_tab() -> void:
	var box := _tab_box("Texture")
	_section(box, "Colour texture (applies to the selected parts)")
	_tex_opt = _option(box, "Built-in", TextureLib.NAMES, func(_i: int) -> void: pass)
	var r1 := HBoxContainer.new()
	box.add_child(r1)
	_btn(r1, "Apply built-in", _tex_apply_builtin).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r1, "Remove", _tex_remove).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r2 := HBoxContainer.new()
	box.add_child(r2)
	_btn(r2, "Load image…", func() -> void: _open_dialog("tex_image")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r2, "From current cel", func() -> void: _tex_from_cel(false), "Use what is drawn in the current Pixelorama cel as the texture").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tex_scale = _spin(box, "Texels/unit", 0.5, 64.0, 0.5, 8.0, func(_v: float) -> void: _tex_params())
	_tex_scale.tooltip_text = "How many texture pixels fit in one world unit. Use 'Match pixels' for 1 texel = 1 output pixel."
	_btn(box, "Match pixels (texel = output pixel)", func() -> void:
		_tex_scale.value = float(scene.style.ppu))
	var off := _vec3(box, "Offset", -64, 64, 1.0, func(i: int, v: float) -> void: _tex_params())
	_tex_off_x = off[0]
	_tex_off_y = off[1]
	off[2].editable = false
	off[2].visible = false
	_section(box, "Normal map")
	_nmap_strength = _spin(box, "Strength", 0.0, 3.0, 0.1, 1.0, func(_v: float) -> void: _tex_params())
	var r3 := HBoxContainer.new()
	box.add_child(r3)
	_btn(r3, "Bump from texture", _nmap_from_texture, "Generates a normal map from the brightness of the colour texture").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r3, "Remove", _nmap_remove).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r4 := HBoxContainer.new()
	box.add_child(r4)
	_btn(r4, "Load normal map…", func() -> void: _open_dialog("nmap_image")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(r4, "From current cel", func() -> void: _tex_from_cel(true)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tex_info = Label.new()
	_tex_info.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	box.add_child(_tex_info)
	var hint := Label.new()
	hint.text = "Textures are projected blocky from the nearest axis, so they\nwork on every shape (also imported / extruded meshes).\nThe normal map changes how light bands fall on the surface\nand is written into the Normals pass."
	hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.75))
	box.add_child(hint)


func _build_anim_tab() -> void:
	var box := _tab_box("Anim")
	_section(box, "Built-in motion")
	_anim_preset = _option(box, "Preset", AnimPresets.NAMES, func(i: int) -> void:
		scene.anim.preset = AnimPresets.NAMES[i]
		_anim_hint.text = AnimPresets.HINTS.get(AnimPresets.NAMES[i], "")
		_commit("anim"))
	_anim_amp = _spin(box, "Amount", 0.1, 3.0, 0.1, 1.0, func(v: float) -> void:
		scene.anim.amp = v
		_commit("anim_amp"))
	_anim_sel_only = _check(box, "Selected parts only", false, func(v: bool) -> void:
		scene.anim.selected_only = v
		_commit("anim_sel"))
	_anim_hint = Label.new()
	_anim_hint.add_theme_color_override("font_color", Color(0.6, 0.65, 0.75))
	_anim_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_anim_hint.custom_minimum_size.x = 300
	box.add_child(_anim_hint)
	_section(box, "Clip from a 3D file (glTF / GLB / FBX)")
	var cr := HBoxContainer.new()
	box.add_child(cr)
	_btn(cr, "Load animated model…", func() -> void: _open_dialog("import_mesh"), "Imports the model and bakes its first animation").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clip_opt = _option(box, "Clip", ["(none loaded)"], func(_i: int) -> void: pass)
	_btn(box, "Bake selected clip", _bake_current_clip, "Re-bakes the chosen clip with the Frames value below")
	_clip_label = Label.new()
	_clip_label.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	box.add_child(_clip_label)
	_section(box, "Playback / export")
	_anim_frames = _spin(box, "Frames", 2, 64, 1, 12, func(v: float) -> void:
		_anim_scrub.max_value = maxf(v - 1.0, 1.0))
	_anim_fps = _spin(box, "Preview FPS", 1, 30, 1, 12, func(v: float) -> void:
		_anim_timer.wait_time = 1.0 / v)
	var pr := HBoxContainer.new()
	box.add_child(pr)
	_anim_play = _btn(pr, "▶ Play", _toggle_anim, "Space")
	_anim_play.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_anim_scrub = HSlider.new()
	_anim_scrub.min_value = 0
	_anim_scrub.max_value = 11
	_anim_scrub.step = 1
	_anim_scrub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_anim_scrub.custom_minimum_size.x = 140
	_anim_scrub.value_changed.connect(func(v: float) -> void:
		if not _anim_playing:
			_apply_anim_frame(int(v)))
	pr.add_child(_anim_scrub)
	_section(box, "Export")
	_anim_dirs = _option(box, "Directions", ["1 (current view)", "4 directions", "8 directions"], func(_i: int) -> void: pass)
	_anim_dirs.tooltip_text = "Renders the animation from 4 or 8 evenly spaced camera angles around the model.\nSprite sheet: one row per direction, one column per frame."
	_anim_sheet_normals = _check(box, "Also save a normal-map sheet", true, func(_v: bool) -> void: pass)
	_btn(box, "Save sprite sheet…", _save_anim_sheet, "PNG sheet (rows = directions, columns = frames) + _normals.png + .json")
	_btn(box, "→ Pixelorama timeline (layer per object)", func() -> void: _send_series_layers("anim"), "Frames are ordered direction by direction")
	_btn(box, "→ new Pixelorama project", func() -> void: _send_series_project("anim"))
	_anim_timer = Timer.new()
	_anim_timer.wait_time = 1.0 / 12.0
	_anim_timer.timeout.connect(_on_anim_tick)
	add_child(_anim_timer)
	_anim_hint.text = AnimPresets.HINTS["None"]


func _build_output_tab() -> void:
	var box := _tab_box("Output")
	_section(box, "Send to Pixelorama")
	_fit_opt = _option(box, "If canvas differs", ["Centre on canvas", "Stretch to canvas", "Top-left"], func(_i: int) -> void: pass)
	_layer_mode = _option(box, "Layers", ["One per object (visible pixels)", "One per object (whole objects)", "Single merged layer"], func(_i: int) -> void: pass)
	_layer_mode.tooltip_text = "Visible pixels: the layers stack to exactly the final image.\\nWhole objects: each object rendered alone (overlaps, for retouching)."
	_merged_check = _check(box, "Also add a merged 'final' layer", false, func(_v: bool) -> void: pass)
	_layer_name = LineEdit.new()
	_layer_name.text = "Pixel3D"
	var lr := _row(box, "Merged name")
	_layer_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lr.add_child(_layer_name)
	var pl := Label.new()
	pl.text = "Extra layers (hidden):"
	box.add_child(pl)
	var pr := HBoxContainer.new()
	box.add_child(pr)
	_pass_normals = _check(pr, "Normals", false, func(_v: bool) -> void: pass)
	_pass_depth = _check(pr, "Depth", false, func(_v: bool) -> void: pass)
	var pr2 := HBoxContainer.new()
	box.add_child(pr2)
	_pass_flat = _check(pr2, "Flat colours", false, func(_v: bool) -> void: pass)
	_pass_outline = _check(pr2, "Outline", false, func(_v: bool) -> void: pass)
	var go := _btn(box, "→ Pixelorama layers", _send_main, "Same as the green button in the top bar")
	go.add_theme_color_override("font_color", Color(0.6, 1.0, 0.7))
	_btn(box, "Replace current cel (merged)", _send_replace)
	_btn(box, "Render → new project (merged)", _send_new_project)
	_section(box, "Turntable (camera directions)")
	_turn_n = _spin(box, "Directions", 2, 64, 1, 8, func(_v: float) -> void: pass)
	_btn(box, "Turntable → timeline (layers per object)", func() -> void: _send_series_layers("turn"))
	_btn(box, "Turntable → new project", func() -> void: _send_series_project("turn"))
	_section(box, "Files")
	_btn(box, "Save PNG…", func() -> void: _save_series_dialog("turn", false))
	_sheet_cols = _spin(box, "Sheet columns", 1, 64, 1, 8, func(_v: float) -> void: pass)
	_btn(box, "Save turntable sprite sheet (+ .json)…", func() -> void: _save_series_dialog("turn", true))
	_section(box, "Blender / other 3D apps")
	_exp_scale = _spin(box, "Export scale", 0.01, 100.0, 0.05, 1.0, func(_v: float) -> void: pass)
	var br := HBoxContainer.new()
	box.add_child(br)
	_btn(br, "Export OBJ + MTL…", func() -> void: _open_dialog("export_obj"), "One object per part, colours as materials (Y-up)").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn(br, "Export GLB…", func() -> void: _open_dialog("export_glb")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_section(box, "Model")
	_btn(box, "Load model from a Pixelorama layer", _load_from_layer,
		"Models sent to Pixelorama are stored in the first layer's custom data, so they are saved in the .pxo")


# ============================================================ animation playback

func _toggle_anim() -> void:
	if _anim_playing:
		_stop_anim()
	else:
		if String(scene.anim.preset) == "None" and not scene.has_clip():
			_say("Pick a preset or load an animated model first.")
			return
		_anim_playing = true
		_anim_play.text = "■ Stop"
		_anim_timer.wait_time = 1.0 / _anim_fps.value
		_anim_timer.start()


func _stop_anim() -> void:
	if not _anim_playing and not _pose_applied:
		return
	_pose_applied = false
	_anim_playing = false
	if _anim_timer:
		_anim_timer.stop()
	if _anim_play:
		_anim_play.text = "▶ Play"
	scene.clear_pose()
	_request_refresh()


func _on_anim_tick() -> void:
	_anim_i = (_anim_i + 1) % int(_anim_frames.value)
	_apply_anim_frame(_anim_i)
	_anim_scrub.set_value_no_signal(_anim_i)


var _pose_applied := false


func _apply_anim_frame(i: int) -> void:
	_pose_applied = true
	var n := int(_anim_frames.value)
	var cl: int = scene.clip_length()
	var cf := int(floor(float(i) * float(cl) / float(n))) if cl > 0 else -1
	scene.set_pose(float(i) / float(n), cf)
	_request_refresh()


func _bake_current_clip() -> void:
	if _clip_src.is_empty() or _clip_src.clips.is_empty():
		_say("Load an animated glTF / GLB / FBX first.")
		return
	_stop_anim()
	for id in _clip_part_ids:
		var old = scene.find_part(id)
		if old != null:
			scene.remove_part(old)
	_clip_part_ids = []
	var b: Dictionary = MeshIO.bake_clip(_clip_src, _clip_opt.selected, int(_anim_frames.value))
	if b.has("error"):
		_say(b.error)
		return
	var err: String = MeshIO.add_animated_to_scene(scene, b.objects)
	if err != "":
		_say(err)
		return
	for p in scene.selection:
		_clip_part_ids.append(p.id)
	_commit("clip")
	for k in views:
		views[k].focus_selection()
	_clip_label.text = "%d clip frame(s) baked on %d object(s)." % [int(_anim_frames.value), _clip_part_ids.size()]
	_say("Baked '%s'. Press Play in the Animation tab." % str(_clip_src.clips[_clip_opt.selected].name))


func _set_clip_source(src: Dictionary, path: String) -> void:
	if not _clip_src.is_empty():
		MeshIO.close_anim_source(_clip_src)
	_clip_src = src
	_clip_opt.clear()
	for c in src.clips:
		_clip_opt.add_item("%s (%.1fs)" % [c.name, c.length])
	_clip_opt.select(0)
	_clip_label.text = "%s: %d clip(s)" % [path.get_file(), src.clips.size()]


# ============================================================ textures

func _tex_targets() -> Array:
	if scene.selection.is_empty():
		_say("Select one or more parts first.")
	return scene.selection


func _tex_apply_image(img: Image, is_normal: bool) -> void:
	var targets := _tex_targets()
	if targets.is_empty():
		return
	var key: String = scene.add_texture(img, is_normal)
	if is_normal:
		scene.set_normal_map(targets, key, _nmap_strength.value)
	else:
		for p in targets:
			p.tex_scale = _tex_scale.value
		scene.set_texture(targets, key)
	_commit("tex")
	_refresh_tex_info()
	_say("Applied to %d part(s)." % targets.size())


func _tex_apply_builtin() -> void:
	_tex_apply_image(TextureLib.builtin(TextureLib.NAMES[_tex_opt.selected]), false)


func _tex_remove() -> void:
	for p in _tex_targets():
		p.tex_key = ""
		scene.update_part_style(p)
	scene.changed.emit()
	_commit("tex")
	_refresh_tex_info()


func _nmap_remove() -> void:
	for p in _tex_targets():
		p.nmap_key = ""
		scene.update_part_style(p)
	scene.changed.emit()
	_commit("tex")
	_refresh_tex_info()


func _nmap_from_texture() -> void:
	var p = scene.selected
	if p == null or p.tex_key == "" or not scene.tex_lib.has(p.tex_key):
		_say("Apply a colour texture first, then make its bump map.")
		return
	_tex_apply_image(TextureLib.normal_from_height(scene.tex_lib[p.tex_key], 3.0), true)


func _tex_from_cel(is_normal: bool) -> void:
	var img: Image = link.current_cel_image()
	if img == null:
		_say("No pixel cel available.")
		return
	_tex_apply_image(img, is_normal)


func _tex_load_file(path: String, is_normal: bool) -> void:
	var img := Image.new()
	if img.load(path) != OK:
		_say("Could not read the image.")
		return
	_tex_apply_image(img, is_normal)


func _tex_params() -> void:
	if _updating_ui:
		return
	for p in scene.selection:
		p.tex_scale = _tex_scale.value
		p.tex_off = Vector2(_tex_off_x.value, _tex_off_y.value)
		p.nmap_strength = _nmap_strength.value
		scene.update_part_style(p)
	scene.changed.emit()
	_commit("texparams")


func _refresh_tex_info() -> void:
	if _tex_info == null:
		return
	var p = scene.selected
	if p == null:
		_tex_info.text = "No part selected."
		return
	_tex_info.text = "Texture: %s   Normal map: %s" % ["yes" if p.tex_key != "" else "no", "yes" if p.nmap_key != "" else "no"]


# ============================================================ looks (presets) / library / rename

const LOOKS := {
	"Clean": {"bands": 3, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.4, "contrast": 1.0, "outline": 1, "outline_part_shade": false, "inner": 0},
	"Retro 4-tone": {"bands": 4, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.6, "contrast": 1.2, "outline": 1, "outline_part_shade": false, "inner": 1},
	"Flat": {"bands": 2, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.2, "contrast": 0.8, "outline": 0, "outline_part_shade": false, "inner": 0},
	"Selective outline": {"bands": 4, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.5, "contrast": 1.0, "outline": 1, "outline_part_shade": true, "inner": 2},
	"Soft shading": {"bands": 6, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.5, "contrast": 0.8, "outline": 0, "outline_part_shade": false, "inner": 0},
	"Dithered": {"bands": 3, "dither_light": 0.8, "dither_shadow": 0.8, "hue_shift": 0.4, "contrast": 1.0, "outline": 1, "outline_part_shade": false, "inner": 0},
}


func _apply_look(i: int) -> void:
	if i <= 0:
		return
	var name_: String = LOOKS.keys()[i - 1]
	for k in LOOKS[name_]:
		scene.style[k] = LOOKS[name_][k]
	scene.apply_style_all()
	scene.changed.emit()
	_refresh_style_ui()
	_commit("look")
	_say("Look: %s" % name_)


const LIBRARY := ["Tree", "House", "Treasure chest", "Robot", "Tower", "Mushroom"]


func _fit_camera() -> void:
	if scene.fit_camera():
		_refresh_style_ui()
		_commit("fit_camera")
		_say("Camera fitted to the model.")
	else:
		_say("Nothing to fit yet.")


func _add_library(i: int) -> void:
	if i <= 0:
		return
	var was_empty: bool = scene.parts.is_empty()
	var o: Vector3 = edit_view.placement_point()
	var made: Array = []
	var add := func(shape: String, nm: String, size: Vector3, pos: Vector3, col: String, extra := {}) -> void:
		var props := {"name": nm, "size": size, "position": o + pos, "color": Color(col)}
		props.merge(extra)
		var p = scene.add_part(shape, props)
		if p != null:
			made.append(p)
	match LIBRARY[i - 1]:
		"Tree":
			add.call("cylinder", "Trunk", Vector3(1.2, 3, 1.2), Vector3(0, 1.5, 0), "#7a4b2a")
			add.call("sphere", "Crown", Vector3(4.5, 3.5, 4.5), Vector3(0, 4.2, 0), "#3f8f3f", {"segments": 10, "rings": 4})
			add.call("sphere", "Crown top", Vector3(3, 2.5, 3), Vector3(0, 6.0, 0), "#58a84a", {"segments": 8, "rings": 4})
		"House":
			add.call("box", "Walls", Vector3(6, 4, 5), Vector3(0, 2, 0), "#d9c7a3")
			add.call("cone", "Roof", Vector3(7.4, 2.6, 6.4), Vector3(0, 5.3, 0), "#b5523b", {"shape": "pyramid"})
			add.call("box", "Door", Vector3(1.4, 2.4, 0.3), Vector3(0, 1.2, 2.6), "#6b4423")
			add.call("box", "Window", Vector3(1.2, 1.2, 0.3), Vector3(-2, 2.6, 2.6), "#9fd3e6")
			add.call("box", "Chimney", Vector3(1, 2.2, 1), Vector3(2, 6, -1), "#8a8a8a")
		"Treasure chest":
			add.call("box", "Chest base", Vector3(4, 2, 2.6), Vector3(0, 1, 0), "#8a5a2e")
			add.call("cylinder", "Chest lid", Vector3(2.6, 4, 2.6), Vector3(0, 2.2, 0), "#9a6a3a", {"rotation_deg": Vector3(0, 0, 90), "segments": 10})
			add.call("box", "Gold band", Vector3(0.5, 2.3, 2.8), Vector3(-1.2, 1.1, 0), "#f2d14c")
			add.call("box", "Gold band 2", Vector3(0.5, 2.3, 2.8), Vector3(1.2, 1.1, 0), "#f2d14c")
			add.call("box", "Lock", Vector3(0.7, 0.9, 0.3), Vector3(0, 1.6, 1.4), "#f2d14c")
		"Robot":
			add.call("box", "Body", Vector3(3, 3.2, 2), Vector3(0, 3.6, 0), "#7a8ba3")
			add.call("box", "Head", Vector3(2.4, 2, 2.2), Vector3(0, 6.1, 0), "#aab6c8")
			add.call("box", "Eye L", Vector3(0.5, 0.5, 0.2), Vector3(-0.6, 6.3, 1.15), "#ffd166")
			add.call("box", "Eye R", Vector3(0.5, 0.5, 0.2), Vector3(0.6, 6.3, 1.15), "#ffd166")
			add.call("cylinder", "Antenna", Vector3(0.2, 1, 0.2), Vector3(0, 7.6, 0), "#566c86", {"segments": 6})
			add.call("sphere", "Antenna tip", Vector3(0.6, 0.6, 0.6), Vector3(0, 8.2, 0), "#e63946")
			add.call("box", "Arm L", Vector3(0.8, 2.6, 0.8), Vector3(-2.1, 3.7, 0), "#566c86")
			add.call("box", "Arm R", Vector3(0.8, 2.6, 0.8), Vector3(2.1, 3.7, 0), "#566c86")
			add.call("box", "Leg L", Vector3(1, 2, 1), Vector3(-0.8, 1, 0), "#566c86")
			add.call("box", "Leg R", Vector3(1, 2, 1), Vector3(0.8, 1, 0), "#566c86")
		"Tower":
			add.call("cylinder", "Tower", Vector3(4, 7, 4), Vector3(0, 3.5, 0), "#9aa0ad", {"segments": 10})
			add.call("cylinder", "Ledge", Vector3(4.8, 0.7, 4.8), Vector3(0, 7.3, 0), "#7d8392", {"segments": 10})
			add.call("cone", "Roof", Vector3(5, 3.2, 5), Vector3(0, 9.3, 0), "#b5523b", {"segments": 10})
			add.call("box", "Door", Vector3(1.2, 2.2, 0.4), Vector3(0, 1.1, 2), "#6b4423")
		_:
			add.call("cylinder", "Stem", Vector3(1.5, 2.5, 1.5), Vector3(0, 1.25, 0), "#e8d8b0")
			add.call("sphere", "Cap", Vector3(4.5, 2.5, 4.5), Vector3(0, 3.0, 0), "#c0392b", {"segments": 10, "rings": 4})
	if made.is_empty():
		_say("Part limit reached.")
		return
	scene.set_selection(made)
	if was_empty:
		scene.fit_camera()
		_refresh_style_ui()
	_commit("library")
	_say("Added '%s' (%d parts)." % [LIBRARY[i - 1], made.size()])


func _ask_rename() -> void:
	var p = scene.selected
	if p == null:
		return
	_rename_edit.text = p.name
	_rename_dialog.popup_centered(Vector2i(360, 110))
	_rename_edit.grab_focus()
	_rename_edit.select_all()


func _do_rename() -> void:
	var p = scene.selected
	var t := _rename_edit.text.strip_edges()
	if p == null or t == "":
		return
	p.name = t
	_refresh_parts_list()
	_refresh_part_values()
	_commit("rename")
	_say("Renamed to '%s'. Pixelorama layers pick the name up on the next send." % t)



# ============================================================ state / refresh

func _state(assets := 0) -> String:
	return JSON.stringify(scene.serialize(assets))


func _commit(key := "") -> void:
	history.commit(_state(), key)
	_doc_dirty = true
	_update_title()
	_update_undo_buttons()
	if _autosave_timer:
		_autosave_timer.start()


func _update_undo_buttons() -> void:
	_undo_btn.disabled = not history.can_undo()
	_redo_btn.disabled = not history.can_redo()


func _undo() -> void:
	var s: String = history.undo()
	if s != "":
		_restore(s)


func _redo() -> void:
	var s: String = history.redo()
	if s != "":
		_restore(s)


func _restore(s: String) -> void:
	var d = JSON.parse_string(s)
	if d is Dictionary:
		scene.deserialize(d)
		_refresh_all_ui()
	_doc_dirty = true
	_update_title()
	_update_undo_buttons()


func _on_scene_changed() -> void:
	_refresh_info()
	if not _from_ui:
		_refresh_part_values()
	_request_refresh()


func _on_selection_changed() -> void:
	_refresh_part_values()
	_refresh_tex_info()
	_sync_tex_controls()
	_sync_list_selection()
	_refresh_mesh_info()


func _on_view_changed() -> void:
	if _tool_buttons.size() == 4 and edit_view != null:
		_tool_buttons[edit_view.tool].set_pressed_no_signal(true)


func _on_view_activated(v) -> void:
	_stop_anim()
	_active_view = v
	for k in views:
		views[k].active = (views[k] == v)
		views[k].overlay.queue_redraw()


func _set_tool(t: int) -> void:
	for k in views:
		views[k].set_tool(t)


func _set_quad(on: bool) -> void:
	_views_grid.columns = 2 if on else 1
	for k in views:
		views[k].visible = on or k == "persp"
		views[k].show_border = on
		views[k].overlay.queue_redraw()
	if not on:
		_active_view = edit_view
	if _quad_check and _quad_check.button_pressed != on:
		_quad_check.set_pressed_no_signal(on)
	_on_view_activated(_active_view)


func _refresh_all_ui() -> void:
	_refresh_parts_list()
	_refresh_style_ui()
	_refresh_part_values()
	_refresh_info()


func _sync_tex_controls() -> void:
	var p = scene.selected
	if p == null or _tex_scale == null:
		return
	_updating_ui = true
	_tex_scale.set_value_no_signal(p.tex_scale)
	_tex_off_x.set_value_no_signal(p.tex_off.x)
	_tex_off_y.set_value_no_signal(p.tex_off.y)
	_nmap_strength.set_value_no_signal(p.nmap_strength)
	_updating_ui = false


func _refresh_info() -> void:
	if _info == null:
		return
	var res := int(scene.style.res)
	var gp := float(scene.style.grid_step) * float(scene.style.ppu)
	_info.text = "%d×%d px  •  %d parts  •  1 grid = %s px" % [res, res, scene.parts.size(), str(snappedf(gp, 0.01))]


func _refresh_style_ui() -> void:
	_updating_ui = true
	for key in _bound:
		var c = _bound[key]
		if key == "target" or key == "light_pos":
			var t: Vector3 = scene.style[key]
			for i in 3:
				c[i].set_value_no_signal(t[i])
		elif c is SpinBox:
			c.set_value_no_signal(float(scene.style[key]))
		elif c is CheckBox:
			c.set_pressed_no_signal(bool(scene.style[key]))
		elif c is ColorPickerButton:
			c.color = scene.style[key]
		elif c is OptionButton:
			if key == "res":
				c.select(maxi(RES_LIST.find(int(scene.style.res)), 0))
			else:
				c.select(int(scene.style[key]))
	_grid_opt.select(maxi(_nearest_idx(GRID_LIST, float(scene.style.grid_step)), 0))
	_rot_opt.select(maxi(_nearest_idx(ROT_LIST, float(scene.style.rot_step)), 0))
	_updating_ui = false


func _nearest_idx(list: Array, v: float) -> int:
	var best := 0
	var bd := 1e9
	for i in list.size():
		var d := absf(float(list[i]) - v)
		if d < bd:
			bd = d
			best = i
	return best


func _refresh_part_values() -> void:
	if _p_name == null:
		return
	var p = scene.selected
	_updating_ui = true
	_part_box.modulate.a = 1.0 if p != null else 0.4
	if p != null:
		if not _p_name.has_focus():
			_p_name.text = p.name
		_p_shape.text = "Shape: %s%s%s" % [MeshBuilder.SHAPE_NAMES.get(p.shape, p.shape),
			" (%d tris)" % (p.tris.size() / 3) if p.shape == "mesh" else "",
			"   [%d selected]" % scene.selection.size() if scene.selection.size() > 1 else ""]
		for i in 3:
			_p_pos[i].set_value_no_signal(p.position[i])
			_p_rot[i].set_value_no_signal(p.rotation_deg[i])
			_p_size[i].set_value_no_signal(p.size[i])
		_p_seg.set_value_no_signal(p.segments)
		_p_rings.set_value_no_signal(p.rings)
		var curved: bool = p.shape in ["cylinder", "cone", "sphere", "mesh"]
		_p_seg.editable = p.shape in ["cylinder", "cone", "sphere"]
		_p_rings.editable = p.shape == "sphere"
		_p_smooth.disabled = not curved
		_p_flip.disabled = p.shape != "mesh"
		_p_flip.set_pressed_no_signal(p.flip)
		_p_smooth.set_pressed_no_signal(p.smooth)
		_p_visible.set_pressed_no_signal(p.visible)
		_p_color.color = p.color
	else:
		_p_shape.text = "Nothing selected – click a part or add one."
	_updating_ui = false


func _refresh_parts_list() -> void:
	_parts_list.clear()
	for p in scene.parts:
		_parts_list.add_item(("" if p.visible else "(hidden) ") + p.name)
		_parts_list.set_item_metadata(_parts_list.item_count - 1, p.id)
	_sync_list_selection()
	_refresh_info()


func _sync_list_selection() -> void:
	if _parts_list == null:
		return
	_updating_ui = true
	_parts_list.deselect_all()
	for p in scene.selection:
		var i: int = scene.parts.find(p)
		if i >= 0 and i < _parts_list.item_count:
			_parts_list.select(i, false)
	_updating_ui = false


func _on_list_multi(_index: int, _selected: bool) -> void:
	if _updating_ui:
		return
	var arr: Array = []
	for i in _parts_list.get_selected_items():
		if i < scene.parts.size():
			arr.append(scene.parts[i])
	scene.set_selection(arr)


func _rebuild_swatches() -> void:
	if _swatches == null:
		return
	for c in _swatches.get_children():
		c.queue_free()
	_pal_label.text = "Palette: %s (%d)" % [palette_bridge.palette_name(), palette.size()]
	for col in palette:
		var b := Button.new()
		b.custom_minimum_size = Vector2(22, 22)
		b.tooltip_text = "#" + col.to_html(false)
		for st in ["normal", "hover", "pressed", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = col
			sb.set_border_width_all(1 if st != "normal" else 0)
			sb.border_color = Color.WHITE
			b.add_theme_stylebox_override(st, sb)
		var cc: Color = col
		b.pressed.connect(func() -> void: _apply_color(cc, "part_color"))
		_swatches.add_child(b)


# ============================================================ part editing

func _default_color() -> Color:
	var tc = palette_bridge.tool_color()
	if tc is Color:
		return tc
	return _last_color


func _add_part(shape: String) -> void:
	var sz := Vector3(2, 2, 2)
	var pt: Vector3 = edit_view.placement_point()
	var props := {"color": _default_color(), "size": sz, "position": Vector3(pt.x, sz.y * 0.5, pt.z)}
	var p = scene.add_part(shape, props)
	if p == null:
		_say("Part limit reached (%d)." % ModelScene.MAX_PARTS)
		return
	scene.select(p)
	_commit("add")


func _duplicate() -> void:
	if not scene.selection.is_empty():
		scene.duplicate_selection()
		_commit("dup")


func _delete() -> void:
	if not scene.selection.is_empty():
		scene.remove_selection()
		_commit("del")


func _mirror(axis: int) -> void:
	if not scene.selection.is_empty():
		scene.mirror_selection(axis)
		_commit("mirror")


func _merge() -> void:
	var err: String = scene.merge_selected()
	if err != "":
		_say(err)
		return
	_commit("merge")
	_say("Merged into one mesh part. Colours are kept per face.")


func _convert_selected() -> void:
	if scene.selection.is_empty():
		_say("Select a part first.")
		return
	for p in scene.selection:
		scene.convert_to_mesh(p)
	_commit("convert")
	_say("Converted to an editable mesh.")


func _extrude(sign_: float) -> void:
	var err: String = scene.extrude_faces(sign_ * _ext_dist.value)
	if err != "":
		_say(err)
		return
	_commit("extrude")
	_say("%s %s (the face keeps its size)." % ["Extruded" if sign_ > 0.0 else "Intruded", str(_ext_dist.value)])


func _inset() -> void:
	var err: String = scene.extrude_faces(0.0, _inset_amt.value)
	if err != "":
		_say(err)
		return
	_commit("inset")
	_say("Inset by %s." % str(_inset_amt.value))


func _boolean(op: String) -> void:
	var err: String = scene.boolean_op(op, _keep_others.button_pressed)
	if err != "":
		_say(err)
		return
	_commit("boolean_" + op)
	_say({"add": "Added (union).", "subtract": "Subtracted.", "intersect": "Intersected."}[op])


func _paint_faces() -> void:
	var err: String = scene.paint_faces(_p_color.color)
	if err != "":
		_say(err)
		return
	_commit("paint")
	_say("Painted the selected faces.")


func _on_face_mode(v: bool) -> void:
	scene.face_mode = v
	if not v:
		scene.clear_face_selection()
	for k in views:
		views[k].overlay.queue_redraw()
	_say("Face mode: click a face to select it (Shift/Ctrl+click adds)." if v else "Face mode off.")


func _refresh_mesh_info() -> void:
	if _mesh_info == null:
		return
	var tri := 0
	for p in scene.selection:
		tri += p.tris.size() / 3
	_mesh_info.text = "%d part(s) selected  •  %d triangles  •  %d face triangle(s) picked" % [
		scene.selection.size(), tri, scene.face_tris.size()]


func _part_vec(prop: String, axis: int, v: float) -> void:
	var p = scene.selected
	if _updating_ui or p == null:
		return
	var vec: Vector3 = p.get(prop)
	vec[axis] = v
	p.set(prop, vec)
	_from_ui = true
	scene.part_changed(p, prop == "size")
	_from_ui = false
	_commit("part_" + prop)


func _part_int(prop: String, v: int) -> void:
	var p = scene.selected
	if _updating_ui or p == null:
		return
	p.set(prop, v)
	_from_ui = true
	scene.part_changed(p, true)
	_from_ui = false
	_commit("part_" + prop)


func _part_bool(prop: String, v: bool, geometry: bool) -> void:
	var p = scene.selected
	if _updating_ui or p == null:
		return
	p.set(prop, v)
	_from_ui = true
	scene.part_changed(p, geometry)
	_from_ui = false
	if prop == "visible":
		_refresh_parts_list()
	_commit("part_" + prop)


func _on_name(t: String) -> void:
	var p = scene.selected
	if _updating_ui or p == null or t == p.name or t.strip_edges() == "":
		return
	p.name = t.strip_edges()
	_refresh_parts_list()
	_commit("rename")


func _apply_color(c: Color, key: String) -> void:
	_last_color = c
	var p = scene.selected
	if p == null:
		return
	if scene.face_mode and scene.face_part == p and not scene.face_tris.is_empty():
		_p_color.color = c
		_paint_faces()
		return
	p.mesh_palette = PackedColorArray()
	p.mesh_idx = PackedInt32Array()
	p.color = c
	_from_ui = true
	scene.part_changed(p, true)
	_from_ui = false
	_updating_ui = true
	_p_color.color = c
	_updating_ui = false
	_commit(key)


func _use_pxo_color() -> void:
	var tc = palette_bridge.tool_color()
	if tc is Color:
		_apply_color(tc, "part_color")
	else:
		_say("Pixelorama's current colour is not available.")


func _connect_pixelorama_signals() -> void:
	if api == null:
		return
	var sg = api.get("signals")
	if sg == null:
		return
	if sg.has_method("signal_tool_color_changed"):
		sg.signal_tool_color_changed(_on_pxo_color)
	if sg.has_method("signal_project_switched"):
		sg.signal_project_switched(_on_project_switched)


func _on_pxo_color(c: Color, button: int) -> void:
	if button == MOUSE_BUTTON_LEFT:
		_last_color = c
		if _auto_apply and scene.selected != null:
			_apply_color(c, "part_color")


func _on_project_switched() -> void:
	palette = palette_bridge.get_palette()
	_rebuild_swatches()
	if bool(scene.style.palette_snap):
		_request_refresh()


func _reference_from_cel() -> void:
	var img: Image = link.current_cel_image()
	if img == null:
		_say("No pixel cel available to use as reference.")
		return
	scene.set_reference(img, float(scene.style.ppu))
	_say("Reference set from the current cel.")


# ============================================================ preview

var _last_ex := {}


func _request_refresh() -> void:
	_dirty = true
	if _busy:
		return
	if not _window_visible():
		_stale = true
		return
	_busy = true
	while _dirty:
		_dirty = false
		var ex: Dictionary = await _render_one(0.0)
		if not is_inside_tree():
			return
		if not ex.is_empty():
			_last_ex = ex
			_last_image = ex.image
			preview.set_image(ex.image)
			if _live_check != null and _live_check.button_pressed:
				_live_timer.start()
	_busy = false
	_stale = false


## Renders + post-processes one view. az_offset rotates the camera (turntable).
## Returns {"image", "owner", "outline", "id"} or {}.
func _render_one(az_offset: float) -> Dictionary:
	var res: Dictionary = await scene.render_passes(az_offset)
	if res.color == null:
		return {}
	var ex := Pipeline.compose_ex(res.color, res.id, scene.parts, scene.style, scene.depth_range(), palette)
	ex["id"] = res.id
	return ex


## Everything one send needs for one view: the final image, per-object layer images and passes.
func _render_package(az := 0.0, t := -1.0, clip := -1) -> Dictionary:
	if t >= 0.0:
		scene.set_pose(t, clip)
	var ex: Dictionary = await _render_one(az)
	if ex.is_empty():
		return {}
	var pkg := {"final": ex.image, "slots": {}, "passes": {}}
	var mode := _layer_mode.selected
	if mode == 0:
		pkg.slots = Pipeline.split_layers(ex.image, ex.owner)
	elif mode == 1:
		for i in scene.parts.size():
			var p = scene.parts[i]
			if not p.visible:
				continue
			for q in scene.parts:
				q.node_color.visible = (q == p)
				q.node_id.visible = (q == p)
			var e2: Dictionary = await _render_one(az)
			for q in scene.parts:
				q.node_color.visible = q.visible
				q.node_id.visible = q.visible
			if not e2.is_empty():
				pkg.slots[i] = e2.image
	if _pass_normals.button_pressed:
		var nimg: Image = await scene.render_pass(2, az)
		if nimg != null:
			pkg.passes["Normals"] = Pipeline.mask_image(nimg)
	if _pass_flat.button_pressed:
		var fimg: Image = await scene.render_pass(1, az)
		if fimg != null:
			pkg.passes["Flat colours"] = Pipeline.flat_image(fimg, ex.id, scene.parts)
	if _pass_depth.button_pressed and ex.id != null:
		pkg.passes["Depth"] = Pipeline.depth_image(ex.id)
	if _pass_outline.button_pressed:
		pkg.passes["Outline"] = ex.outline
	return pkg


## n views: kind "turn" rotates the camera, "anim" plays the animation (preset and/or clip).
func _anim_dir_count() -> int:
	return [1, 4, 8][_anim_dirs.selected] if _anim_dirs != null else 1


func _series(n: int, kind: String, dirs := 1) -> Array:
	var out: Array = []
	var clip_len: int = scene.clip_length()
	for d in dirs:
		var az0 := 360.0 * float(d) / float(dirs)
		for i in n:
			_say("Rendering %s%d / %d…" % ["direction %d/%d, frame " % [d + 1, dirs] if dirs > 1 else "view ", i + 1, n])
			var pk: Dictionary
			if kind == "turn":
				pk = await _render_package(360.0 * float(i) / float(n))
			else:
				var cf := int(floor(float(i) * float(clip_len) / float(n))) if clip_len > 0 else -1
				pk = await _render_package(az0, float(i) / float(n), cf)
			if pk.is_empty():
				scene.clear_pose()
				_request_refresh()
				return out
			out.append(pk)
	scene.clear_pose()
	_request_refresh()
	return out


## Turns rendered packages into Pixelorama layer entries (one layer per object + extras).
func _entries_from_packages(pkgs: Array) -> Array:
	var entries: Array = []
	if pkgs.is_empty():
		return entries
	var mode := _layer_mode.selected
	var size: Vector2i = (pkgs[0].final as Image).get_size()
	if mode == 2 or _merged_check.button_pressed:
		var imgs: Array = []
		for pk in pkgs:
			imgs.append(pk.final)
		entries.append({"key": "final", "name": _layer_name.text if _layer_name.text != "" else "Pixel3D",
			"images": imgs, "visible": true})
	if mode != 2:
		for i in scene.parts.size():
			var p = scene.parts[i]
			if not p.visible:
				continue
			var imgs2: Array = []
			for pk in pkgs:
				var im = pk.slots.get(i)
				imgs2.append(im if im != null else Image.create(size.x, size.y, false, Image.FORMAT_RGBA8))
			entries.append({"key": "p%d" % p.id, "name": p.name, "images": imgs2, "visible": true})
	for pass_name in pkgs[0].passes:
		var imgs3: Array = []
		for pk in pkgs:
			imgs3.append(pk.passes[pass_name])
		entries.append({"key": "pass:" + pass_name, "name": "Pixel3D · " + pass_name, "images": imgs3, "visible": false})
	return entries


# ============================================================ output

func _say(t: String) -> void:
	if _status:
		_status.text = t


func _fit() -> int:
	return _fit_opt.selected


func _check_ready() -> bool:
	if scene.parts.is_empty():
		_say("Nothing to render – add a part first.")
		return false
	return true


func _wait_idle() -> void:
	while _busy:
		await get_tree().process_frame


## One click: render and put it on Pixelorama layers (one per object), created once and
## updated on every later click.
func _send_main() -> void:
	if not _check_ready():
		return
	if not link.available():
		_say("No Pixelorama project is open.")
		return
	_stop_anim()
	await _wait_idle()
	_say("Rendering…")
	var pkg: Dictionary = await _render_package()
	_request_refresh()
	if pkg.is_empty():
		_say("Rendering is not available.")
		return
	var entries := _entries_from_packages([pkg])
	var err: String = await link.sync_layers(entries, _fit(), _state(1))
	_say(err if err != "" else "Sent %d layer(s) to Pixelorama. Click again to update them." % entries.size())


var _live_busy := false


func _live_push() -> void:
	if _live_check == null or not _live_check.button_pressed or _last_ex.is_empty():
		return
	if not link.available() or scene.parts.is_empty() or _anim_playing:
		return
	if _live_busy:
		_live_timer.start()
		return
	_live_busy = true
	var pkg := {"final": _last_ex.image, "slots": Pipeline.split_layers(_last_ex.image, _last_ex.owner), "passes": {}}
	var err: String = await link.sync_layers(_entries_from_packages([pkg]), _fit(), _state(1))
	_live_busy = false
	if err != "":
		_say(err)


func _send_replace() -> void:
	if not _check_ready() or not link.available():
		_say("Need a model and an open Pixelorama project.")
		return
	await _wait_idle()
	var ex: Dictionary = await _render_one(0.0)
	_request_refresh()
	if ex.is_empty():
		return
	var err: String = link.replace_current_cel(ex.image, _fit())
	_say(err if err != "" else "Replaced the current cel.")


func _send_new_project() -> void:
	if not _check_ready():
		return
	await _wait_idle()
	var ex: Dictionary = await _render_one(0.0)
	_request_refresh()
	if ex.is_empty():
		return
	var err: String = await link.send_to_new_project([ex.image], "Pixel3D")
	_say(err if err != "" else "Created a new project.")


func _send_series_layers(kind: String) -> void:
	if not _check_ready() or not link.available():
		_say("Need a model and an open Pixelorama project.")
		return
	_stop_anim()
	await _wait_idle()
	var n := int(_turn_n.value) if kind == "turn" else int(_anim_frames.value)
	var pkgs: Array = await _series(n, kind, _anim_dir_count() if kind == "anim" else 1)
	if pkgs.is_empty():
		return
	var entries := _entries_from_packages(pkgs)
	var err: String = await link.sync_layers(entries, _fit(), _state(1))
	_say(err if err != "" else "Sent %d frame(s) × %d layer(s) to the Pixelorama timeline." % [pkgs.size(), entries.size()])


func _send_series_project(kind: String) -> void:
	if not _check_ready():
		return
	_stop_anim()
	await _wait_idle()
	var n := int(_turn_n.value) if kind == "turn" else int(_anim_frames.value)
	var pkgs: Array = await _series(n, kind, _anim_dir_count() if kind == "anim" else 1)
	if pkgs.is_empty():
		return
	var finals: Array = []
	for pk in pkgs:
		finals.append(pk.final)
	var err: String = await link.send_to_new_project(finals, "Pixel3D " + ("turntable" if kind == "turn" else "animation"))
	_say(err if err != "" else "Created a project with %d frames." % finals.size())


## Animation sprite sheet: rows = directions (1 / 4 / 8), columns = frames, plus a normal-map sheet.
func _save_anim_sheet() -> void:
	if not _check_ready():
		return
	_stop_anim()
	await _wait_idle()
	var dirs := _anim_dir_count()
	var animated: bool = String(scene.anim.preset) != "None" or scene.has_clip()
	var n := int(_anim_frames.value) if animated else 1
	var clip_len: int = scene.clip_length()
	var want_n := _anim_sheet_normals.button_pressed
	var colors: Array = []
	var normals: Array = []
	var angles: Array = []
	for d in dirs:
		var az := 360.0 * float(d) / float(dirs)
		angles.append(az)
		for i in n:
			_say("Rendering direction %d/%d, frame %d/%d…" % [d + 1, dirs, i + 1, n])
			if animated:
				var cf := int(floor(float(i) * float(clip_len) / float(n))) if clip_len > 0 else -1
				scene.set_pose(float(i) / float(n), cf)
			var ex: Dictionary = await _render_one(az)
			if ex.is_empty():
				scene.clear_pose()
				_say("Rendering is not available.")
				return
			colors.append(ex.image)
			if want_n:
				var ni: Image = await scene.render_pass(2, az)
				normals.append(Pipeline.mask_image(ni) if ni != null else Image.create(ex.image.get_width(), ex.image.get_height(), false, Image.FORMAT_RGBA8))
	scene.clear_pose()
	_request_refresh()
	var fs: Vector2i = (colors[0] as Image).get_size()
	var anim_name: String = String(scene.anim.preset)
	if scene.has_clip() and not _clip_src.is_empty() and _clip_opt.selected >= 0 and _clip_src.clips.size() > 0:
		anim_name = str(_clip_src.clips[_clip_opt.selected].name)
	_pending_sheet = {
		"color": Pipeline.spritesheet(colors, n),
		"normal": Pipeline.spritesheet(normals, n) if want_n else null,
		"cols": n, "rows": dirs, "angles": angles, "fw": fs.x, "fh": fs.y,
		"animation": anim_name if animated else "none", "fps": int(_anim_fps.value),
	}
	_open_dialog("save_anim_sheet")


func _write_anim_sheet(path: String) -> void:
	if not path.ends_with(".png"):
		path += ".png"
	var sh: Dictionary = _pending_sheet
	if sh.is_empty():
		return
	var err: int = (sh.color as Image).save_png(path)
	if err != OK:
		_say("Could not save the sheet (error %d)." % err)
		return
	var base := path.get_basename()
	var wrote := [path.get_file()]
	if sh.normal != null:
		(sh.normal as Image).save_png(base + "_normals.png")
		wrote.append((base + "_normals.png").get_file())
	var dir_list: Array = []
	for r in sh.rows:
		dir_list.append({"index": r, "row": r, "angle_degrees": sh.angles[r]})
	var meta := {
		"image": path.get_file(), "normal_image": (base + "_normals.png").get_file() if sh.normal != null else "",
		"frame_width": sh.fw, "frame_height": sh.fh, "columns": sh.cols, "rows": sh.rows,
		"frames_per_direction": sh.cols, "fps": sh.fps, "animation": sh.animation, "directions": dir_list,
	}
	var jf := FileAccess.open(base + ".json", FileAccess.WRITE)
	if jf != null:
		jf.store_string(JSON.stringify(meta, "\t"))
		wrote.append((base + ".json").get_file())
	_say("Saved %s  (%d direction(s) × %d frame(s))" % [", ".join(wrote), sh.rows, sh.cols])


func _save_series_dialog(kind: String, sheet: bool) -> void:
	if not _check_ready():
		return
	_stop_anim()
	await _wait_idle()
	var imgs: Array = []
	if sheet:
		var n := int(_turn_n.value) if kind == "turn" else int(_anim_frames.value)
		for pk in await _series(n, kind):
			imgs.append(pk.final)
	else:
		var ex: Dictionary = await _render_one(0.0)
		_request_refresh()
		if not ex.is_empty():
			imgs.append(ex.image)
	if imgs.is_empty():
		return
	_pending_images = imgs
	_open_dialog("save_sheet" if sheet else "save_png")


func _new_clicked() -> void:
	_guard(_on_new)


func _on_new() -> void:
	_stop_anim()
	scene.clear_parts()
	scene.anim_store.clear()
	scene.structure_changed.emit()
	scene.selection_changed.emit()
	scene.changed.emit()
	_commit("new")
	_current_path = ""
	_doc_dirty = false
	_update_title()


# ---- save / save as / unsaved-changes guard

func _doc_name() -> String:
	return _current_path.get_file() if _current_path != "" else "Untitled"


func _update_title() -> void:
	var w := get_window()
	if w != null:
		w.title = "Pixel3D Workspace – %s%s" % [_doc_name(), "*" if _doc_dirty else ""]


func _save() -> void:
	if _current_path == "":
		_open_dialog("save_model")
	else:
		_write_model(_current_path)


func _save_as() -> void:
	_open_dialog("save_model")


func _write_model(path: String) -> bool:
	if not path.ends_with(".pixel3d"):
		path += ".pixel3d"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_say("Could not write %s" % path)
		return false
	f.store_string(JSON.stringify(scene.serialize(2)))
	f.close()
	_current_path = path
	_doc_dirty = false
	_update_title()
	_say("Saved %s" % path.get_file())
	return true


## Runs cb now, or after asking what to do with unsaved changes.
func _guard(cb: Callable) -> void:
	if not _doc_dirty:
		cb.call()
		return
	_pending_action = cb
	_unsaved_dialog.dialog_text = "Save changes to %s before continuing?" % _doc_name()
	_unsaved_dialog.popup_centered(Vector2i(380, 110))


func _run_pending() -> void:
	var cb := _pending_action
	_pending_action = Callable()
	if cb.is_valid():
		cb.call()


func _on_unsaved_save() -> void:
	if _current_path != "":
		if _write_model(_current_path):
			_run_pending()
	else:
		_after_save = _pending_action
		_pending_action = Callable()
		_open_dialog("save_model")


func request_close() -> void:
	_guard(func() -> void: get_window().hide())


func _load_from_layer() -> void:
	var s: String = link.read_layer_model()
	if s == "":
		_say("The current layer has no Pixel3D model.")
		return
	_restore(s)
	_commit("load_layer")
	_say("Model loaded from the layer.")


# ---- files

func _open_dialog(kind: String) -> void:
	_file_kind = kind
	_file_dialog.clear_filters()
	match kind:
		"open_model":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.add_filter("*.pixel3d, *.obj, *.glb, *.gltf, *.fbx, *.vox", "Pixel3D models and 3D files")
			_file_dialog.add_filter("*.pixel3d", "Pixel3D model")
			_file_dialog.title = "Open a model"
		"import_mesh":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.add_filter("*.obj, *.glb, *.gltf, *.fbx, *.vox", "3D files")
			_file_dialog.title = "Import a 3D file (animated glTF / GLB / FBX also loads its clips)"
		"tex_image", "nmap_image":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.add_filter("*.png, *.jpg, *.jpeg, *.webp, *.bmp", "Images")
			_file_dialog.title = "Choose a texture image" if kind == "tex_image" else "Choose a normal map image"
		"save_look":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.p3dlook", "Pixel3D look")
			_file_dialog.title = "Save look"
			_file_dialog.current_file = "my.p3dlook"
		"load_look":
			_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_file_dialog.add_filter("*.p3dlook", "Pixel3D look")
			_file_dialog.title = "Load look"
		"save_anim_sheet":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.png", "PNG sprite sheet")
			_file_dialog.title = "Save animation sprite sheet (a _normals.png and a .json are written next to it)"
			_file_dialog.current_file = "animation_sheet.png"
		"export_obj":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.obj", "Wavefront OBJ")
			_file_dialog.title = "Export OBJ (an .mtl file is written next to it)"
			_file_dialog.current_file = "pixel3d_model.obj"
		"export_glb":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.glb", "glTF binary")
			_file_dialog.title = "Export GLB"
			_file_dialog.current_file = "pixel3d_model.glb"
		"save_model":
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.pixel3d", "Pixel3D model")
			_file_dialog.title = "Save model as"
			_file_dialog.current_file = _current_path.get_file() if _current_path != "" else "model.pixel3d"
			if _current_path != "":
				_file_dialog.current_dir = _current_path.get_base_dir()
		_:
			_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			_file_dialog.add_filter("*.png", "PNG image")
			_file_dialog.title = "Save PNG"
			_file_dialog.current_file = "pixel3d.png"
	_file_dialog.popup_centered_ratio(0.7)


func _on_file_selected(path: String) -> void:
	match _file_kind:
		"open_model":
			if path.get_extension().to_lower() != "pixel3d":
				scene.clear_parts()
				scene.anim_store.clear()
				scene.structure_changed.emit()
				scene.selection_changed.emit()
				_import_mesh(path)
				return
			var f := FileAccess.open(path, FileAccess.READ)
			if f == null:
				_say("Could not open %s" % path)
				return
			var d = JSON.parse_string(f.get_as_text())
			if d is Dictionary and scene.deserialize(d, true):
				_refresh_all_ui()
				_commit("open")
				_current_path = path
				_doc_dirty = false
				_update_title()
				for k in views:
					views[k].focus_selection()
				_say("Opened %s" % path.get_file())
			else:
				_say("Not a valid Pixel3D model.")
		"save_model":
			if _write_model(path) and _after_save.is_valid():
				var cb := _after_save
				_after_save = Callable()
				cb.call()
		"export_obj":
			if not path.ends_with(".obj"):
				path += ".obj"
			var e1: String = MeshIO.export_obj(path, scene.parts, _exp_scale.value)
			_say(e1 if e1 != "" else "Exported %s (+ .mtl). In Blender: File > Import > Wavefront (.obj)." % path.get_file())
		"export_glb":
			if not path.ends_with(".glb"):
				path += ".glb"
			var e2: String = MeshIO.export_glb(path, scene.parts, _exp_scale.value)
			_say(e2 if e2 != "" else "Exported %s. In Blender: File > Import > glTF 2.0." % path.get_file())
		"import_mesh":
			_import_mesh(path)
		"save_anim_sheet":
			_write_anim_sheet(path)
		"tex_image":
			_tex_load_file(path, false)
		"nmap_image":
			_tex_load_file(path, true)
		"save_look":
			if not path.ends_with(".p3dlook"):
				path += ".p3dlook"
			var fl := FileAccess.open(path, FileAccess.WRITE)
			if fl != null:
				fl.store_string(JSON.stringify(scene.style_to_json(), "\t"))
				_say("Saved look %s" % path.get_file())
		"load_look":
			var fo := FileAccess.open(path, FileAccess.READ)
			var ld = JSON.parse_string(fo.get_as_text()) if fo != null else null
			if ld is Dictionary:
				scene.apply_style_json(ld, false)
				_refresh_style_ui()
				_commit("look")
				_say("Loaded look %s" % path.get_file())
			else:
				_say("Not a valid look file.")
		"save_png", "save_sheet":
			if not path.ends_with(".png"):
				path += ".png"
			var img: Image = _pending_images[0]
			if _file_kind == "save_sheet":
				img = Pipeline.spritesheet(_pending_images, int(_sheet_cols.value))
			var err := img.save_png(path)
			if err == OK and _file_kind == "save_sheet":
				var cols := clampi(int(_sheet_cols.value), 1, _pending_images.size())
				var frames: Array = []
				var fw: int = _pending_images[0].get_width()
				var fh: int = _pending_images[0].get_height()
				for i in _pending_images.size():
					frames.append({"index": i, "x": (i % cols) * fw, "y": (i / cols) * fh, "w": fw, "h": fh})
				var jf := FileAccess.open(path.get_basename() + ".json", FileAccess.WRITE)
				if jf != null:
					jf.store_string(JSON.stringify({"image": path.get_file(), "frame_width": fw, "frame_height": fh,
						"columns": cols, "frames": frames}, "\t"))
			_say("Saved %s" % path.get_file() if err == OK else "Could not save PNG (error %d)." % err)


func _import_mesh(path: String) -> void:
	var was_empty: bool = scene.parts.is_empty()
	var ext := path.get_extension().to_lower()
	var parsed: Dictionary
	if ext == "obj":
		parsed = MeshIO.parse_obj(path, _zup_check.button_pressed)
	elif ext == "vox":
		parsed = MeshIO.parse_vox(path)
	elif ext == "glb" or ext == "gltf" or ext == "fbx":
		var src: Dictionary = MeshIO.open_anim_source(path, self)
		if src.has("error"):
			_say(src.error)
			return
		if src.clips.size() > 0:
			_set_clip_source(src, path)
			_bake_current_clip()
			_say("Imported with %d animation clip(s) – see the Animation tab and press Play." % src.clips.size())
			return
		MeshIO.close_anim_source(src)
		parsed = MeshIO.parse_gltf(path)
	else:
		_say("Unsupported file type (use .obj, .glb, .gltf, .fbx or .vox).")
		return
	if parsed.has("error"):
		_say(parsed.error)
		return
	var err: String = MeshIO.add_to_scene(scene, parsed.objects)
	if err != "":
		_say(err)
		return
	if was_empty:
		scene.fit_camera()
		_refresh_style_ui()
	_commit("import")
	for k in views:
		views[k].focus_selection()
	_say("Imported %d object(s) as Mesh parts." % parsed.objects.size())


func _autosave() -> void:
	var f := FileAccess.open(AUTOSAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(scene.serialize(1)))


func _load_autosave() -> bool:
	if not FileAccess.file_exists(AUTOSAVE_PATH):
		return false
	var f := FileAccess.open(AUTOSAVE_PATH, FileAccess.READ)
	if f == null:
		return false
	var d = JSON.parse_string(f.get_as_text())
	return d is Dictionary and d.has("parts") and (d.parts as Array).size() > 0 and scene.deserialize(d)


func _build_starter_model() -> void:
	scene.add_part("cylinder", {"name": "Stem", "size": Vector3(1.5, 2.5, 1.5), "position": Vector3(0, 1.25, 0),
		"color": Color("#e8d8b0"), "segments": 8})
	scene.add_part("sphere", {"name": "Cap", "size": Vector3(4.5, 2.5, 4.5), "position": Vector3(0, 3.0, 0),
		"color": Color("#c0392b"), "segments": 10, "rings": 4})
	scene.add_part("box", {"name": "Base", "size": Vector3(5, 0.5, 5), "position": Vector3(0, 0.25, 0),
		"color": Color("#3d8b4a")})
	scene.select(null)


# ============================================================ keyboard

func _unhandled_key_input(e: InputEvent) -> void:
	if not _window_visible() or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	var k := e as InputEventKey
	var cmd := k.is_command_or_control_pressed()
	# Plain (unmodified) keys must not swallow Pixelorama shortcuts such as Ctrl+E (Export)
	# and Ctrl+Shift+E (Export as): only Ctrl/Cmd combinations we know are handled below.
	var plain := not cmd and not k.alt_pressed and not k.shift_pressed
	if not plain and not (cmd and k.keycode in [KEY_S, KEY_O, KEY_N, KEY_D, KEY_Z, KEY_Y, KEY_KP_1, KEY_KP_3]):
		return
	match k.keycode:
		KEY_Q: _set_tool(0)
		KEY_W: _set_tool(1)
		KEY_E: _set_tool(2)
		KEY_R: _set_tool(3)
		KEY_F: _active_view.focus_selection()
		KEY_F2: _ask_rename()
		KEY_S:
			if cmd:
				if k.shift_pressed:
					_save_as()
				else:
					_save()
		KEY_O:
			if cmd:
				_guard(func() -> void: _open_dialog("open_model"))
		KEY_N:
			if cmd:
				_new_clicked()
		KEY_SPACE: _toggle_anim()
		KEY_V: _set_quad(not _quad_check.button_pressed)
		KEY_DELETE, KEY_BACKSPACE: _delete()
		KEY_ESCAPE: scene.select(null)
		KEY_D:
			if cmd:
				_duplicate()
		KEY_Z:
			if cmd:
				if k.shift_pressed:
					_redo()
				else:
					_undo()
		KEY_Y:
			if cmd:
				_redo()
		KEY_KP_1: edit_view.view_preset("back" if cmd else "front")
		KEY_KP_3: edit_view.view_preset("left" if cmd else "right")
		KEY_KP_7: edit_view.view_preset("top")
		KEY_KP_5: _ortho_check.button_pressed = not _ortho_check.button_pressed
		_:
			return
	get_viewport().set_input_as_handled()
