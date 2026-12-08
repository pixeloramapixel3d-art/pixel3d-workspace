extends Node
## Owns the shared World3D, the parts and the two low-res render passes:
##   pix_vp - colour pass (palette-ramp shading)
##   id_vp  - part-id + depth pass (inner outlines)
## Interactive views (EditView) create their own viewports on the same world.

const MeshBuilder = preload("res://src/Extensions/Pixel3D/Core/MeshBuilder.gd")
const MeshEdit = preload("res://src/Extensions/Pixel3D/Core/MeshEdit.gd")
const Part = preload("res://src/Extensions/Pixel3D/Core/Part.gd")
const Ramp = preload("res://src/Extensions/Pixel3D/Core/Ramp.gd")
const Shaders = preload("res://src/Extensions/Pixel3D/Core/Shaders.gd")
const TextureLib = preload("res://src/Extensions/Pixel3D/Core/TextureLib.gd")
const AnimPresets = preload("res://src/Extensions/Pixel3D/Core/AnimPresets.gd")
const CSG = preload("res://src/Extensions/Pixel3D/Core/CSG.gd")

const MAX_PARTS := 80
const LAYER_COLOR := 1
const LAYER_ID := 2
const LAYER_EDIT := 4
const CAM_DIST := 60.0

signal changed            ## anything affecting the rendered result
signal structure_changed  ## parts added / removed / renamed
signal selection_changed
signal face_selection_changed

var world := World3D.new()
var pix_vp: SubViewport
var id_vp: SubViewport
var root: Node3D
var pix_cam: Camera3D
var id_cam: Camera3D
var parts: Array = []
var selection: Array = []
var selected = null          ## primary selected part (last clicked)
var style := {}
var face_mode := false
var face_single := false
var face_part = null
var face_tris := PackedInt32Array()
var tex_lib := {}            ## texture key -> Image (prepared)
var anim_store := {}         ## part id -> baked clip frames (kept across undo)
var anim := {"preset": "None", "amp": 1.0, "selected_only": false}
var srgb_out := false        ## renderer sRGB-encodes shader output (detected by _calibrate)
var _calibrated := false
var _tex_cache := {}
var _tex_colors := {}
var _next_id := 1
var _ref_node: MeshInstance3D
var _dnear := 0.0
var _dfar := 100.0

const RAMP_KEYS := ["bands", "hue_shift", "contrast", "light_az", "light_el", "cam_az",
	"cam_el", "target", "dither_light", "dither_shadow", "res", "ppu", "light_type", "light_follow",
	"light_pos", "light_range", "light_color", "shadow_color", "light_bias"]


static func default_style() -> Dictionary:
	return {
		"res": 64, "ppu": 8.0, "cam_az": 45.0, "cam_el": 30.0, "target": Vector3(0, 1, 0),
		"bands": 4, "dither_light": 0.0, "dither_shadow": 0.0, "hue_shift": 0.5, "contrast": 1.0,
		"light_az": -40.0, "light_el": 45.0, "light_type": 0, "light_follow": true,
		"light_pos": Vector3(3, 6, 4), "light_range": 14.0, "light_color": Color.WHITE,
		"shadow_color": Color.WHITE, "light_bias": 0.0, "show_light": true,
		"outline": 1, "outline_color": Color("#14121f"), "outline_part_shade": false,
		"inner": 0, "depth_thr": 0.4, "palette_snap": false,
		"grid_step": 0.5, "rot_step": 15.0, "snap": true,
	}


func _init() -> void:
	style = default_style()
	pix_vp = _make_pass_vp()
	id_vp = _make_pass_vp()
	add_child(pix_vp)
	add_child(id_vp)
	root = Node3D.new()
	root.name = "Model"
	pix_vp.add_child(root)
	pix_cam = _make_cam(LAYER_COLOR)
	pix_vp.add_child(pix_cam)
	id_cam = _make_cam(LAYER_ID)
	id_vp.add_child(id_cam)
	_build_grid()


func _make_pass_vp() -> SubViewport:
	var vp := SubViewport.new()
	vp.world_3d = world
	vp.size = Vector2i(64, 64)
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return vp


func _make_cam(mask: int) -> Camera3D:
	var c := Camera3D.new()
	c.projection = Camera3D.PROJECTION_ORTHOGONAL
	c.keep_aspect = Camera3D.KEEP_HEIGHT
	c.cull_mask = mask
	c.current = true
	return c


# ================================================================ parts

func add_part(shape: String, props := {}) -> Object:
	if parts.size() >= MAX_PARTS:
		return null
	var p = Part.new()
	p.id = _next_id
	_next_id += 1
	p.shape = shape
	p.name = "%s %d" % [MeshBuilder.SHAPE_NAMES.get(shape, shape), p.id]
	for k in props:
		p.set(k, props[k])
	_build_nodes(p)
	parts.append(p)
	structure_changed.emit()
	changed.emit()
	return p


func remove_part(p) -> void:
	if p == null:
		return
	parts.erase(p)
	selection.erase(p)
	if p.node_color:
		p.node_color.queue_free()
	if p.node_id:
		p.node_id.queue_free()
	if selected == p:
		selected = selection.back() if selection.size() > 0 else null
		selection_changed.emit()
	if face_part == p:
		clear_face_selection()
	apply_style_all()
	structure_changed.emit()
	changed.emit()


func remove_selection() -> void:
	for p in selection.duplicate():
		parts.erase(p)
		selection.erase(p)
		if p.node_color:
			p.node_color.queue_free()
		if p.node_id:
			p.node_id.queue_free()
	selected = null
	clear_face_selection()
	apply_style_all()
	selection_changed.emit()
	structure_changed.emit()
	changed.emit()


func duplicate_part(p, do_select := true) -> Object:
	if p == null:
		return null
	var d: Dictionary = p.to_dict()
	d.erase("id")
	var n = add_part(p.shape)
	if n == null:
		return null
	n.from_dict(d)
	n.name = p.name + " copy"
	n.position += Vector3(style.grid_step * 2.0, 0, 0)
	rebuild_part(n)
	if do_select:
		select(n)
	return n


func duplicate_selection() -> void:
	var made: Array = []
	for p in selection.duplicate():
		var n = duplicate_part(p, false)
		if n != null:
			made.append(n)
	if not made.is_empty():
		set_selection(made)


## Mirror copy across the world plane perpendicular to `axis` (0=X,1=Y,2=Z).
func mirror_part(p, axis: int, do_select := true) -> Object:
	if p == null:
		return null
	var n = add_part(p.shape)
	if n == null:
		return null
	var d: Dictionary = p.to_dict()
	d.erase("id")
	n.from_dict(d)
	n.name = p.name + " mirror"
	var m := Basis.IDENTITY
	m[axis][axis] = -1.0
	var local_x := Basis.IDENTITY
	local_x[0][0] = -1.0
	var b: Basis = (m * p.get_basis() * local_x).orthonormalized()
	var e := b.get_euler(EULER_ORDER_YXZ)
	n.rotation_deg = Vector3(rad_to_deg(e.x), rad_to_deg(e.y), rad_to_deg(e.z))
	var pos: Vector3 = p.position
	pos[axis] = -pos[axis]
	n.position = pos
	if p.shape == "mesh":
		# real geometry mirror in local x (keeps the result an exact reflection)
		var mt := PackedVector3Array()
		for i in range(0, p.mesh_tris.size() - 2, 3):
			var a: Vector3 = p.mesh_tris[i]
			var bb: Vector3 = p.mesh_tris[i + 1]
			var c: Vector3 = p.mesh_tris[i + 2]
			mt.append(Vector3(-a.x, a.y, a.z))
			mt.append(Vector3(-c.x, c.y, c.z))
			mt.append(Vector3(-bb.x, bb.y, bb.z))
		n.mesh_tris = mt
	rebuild_part(n)
	if do_select:
		select(n)
	return n


func mirror_selection(axis: int) -> void:
	var made: Array = []
	for p in selection.duplicate():
		var n = mirror_part(p, axis, false)
		if n != null:
			made.append(n)
	if not made.is_empty():
		set_selection(made)


# ================================================================ selection

func select(p, additive := false) -> void:
	if p == null:
		if selection.is_empty() and selected == null:
			return
		selection.clear()
		selected = null
	elif additive:
		if selection.has(p):
			selection.erase(p)
			selected = selection.back() if selection.size() > 0 else null
		else:
			selection.append(p)
			selected = p
	else:
		if selection.size() == 1 and selected == p:
			return
		selection = [p]
		selected = p
	if face_part != null and not selection.has(face_part):
		clear_face_selection()
	selection_changed.emit()


func set_selection(arr: Array) -> void:
	selection = arr.duplicate()
	selected = selection.back() if selection.size() > 0 else null
	if face_part != null and not selection.has(face_part):
		clear_face_selection()
	selection_changed.emit()


func is_selected(p) -> bool:
	return selection.has(p)


func find_part(id: int) -> Object:
	for p in parts:
		if p.id == id:
			return p
	return null


func set_face_selection(p, tris: PackedInt32Array, additive := false) -> void:
	if additive and face_part == p:
		var have := {}
		for t in face_tris:
			have[t] = true
		for t in tris:
			if not have.has(t):
				face_tris.append(t)
	else:
		face_part = p
		face_tris = tris
	face_selection_changed.emit()


func clear_face_selection() -> void:
	if face_part == null and face_tris.is_empty():
		return
	face_part = null
	face_tris = PackedInt32Array()
	face_selection_changed.emit()


# ================================================================ nodes / style

func _build_nodes(p) -> void:
	p.mat_id = ShaderMaterial.new()
	p.mat_id.shader = Shaders.id_shader()
	p.node_color = MeshInstance3D.new()
	p.node_color.layers = LAYER_COLOR
	p.node_color.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.node_id = MeshInstance3D.new()
	p.node_id.layers = LAYER_ID
	p.node_id.material_override = p.mat_id
	p.node_id.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(p.node_color)
	root.add_child(p.node_id)
	rebuild_part(p)


func _ensure_mats(p, n: int) -> void:
	while p.mats.size() < n:
		var m := ShaderMaterial.new()
		m.shader = Shaders.color_shader()
		p.mats.append(m)
	while p.mats.size() > n:
		p.mats.pop_back()
	while p.ramps.size() > n:
		p.ramps.pop_back()


## Regenerates geometry + transform + materials for one part.
func rebuild_part(p, restyle := true) -> void:
	var pal: PackedColorArray = p.palette_colors()
	var mt: PackedVector3Array = p.mesh_tris
	if p.anim_frames.size() > 0:
		mt = p.anim_frames[p.cur_frame % p.anim_frames.size()]
	var r := MeshBuilder.build(p.shape, p.size, p.segments, p.rings, p.smooth, mt,
		p.flip, p.mesh_idx, pal.size())
	p.tris = r.tris
	p.normals = r.normals
	p.surf_pal = r.surf_pal
	_ensure_mats(p, pal.size())
	p.node_color.mesh = r.mesh
	p.node_id.mesh = r.mesh
	for s in p.surf_pal.size():
		p.node_color.set_surface_override_material(s, p.mats[p.surf_pal[s]])
	update_transform(p)
	if restyle:
		update_part_style(p)


func update_transform(p) -> void:
	var xf: Transform3D = p.get_transform()
	p.node_color.transform = xf
	p.node_id.transform = xf
	p.node_color.visible = p.visible
	p.node_id.visible = p.visible


## restyle=false skips ramp regeneration (use while dragging: only transforms change).
func part_changed(p, geometry := false, restyle := true) -> void:
	if geometry:
		rebuild_part(p, restyle)
	else:
		update_transform(p)
		if restyle:
			update_part_style(p)
	changed.emit()


func slot_of(p) -> int:
	return parts.find(p)


func update_part_style(p) -> void:
	var pal: PackedColorArray = p.palette_colors()
	_ensure_mats(p, pal.size())
	var all := PackedColorArray()
	for k in pal.size():
		var ramp := Ramp.make(pal[k], int(style.bands), float(style.hue_shift), float(style.contrast),
			style.light_color, style.shadow_color)
		all.append_array(ramp)
		var m: ShaderMaterial = p.mats[k]
		if p.ramps.size() <= k:
			p.ramps.append(PackedColorArray())
		if p.ramps[k] != ramp or m.get_shader_parameter("ramp") == null:
			p.ramps[k] = ramp
			m.set_shader_parameter("ramp", Ramp.to_texture(ramp))
		m.set_shader_parameter("bands", int(style.bands))
		m.set_shader_parameter("dither_light", float(style.dither_light))
		m.set_shader_parameter("dither_shadow", float(style.dither_shadow))
	p.ramp = all
	var use_tex: bool = p.tex_key != "" and tex_lib.has(p.tex_key)
	p.tex_cands = PackedInt32Array()
	p.tex_flat = PackedInt32Array()
	if use_tex:
		var tex := _tex_texture(p.tex_key)
		var isz: Vector2i = (tex_lib[p.tex_key] as Image).get_size()
		var r0: PackedColorArray = p.ramps[0]
		var base_i := maxi(int(style.bands) - 2, 0)
		var lb := _lum(r0[base_i].srgb_to_linear() if srgb_out else r0[base_i])
		var ratios: Array = []
		for c in r0:
			ratios.append(_lum(c.srgb_to_linear() if srgb_out else c) / maxf(lb, 0.0001))
		for tc in _tex_unique(p.tex_key):
			p.tex_flat.append(tc.r8)
			p.tex_flat.append(tc.g8)
			p.tex_flat.append(tc.b8)
			var lin := tc.srgb_to_linear() if srgb_out else tc
			for k in ratios.size():
				var oc := Color(minf(lin.r * ratios[k], 1.0), minf(lin.g * ratios[k], 1.0), minf(lin.b * ratios[k], 1.0))
				if srgb_out:
					oc = oc.linear_to_srgb()
				p.tex_cands.append(oc.r8)
				p.tex_cands.append(oc.g8)
				p.tex_cands.append(oc.b8)
		for m in p.mats:
			m.set_shader_parameter("tex", tex)
			m.set_shader_parameter("tex_size", Vector2(isz))
			m.set_shader_parameter("tex_scale", float(p.tex_scale))
			m.set_shader_parameter("tex_off", p.tex_off)
			m.set_shader_parameter("base_band", base_i)
	var use_nmap: bool = p.nmap_key != "" and tex_lib.has(p.nmap_key)
	p.mat_id.set_shader_parameter("srgb_out", srgb_out)
	for m in p.mats:
		m.set_shader_parameter("srgb_out", srgb_out)
		m.set_shader_parameter("use_tex", use_tex)
		m.set_shader_parameter("base_band", maxi(int(style.bands) - 2, 0))
		m.set_shader_parameter("use_nmap", use_nmap)
		if use_nmap:
			m.set_shader_parameter("nmap", _tex_texture(p.nmap_key))
			m.set_shader_parameter("nmap_size", Vector2((tex_lib[p.nmap_key] as Image).get_size()))
			m.set_shader_parameter("nmap_strength", float(p.nmap_strength))
	var slot := parts.find(p)
	if slot < 0:
		slot = parts.size()
	p.mat_id.set_shader_parameter("id_hi", float(51 + (slot / 10) * 22) / 255.0)
	p.mat_id.set_shader_parameter("id_lo", float(51 + (slot % 10) * 22) / 255.0)


static func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722


# ================================================================ textures

func add_texture(img: Image, is_normal := false) -> String:
	var prepared := TextureLib.prepare(img, not is_normal)
	var key := "%s%d_%d" % ["n" if is_normal else "t", hash(prepared.get_data()), prepared.get_width()]
	tex_lib[key] = prepared
	_tex_cache.erase(key)
	_tex_colors.erase(key)
	return key


func set_texture(arr: Array, key: String) -> void:
	for p in arr:
		p.tex_key = key
		update_part_style(p)
	changed.emit()


func set_normal_map(arr: Array, key: String, strength := 1.0) -> void:
	for p in arr:
		p.nmap_key = key
		p.nmap_strength = strength
		update_part_style(p)
	changed.emit()


func _tex_texture(key: String) -> ImageTexture:
	if not _tex_cache.has(key):
		_tex_cache[key] = ImageTexture.create_from_image(tex_lib[key])
	return _tex_cache[key]


func _tex_unique(key: String) -> PackedColorArray:
	if not _tex_colors.has(key):
		_tex_colors[key] = TextureLib.unique_colors(tex_lib[key])
	return _tex_colors[key]


# ================================================================ animation poses

## Poses every part for cycle position t (0..1) and optional baked-clip frame.
func set_pose(t: float, clip_frame := -1) -> void:
	if clip_frame >= 0:
		for p in parts:
			if p.anim_frames.size() > 0:
				var f: int = clip_frame % p.anim_frames.size()
				if f != p.cur_frame:
					p.cur_frame = f
					rebuild_part(p, false)
	var preset: String = anim.preset
	var sel_only: bool = anim.selected_only
	var pivot := Vector3(style.target.x, 0.0, style.target.z)
	var n := parts.size()
	for i in n:
		var p = parts[i]
		var xf: Transform3D = p.get_transform()
		if preset != "None" and (not sel_only or selection.has(p)):
			xf = AnimPresets.pose(preset, xf, p, i, n, t, float(anim.amp), pivot)
		p.node_color.transform = xf
		p.node_id.transform = xf
		p.node_color.visible = p.visible
		p.node_id.visible = p.visible


func clear_pose() -> void:
	for p in parts:
		if p.anim_frames.size() > 0 and p.cur_frame != 0:
			p.cur_frame = 0
			rebuild_part(p, false)
		update_transform(p)


func has_clip() -> bool:
	for p in parts:
		if p.anim_frames.size() > 0:
			return true
	return false


func clip_length() -> int:
	for p in parts:
		if p.anim_frames.size() > 0:
			return p.anim_frames.size()
	return 0


func apply_style_all() -> void:
	for p in parts:
		update_part_style(p)
	_apply_light(0.0)


func set_style(key: String, value) -> void:
	style[key] = value
	if key in RAMP_KEYS:
		apply_style_all()
	changed.emit()


# ================================================================ render camera

func render_transform(az_offset := 0.0) -> Transform3D:
	var az := deg_to_rad(float(style.cam_az) + az_offset)
	var el := deg_to_rad(clampf(float(style.cam_el), -89.0, 89.0))
	var dir := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az))
	var t: Vector3 = style.target
	return Transform3D(Basis.IDENTITY, t + dir * CAM_DIST).looking_at(t, Vector3.UP)


func bounds_radius() -> float:
	var r := 1.0
	if String(anim.preset) != "None" or has_clip():
		r += 3.0
	var t: Vector3 = style.target
	for p in parts:
		if p.visible:
			r = maxf(r, (p.position - t).length() + p.size.length() * 0.5)
	return r


## World-space bounds of every visible part, or an empty AABB.
func model_bounds() -> AABB:
	var have := false
	var box := AABB()
	for p in parts:
		if not p.visible:
			continue
		var xf: Transform3D = p.get_transform()
		for v in p.tris:
			var w: Vector3 = xf * v
			if not have:
				box = AABB(w, Vector3.ZERO)
				have = true
			else:
				box = box.expand(w)
	return box


## Centres the render camera on the model and picks pixels-per-unit so it fits with a margin.
func fit_camera() -> bool:
	var box := model_bounds()
	if box.size == Vector3.ZERO:
		return false
	var radius := maxf(box.size.length() * 0.5, 0.5)
	var res := float(style.res)
	style["target"] = box.get_center()
	set_style("ppu", clampf(floorf(res / (radius * 2.0 * 1.12) * 2.0) / 2.0, 1.0, 64.0))
	return true


func ortho_size() -> float:
	return float(style.res) / maxf(float(style.ppu), 0.001)


## World-space direction TOWARD the light (directional lights), for az_offset of the camera.
func light_world_dir(az_offset := 0.0) -> Vector3:
	var laz := deg_to_rad(float(style.light_az))
	var lel := deg_to_rad(float(style.light_el))
	var local := Vector3(cos(lel) * sin(laz), sin(lel), cos(lel) * cos(laz))
	if bool(style.light_follow):
		return render_transform(az_offset).basis * local
	return local


## World position of a point light for a camera az_offset (turntable keeps it camera-relative).
func light_world_pos(az_offset := 0.0) -> Vector3:
	var pos: Vector3 = style.light_pos
	if bool(style.light_follow) and az_offset != 0.0:
		var t: Vector3 = style.target
		pos = t + Basis(Vector3.UP, deg_to_rad(az_offset)) * (pos - t)
	return pos


func _apply_light(az_offset: float) -> void:
	var dir := light_world_dir(az_offset)
	var lpos := light_world_pos(az_offset)
	for p in parts:
		for m in p.mats:
			m.set_shader_parameter("light_dir", dir)
			m.set_shader_parameter("light_type", int(style.light_type))
			m.set_shader_parameter("light_pos", lpos)
			m.set_shader_parameter("light_range", float(style.light_range))
			m.set_shader_parameter("light_bias", float(style.light_bias))


func apply_render_camera(az_offset := 0.0) -> void:
	var xf := render_transform(az_offset)
	var res := clampi(int(style.res), 8, 512)
	var r := bounds_radius()
	_dnear = CAM_DIST - r - 1.0
	_dfar = CAM_DIST + r + 1.0
	for cam in [pix_cam, id_cam]:
		cam.transform = xf
		cam.size = ortho_size()
		cam.near = maxf(0.05, _dnear - 1.0)
		cam.far = _dfar + 1.0
	pix_vp.size = Vector2i(res, res)
	id_vp.size = Vector2i(res, res)
	_apply_light(az_offset)
	for p in parts:
		p.mat_id.set_shader_parameter("dnear", _dnear)
		p.mat_id.set_shader_parameter("dfar", _dfar)


func depth_range() -> Vector2:
	return Vector2(_dnear, _dfar)


## Renders the colour + id passes; returns {"color": Image, "id": Image}
## (either may be null if rendering is unavailable).
func render_passes(az_offset := 0.0) -> Dictionary:
	if not _calibrated:
		await _calibrate()
	apply_render_camera(az_offset)
	pix_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	id_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var out := {"color": null, "id": null}
	var ci := pix_vp.get_texture().get_image()
	var ii := id_vp.get_texture().get_image()
	if ci != null and not ci.is_empty():
		ci.convert(Image.FORMAT_RGBA8)
		out.color = ci
	if ii != null and not ii.is_empty():
		ii.convert(Image.FORMAT_RGBA8)
		out.id = ii
	if az_offset != 0.0:
		_apply_light(0.0)
	return out


## Renders a flat test quad once to learn whether this renderer sRGB-encodes shader output
## (Vulkan does, Compatibility stores it as-is) so ids / normals come back as exact bytes.
func _calibrate() -> void:
	_calibrated = true
	apply_render_camera(0.0)
	var q := QuadMesh.new()
	q.size = Vector2(60, 60)
	var m := ShaderMaterial.new()
	m.shader = Shaders.id_shader()
	m.set_shader_parameter("id_hi", 0.5)
	m.set_shader_parameter("dnear", 0.0)
	m.set_shader_parameter("dfar", 200.0)
	m.set_shader_parameter("srgb_out", false)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = m
	mi.layers = LAYER_ID
	mi.transform = Transform3D(render_transform().basis, style.target)
	root.add_child(mi)
	for p in parts:
		p.node_id.visible = false
	var old_near := id_cam.near
	id_cam.near = 0.05
	id_cam.far = 400.0
	id_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := id_vp.get_texture().get_image()
	mi.queue_free()
	for p in parts:
		p.node_id.visible = p.visible
	id_cam.near = old_near
	if img != null and not img.is_empty():
		var px := img.get_pixel(img.get_width() / 2, img.get_height() / 2)
		srgb_out = px.r8 > 160   # raw 0.5 -> ~128, sRGB-encoded linear 0.5 -> ~188
		print("Pixel3D: renderer output calibration -> srgb_out=", srgb_out, " (probe byte ", px.r8, ")")
	apply_style_all()


## Renders one extra pass with the colour materials: 1 = flat colours, 2 = view-space normals.
## Returns the raw image (RGBA8) or null.
func render_pass(mode: int, az_offset := 0.0) -> Image:
	if not _calibrated:
		await _calibrate()
	apply_render_camera(az_offset)
	for p in parts:
		for m in p.mats:
			m.set_shader_parameter("pass_mode", mode)
	pix_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := pix_vp.get_texture().get_image()
	for p in parts:
		for m in p.mats:
			m.set_shader_parameter("pass_mode", 0)
	if az_offset != 0.0:
		_apply_light(0.0)
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img


# ================================================================ picking

## Nearest part hit by a world-space ray: {"part", "dist", "tri"} or {}.
func pick(origin: Vector3, dir: Vector3) -> Dictionary:
	var best_d := INF
	var best = null
	var best_tri := -1
	for p in parts:
		if not p.visible:
			continue
		var inv: Transform3D = p.get_transform().affine_inverse()
		var o := inv * origin
		var d := inv.basis * dir
		var tris: PackedVector3Array = p.tris
		for i in range(0, tris.size() - 2, 3):
			var hit = Geometry3D.ray_intersects_triangle(o, d, tris[i], tris[i + 1], tris[i + 2])
			if hit != null:
				var dist: float = (hit - o).length()
				if dist < best_d:
					best_d = dist
					best = p
					best_tri = i / 3
	if best == null:
		return {}
	return {"part": best, "dist": best_d, "tri": best_tri}


# ================================================================ mesh tools

func convert_to_mesh(p) -> void:
	if p == null or p.shape == "mesh":
		return
	var ccw := MeshEdit.ccw_local(p)
	MeshEdit.rebake(p, ccw, MeshEdit.tri_idx(p, ccw.size() / 3), p.palette_colors())
	rebuild_part(p)
	structure_changed.emit()
	changed.emit()


## Extrude (dist>0) / intrude (dist<0) the picked face region straight (the face keeps its size);
## inset>0 pulls the face border inward instead. Returns "" or an error.
func extrude_faces(dist: float, inset := 0.0) -> String:
	var p = face_part
	if p == null or face_tris.is_empty():
		return "Pick a face first (turn on Face mode and click a face)."
	var ccw := MeshEdit.ccw_local(p)
	var count := ccw.size() / 3
	for t in face_tris:
		if t >= count:
			return "The face selection is out of date – pick the face again."
	var idx := MeshEdit.tri_idx(p, count)
	var res := MeshEdit.extrude(ccw, idx, face_tris, dist, inset)
	if res.tris.size() / 3 > MeshEdit.MAX_TRIS:
		return "Too many triangles (limit %d)." % MeshEdit.MAX_TRIS
	MeshEdit.rebake(p, res.tris, res.idx, p.palette_colors().duplicate())
	rebuild_part(p)
	face_tris = res.cap
	structure_changed.emit()
	face_selection_changed.emit()
	changed.emit()
	return ""


func paint_faces(c: Color) -> String:
	var p = face_part
	if p == null or face_tris.is_empty():
		return "Pick a face first (turn on Face mode and click a face)."
	var ccw := MeshEdit.ccw_local(p)
	var count := ccw.size() / 3
	var pal: PackedColorArray = p.palette_colors().duplicate()
	var idx := MeshEdit.tri_idx(p, count)
	var k := MeshEdit.palette_index(pal, c)
	for t in face_tris:
		if t < count:
			idx[t] = k
	MeshEdit.rebake(p, ccw, idx, pal)
	rebuild_part(p)
	structure_changed.emit()
	changed.emit()
	return ""


## World-space polygons of a part for boolean ops; colours mapped into the shared palette.
func _bool_polys(p, palette: PackedColorArray, col_override := -1) -> Array:
	var local := MeshEdit.ccw_local(p)
	var xf: Transform3D = p.get_transform()
	var world := PackedVector3Array()
	world.resize(local.size())
	for i in local.size():
		world[i] = xf * local[i]
	var pal: PackedColorArray = p.palette_colors()
	var map: Array = []
	for c in pal:
		map.append(MeshEdit.palette_index(palette, c))
	var pidx := MeshEdit.tri_idx(p, local.size() / 3)
	var gidx := PackedInt32Array()
	for t in pidx:
		gidx.append(map[t])
	return CSG.from_tris(world, gidx, col_override)


## Boolean between parts: the LAST selected part is the base; the others are added to it
## (op "add"), cut out of it ("subtract") or intersected with it ("intersect").
func boolean_op(op: String, keep_others := false) -> String:
	var base = selected
	if base == null or selection.size() < 2:
		return "Select two or more parts. The last one you select is the base; the others are added to / cut from it."
	var others: Array = selection.filter(func(q) -> bool: return q != base)
	var palette := PackedColorArray()
	var result: Array = _bool_polys(base, palette)
	if result.size() > CSG.MAX_DEPTH_TRIS:
		return "The base is too detailed for a boolean (%d triangles, limit %d). Use a simpler shape." % [result.size(), CSG.MAX_DEPTH_TRIS]
	# colour used for new cut faces: the base's most common colour
	var counts := {}
	for p in result:
		counts[p.col] = counts.get(p.col, 0) + 1
	var cut_col := 0
	var best := -1
	for k in counts:
		if counts[k] > best:
			best = counts[k]
			cut_col = k
	for o in others:
		var b_polys := _bool_polys(o, palette, cut_col if op == "subtract" else -1)
		if b_polys.size() > CSG.MAX_DEPTH_TRIS:
			return "'%s' is too detailed for a boolean (%d triangles, limit %d)." % [o.name, b_polys.size(), CSG.MAX_DEPTH_TRIS]
		result = CSG.apply(op, result, b_polys)
		if result.size() > CSG.MAX_DEPTH_TRIS * 3:
			return "The result became too complex. Try fewer or simpler parts."
	var out := CSG.to_tris(result)
	if out.tris.size() < 9:
		return "The result is empty."
	if out.tris.size() / 3 > MeshEdit.MAX_TRIS:
		return "The result has too many triangles (limit %d)." % MeshEdit.MAX_TRIS
	base.rotation_deg = Vector3.ZERO
	base.position = Vector3.ZERO
	MeshEdit.rebake(base, out.tris, out.idx, palette)
	rebuild_part(base)
	if not keep_others:
		for o in others:
			remove_part(o)
	select(base)
	structure_changed.emit()
	changed.emit()
	return ""


## Joins the selected parts into one mesh part (colours preserved per face).
func merge_selected() -> String:
	var sel: Array = selection.duplicate()
	if sel.size() < 2:
		return "Select two or more parts to merge (Shift/Ctrl+click)."
	var palette := PackedColorArray()
	var all_t := PackedVector3Array()
	var all_i := PackedInt32Array()
	for p in sel:
		var local := MeshEdit.ccw_local(p)
		var n := local.size() / 3
		var xf: Transform3D = p.get_transform()
		var pal: PackedColorArray = p.palette_colors()
		var map: Array = []
		for c in pal:
			map.append(MeshEdit.palette_index(palette, c))
		var pidx := MeshEdit.tri_idx(p, n)
		for v in local:
			all_t.append(xf * v)
		for t in pidx:
			all_i.append(map[t])
	if all_t.size() / 3 > MeshEdit.MAX_TRIS:
		return "Too many triangles to merge (limit %d)." % MeshEdit.MAX_TRIS
	var first = sel[0]
	var np = add_part("mesh", {"name": "Merged", "color": first.color})
	if np == null:
		return "Part limit reached."
	MeshEdit.rebake(np, all_t, all_i, palette)
	rebuild_part(np)
	for p in sel:
		remove_part(p)
	select(np)
	return ""


# ================================================================ serialisation

func style_to_json() -> Dictionary:
	var out := {}
	for k in style:
		var v = style[k]
		if v is Color:
			out[k] = v.to_html(false)
		elif v is Vector3:
			out[k] = [v.x, v.y, v.z]
		else:
			out[k] = v
	return out


## assets: 0 = model only (undo), 1 = + textures (autosave / layer), 2 = + baked clips (files)
func serialize(assets := 0) -> Dictionary:
	var arr := []
	var ids := []
	for p in parts:
		arr.append(p.to_dict())
	for p in selection:
		ids.append(p.id)
	var d := {"pixel3d": 1, "style": style_to_json(), "parts": arr,
		"selected": selected.id if selected != null else -1, "selected_ids": ids,
		"anim_settings": anim.duplicate()}
	if assets >= 1:
		var tx := {}
		for p in parts:
			for k in [p.tex_key, p.nmap_key]:
				if k != "" and tex_lib.has(k) and not tx.has(k):
					tx[k] = Marshalls.raw_to_base64((tex_lib[k] as Image).save_png_to_buffer())
		if not tx.is_empty():
			d["textures"] = tx
	if assets >= 2:
		var an := {}
		for p in parts:
			if p.anim_frames.size() > 0:
				var fr := []
				for f in p.anim_frames:
					fr.append(Marshalls.raw_to_base64((f as PackedVector3Array).to_byte_array()))
				an[str(p.id)] = fr
		if not an.is_empty():
			d["anim"] = an
	return d


## Version-safe PackedByteArray (float32 triples) -> PackedVector3Array.
static func _bytes_to_v3(b: PackedByteArray) -> PackedVector3Array:
	var f := b.to_float32_array()
	var out := PackedVector3Array()
	out.resize(f.size() / 3)
	for i in out.size():
		out[i] = Vector3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])
	return out


## Typed style dictionary from JSON (missing keys keep defaults).
static func style_from_json(s: Dictionary) -> Dictionary:
	var base := default_style()
	if s.has("dither") and not s.has("dither_light"):
		s = s.duplicate()
		s["dither_light"] = s["dither"]
		s["dither_shadow"] = s["dither"]
	for k in base:
		if s.has(k):
			var def = base[k]
			var v = s[k]
			if def is Color:
				base[k] = Color.html(str(v))
			elif def is Vector3:
				if v is Array and v.size() >= 3:
					base[k] = Vector3(float(v[0]), float(v[1]), float(v[2]))
			elif def is bool:
				base[k] = bool(v)
			elif def is int:
				base[k] = int(v)
			elif def is float:
				base[k] = float(v)
	return base


## Applies a saved look; with camera=false the camera / grid settings are kept.
func apply_style_json(s: Dictionary, camera := true) -> void:
	var incoming := style_from_json(s)
	for k in incoming:
		if not s.has(k):
			continue
		if not camera and k in ["res", "ppu", "cam_az", "cam_el", "target", "grid_step", "rot_step", "snap"]:
			continue
		style[k] = incoming[k]
	apply_style_all()
	changed.emit()


func clear_parts() -> void:
	for p in parts:
		if p.node_color:
			p.node_color.queue_free()
		if p.node_id:
			p.node_id.queue_free()
	parts.clear()
	selection.clear()
	selected = null
	face_part = null
	face_tris = PackedInt32Array()


func deserialize(d: Dictionary, reset_assets := false) -> bool:
	if not d.has("parts"):
		return false
	clear_parts()
	if reset_assets:
		tex_lib.clear()
		_tex_cache.clear()
		_tex_colors.clear()
		anim_store.clear()
	var tx = d.get("textures")
	if tx is Dictionary:
		for k in tx:
			var im := Image.new()
			if im.load_png_from_buffer(Marshalls.base64_to_raw(str(tx[k]))) == OK:
				im.convert(Image.FORMAT_RGBA8)
				tex_lib[k] = im
				_tex_cache.erase(k)
				_tex_colors.erase(k)
	var an = d.get("anim")
	if an is Dictionary:
		for k in an:
			var frames: Array = []
			for b64 in an[k]:
				frames.append(_bytes_to_v3(Marshalls.base64_to_raw(str(b64))))
			anim_store[int(k)] = frames
	var asd = d.get("anim_settings")
	if asd is Dictionary:
		for k in ["preset", "amp", "selected_only"]:
			if asd.has(k):
				anim[k] = asd[k]
	var base := style_from_json(d.get("style", {}))
	style = base
	_next_id = 1
	for pd in d.parts:
		if parts.size() >= MAX_PARTS:
			break
		var p = Part.new()
		p.from_dict(pd)
		if p.id <= 0:
			p.id = _next_id
		_next_id = maxi(_next_id, p.id + 1)
		var stored = anim_store.get(p.id)
		if stored is Array and stored.size() > 0 and (stored[0] as PackedVector3Array).size() == p.mesh_tris.size() and p.shape == "mesh":
			p.anim_frames = stored
		_build_nodes(p)
		parts.append(p)
	apply_style_all()
	for p in parts:
		update_part_style(p)
	var ids = d.get("selected_ids", [])
	if ids is Array and ids.size() > 0:
		for i in ids:
			var f = find_part(int(i))
			if f != null:
				selection.append(f)
		selected = selection.back() if selection.size() > 0 else null
	else:
		selected = find_part(int(d.get("selected", -1)))
		if selected != null:
			selection = [selected]
	structure_changed.emit()
	selection_changed.emit()
	face_selection_changed.emit()
	changed.emit()
	return true


# ================================================================ edit-only helpers

func _build_grid() -> void:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var n := 16
	for i in range(-n, n + 1):
		var major := i % 4 == 0
		var c := Color(0.42, 0.44, 0.52, 0.9) if major else Color(0.26, 0.27, 0.33, 0.8)
		if i == 0:
			continue
		verts.append(Vector3(i, 0, -n)); cols.append(c)
		verts.append(Vector3(i, 0, n)); cols.append(c)
		verts.append(Vector3(-n, 0, i)); cols.append(c)
		verts.append(Vector3(n, 0, i)); cols.append(c)
	verts.append(Vector3(-n, 0, 0)); cols.append(Color(0.9, 0.3, 0.3))
	verts.append(Vector3(n, 0, 0)); cols.append(Color(0.9, 0.3, 0.3))
	verts.append(Vector3(0, 0, -n)); cols.append(Color(0.3, 0.5, 0.95))
	verts.append(Vector3(0, 0, n)); cols.append(Color(0.3, 0.5, 0.95))
	verts.append(Vector3(0, 0, 0)); cols.append(Color(0.4, 0.9, 0.4))
	verts.append(Vector3(0, n, 0)); cols.append(Color(0.4, 0.9, 0.4))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mi := MeshInstance3D.new()
	mi.name = "Grid"
	mi.mesh = mesh
	mi.material_override = mat
	mi.layers = LAYER_EDIT
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


func set_grid_visible(v: bool) -> void:
	var g := root.get_node_or_null("Grid")
	if g:
		g.visible = v


## Shows a Pixelorama cel as a translucent blueprint plane (edit views only).
func set_reference(img: Image, ppu: float, visible_ := true) -> void:
	if _ref_node != null:
		_ref_node.queue_free()
		_ref_node = null
	if img == null or img.is_empty():
		return
	var tex := ImageTexture.create_from_image(img)
	var q := QuadMesh.new()
	q.size = Vector2(img.get_width(), img.get_height()) / maxf(ppu, 0.001)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = tex
	mat.albedo_color = Color(1, 1, 1, 0.55)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ref_node = MeshInstance3D.new()
	_ref_node.mesh = q
	_ref_node.material_override = mat
	_ref_node.layers = LAYER_EDIT
	_ref_node.position = Vector3(0, q.size.y * 0.5, -0.01)
	_ref_node.visible = visible_
	root.add_child(_ref_node)
