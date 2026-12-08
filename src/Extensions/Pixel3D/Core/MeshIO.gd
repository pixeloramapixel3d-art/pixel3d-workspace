extends RefCounted
## Blender / DCC bridge. Y-up, metres-like units.
##  export: OBJ(+MTL) and GLB, one object per part, colours as materials
##  import: OBJ(+MTL) and glTF/GLB, one Mesh part per object
## Parsed objects: {"name": String, "tris": PackedVector3Array (CCW from outside),
##                  "cols": PackedColorArray (one sRGB colour per triangle)}

const MeshEdit = preload("res://src/Extensions/Pixel3D/Core/MeshEdit.gd")

const DEFAULT_COLOR := Color("#b0b0b0")


static func _safe(s: String) -> String:
	var out := ""
	for ch in s:
		out += ch if ((ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-") else "_"
	return out if out != "" else "part"


# ================================================================ export

static func export_obj(path: String, parts: Array, scale: float) -> String:
	var vis: Array = parts.filter(func(p) -> bool: return p.visible)
	if vis.is_empty():
		return "Nothing to export."
	var mtl_path := path.get_basename() + ".mtl"
	var obj := "# Pixel3D export (Y-up)\nmtllib %s\n" % mtl_path.get_file()
	var mtl := "# Pixel3D materials\n"
	var v_off := 0
	var n_off := 0
	var used := {}
	for p in vis:
		var base := _safe(p.name)
		var uname := base
		var c := 2
		while used.has(uname):
			uname = "%s_%d" % [base, c]
			c += 1
		used[uname] = true
		var xf: Transform3D = p.get_transform()
		var tris: PackedVector3Array = p.tris
		var nrm: PackedVector3Array = p.normals
		var pal: PackedColorArray = p.palette_colors()
		var count := tris.size() / 3
		var tidx := MeshEdit.tri_idx(p, count)
		obj += "o %s\n" % uname
		var vmap := {}
		var vtxt := ""
		var ntxt := ""
		var vindex := PackedInt32Array()
		vindex.resize(tris.size())
		for i in tris.size():
			var w := (xf * tris[i]) * scale
			var key := Vector3i(roundi(w.x * 10000.0), roundi(w.y * 10000.0), roundi(w.z * 10000.0))
			if not vmap.has(key):
				vmap[key] = v_off + vmap.size() + 1
				vtxt += "v %.5f %.5f %.5f\n" % [w.x, w.y, w.z]
			vindex[i] = vmap[key]
			var nn := (xf.basis * nrm[i]).normalized()
			ntxt += "vn %.4f %.4f %.4f\n" % [nn.x, nn.y, nn.z]
		obj += vtxt + ntxt
		for k in pal.size():
			var faces := ""
			for t in count:
				if tidx[t] != k:
					continue
				var i0 := t * 3
				# emitted order is clockwise; OBJ wants counter-clockwise
				faces += "f %d//%d %d//%d %d//%d\n" % [vindex[i0], n_off + i0 + 1,
					vindex[i0 + 2], n_off + i0 + 3, vindex[i0 + 1], n_off + i0 + 2]
			if faces != "":
				var mname := "%s_%d" % [uname, k] if pal.size() > 1 else uname
				obj += "usemtl %s\n%s" % [mname, faces]
				var lin: Color = pal[k].srgb_to_linear()
				mtl += "newmtl %s\nKd %.4f %.4f %.4f\nKa 0 0 0\nKs 0 0 0\nNs 10\nd 1\nillum 1\n\n" % [
					mname, lin.r, lin.g, lin.b]
		v_off += vmap.size()
		n_off += tris.size()
	var fo := FileAccess.open(path, FileAccess.WRITE)
	if fo == null:
		return "Could not write %s" % path
	fo.store_string(obj)
	fo.close()
	var fm := FileAccess.open(mtl_path, FileAccess.WRITE)
	if fm == null:
		return "Could not write %s" % mtl_path
	fm.store_string(mtl)
	fm.close()
	return ""


static func export_glb(path: String, parts: Array, scale: float) -> String:
	if not ClassDB.class_exists("GLTFDocument"):
		return "This Godot build has no glTF support – use OBJ export instead."
	var vis: Array = parts.filter(func(p) -> bool: return p.visible)
	if vis.is_empty():
		return "Nothing to export."
	var root := Node3D.new()
	root.name = "Pixel3D"
	for p in vis:
		var src: ArrayMesh = p.node_color.mesh
		if src == null:
			continue
		var mesh: ArrayMesh = src.duplicate()
		var pal: PackedColorArray = p.palette_colors()
		for s in mesh.get_surface_count():
			var m := StandardMaterial3D.new()
			m.albedo_color = pal[p.surf_pal[s]] if s < p.surf_pal.size() else p.color
			m.roughness = 1.0
			m.metallic = 0.0
			mesh.surface_set_material(s, m)
		var mi := MeshInstance3D.new()
		mi.name = _safe(p.name)
		mi.mesh = mesh
		mi.transform = Transform3D(p.get_basis().scaled(Vector3.ONE * scale), p.position * scale)
		root.add_child(mi)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_scene(root, state)
	if err == OK:
		err = doc.write_to_filesystem(state, path)
	root.free()
	return "" if err == OK else "glTF export failed (error %d)." % err


# ================================================================ import

static func parse_obj(path: String, z_up: bool) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "Could not open the file."}
	var text := f.get_as_text().replace("\t", " ").replace("\r", "")
	var verts := PackedVector3Array()
	var mats := {}
	var objects: Array = []
	var cur := _new_obj(path.get_file().get_basename())
	var col := DEFAULT_COLOR
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var tok := line.split(" ", false)
		var rest := line.substr(tok[0].length()).strip_edges()
		match tok[0]:
			"mtllib":
				mats.merge(_parse_mtl(path.get_base_dir().path_join(rest)))
			"o", "g":
				if cur.tris.size() > 0:
					objects.append(cur)
					cur = _new_obj(rest if rest != "" else "Mesh")
				elif rest != "":
					cur.name = rest
			"usemtl":
				col = mats.get(rest, col)
			"v":
				if tok.size() >= 4:
					var x := tok[1].to_float()
					var y := tok[2].to_float()
					var z := tok[3].to_float()
					verts.append(Vector3(x, z, -y) if z_up else Vector3(x, y, z))
			"f":
				var ids: Array = []
				for k in range(1, tok.size()):
					var vi := tok[k].split("/")[0].to_int()
					var ix := verts.size() + vi if vi < 0 else vi - 1
					if ix < 0 or ix >= verts.size():
						ids.clear()
						break
					ids.append(ix)
				for k in range(1, ids.size() - 1):
					cur.tris.append(verts[ids[0]])
					cur.tris.append(verts[ids[k]])
					cur.tris.append(verts[ids[k + 1]])
					cur.cols.append(col)
	if cur.tris.size() > 0:
		objects.append(cur)
	if objects.is_empty():
		return {"error": "The OBJ file has no faces."}
	return {"objects": objects}


static func _new_obj(n: String) -> Dictionary:
	return {"name": n, "tris": PackedVector3Array(), "cols": PackedColorArray()}


static func _parse_mtl(path: String) -> Dictionary:
	var out := {}
	if not FileAccess.file_exists(path):
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	var name_ := ""
	for raw in f.get_as_text().replace("\t", " ").replace("\r", "").split("\n"):
		var line := raw.strip_edges()
		var tok := line.split(" ", false)
		if tok.size() < 2:
			continue
		if tok[0] == "newmtl":
			name_ = line.substr(6).strip_edges()
		elif tok[0] == "Kd" and tok.size() >= 4 and name_ != "":
			var c := Color(tok[1].to_float(), tok[2].to_float(), tok[3].to_float())
			out[name_] = c.linear_to_srgb()
	return out


## Loads a glTF / GLB / FBX file into a Node tree. {"root": Node} or {"error": String}.
static func _load_scene(path: String) -> Dictionary:
	var ext := path.get_extension().to_lower()
	var doc
	var state
	if ext == "fbx":
		if not ClassDB.class_exists("FBXDocument"):
			return {"error": "This Pixelorama build can't read FBX. Export your model as GLB or OBJ from Blender."}
		doc = ClassDB.instantiate("FBXDocument")
		state = ClassDB.instantiate("FBXState")
	else:
		if not ClassDB.class_exists("GLTFDocument"):
			return {"error": "This Godot build has no glTF support – use OBJ instead."}
		doc = GLTFDocument.new()
		state = GLTFState.new()
	var err: int = doc.append_from_file(path, state)
	if err != OK:
		return {"error": "Could not read the file (error %d)." % err}
	var root: Node = doc.generate_scene(state)
	if root == null:
		return {"error": "The file has no scene."}
	return {"root": root}


static func parse_gltf(path: String) -> Dictionary:
	var loaded := _load_scene(path)
	if loaded.has("error"):
		return loaded
	var root: Node = loaded.root
	var objects: Array = []
	_walk(root, Transform3D.IDENTITY, objects)
	root.free()
	if objects.is_empty():
		return {"error": "The glTF file has no triangle meshes."}
	return {"objects": objects}


static func _walk(node: Node, xf: Transform3D, objects: Array) -> void:
	var local := xf
	if node is Node3D:
		local = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		var obj := _new_obj(str(mi.name))
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var ix = arrays[Mesh.ARRAY_INDEX]
			var col := DEFAULT_COLOR
			var mat := mi.get_active_material(s)
			if mat == null:
				mat = mi.mesh.surface_get_material(s)
			if mat is BaseMaterial3D:
				col = (mat as BaseMaterial3D).albedo_color
				col.a = 1.0
			var tri_list := PackedInt32Array()
			if ix != null and (ix as PackedInt32Array).size() > 0:
				tri_list = ix
			else:
				tri_list.resize(v.size())
				for i in v.size():
					tri_list[i] = i
			for i in range(0, tri_list.size() - 2, 3):
				# Godot meshes are clockwise from outside; store counter-clockwise
				obj.tris.append(local * v[tri_list[i]])
				obj.tris.append(local * v[tri_list[i + 2]])
				obj.tris.append(local * v[tri_list[i + 1]])
				obj.cols.append(col)
		if obj.tris.size() > 0:
			objects.append(obj)
	for c in node.get_children():
		_walk(c, local, objects)


## Adds parsed objects to the scene as Mesh parts (auto-scaled, centred, on the ground).
static func add_to_scene(scene, objects: Array) -> String:
	var total := 0
	for o in objects:
		total += o.tris.size() / 3
	if total == 0:
		return "No triangles found."
	if total > MeshEdit.MAX_TRIS:
		return "The mesh has %d triangles (limit %d). Decimate it in Blender first (Decimate modifier)." % [total, MeshEdit.MAX_TRIS]
	if scene.parts.size() + objects.size() > scene.MAX_PARTS:
		return "Not enough free part slots (limit %d)." % scene.MAX_PARTS
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for o in objects:
		for v in o.tris:
			mn = mn.min(v)
			mx = mx.max(v)
	var ext := mx - mn
	var maxdim := maxf(ext.x, maxf(ext.y, ext.z))
	var s := 1.0
	if maxdim < 1.0 or maxdim > 12.0:
		s = 4.0 / maxf(maxdim, 0.0001)
	var shift := Vector3((mn.x + mx.x) * 0.5 * s, mn.y * s, (mn.z + mx.z) * 0.5 * s)
	var made: Array = []
	for o in objects:
		var tris := PackedVector3Array()
		for v in o.tris:
			tris.append(v * s - shift)
		var palette := PackedColorArray()
		var idx := PackedInt32Array()
		for c in o.cols:
			idx.append(MeshEdit.palette_index(palette, c))
		var np = scene.add_part("mesh", {"name": o.name, "color": palette[0]})
		if np == null:
			break
		MeshEdit.rebake(np, tris, idx, palette)
		scene.rebuild_part(np)
		made.append(np)
	if made.is_empty():
		return "Could not create parts."
	scene.set_selection(made)
	return ""


# ================================================================ animation clips

## Opens a glTF/GLB/FBX in a hidden viewport so its AnimationPlayer can be sampled.
## Returns {"host", "root", "clips": [{name, player, length}], "meshes": [MeshInstance3D]} or {"error"}.
static func open_anim_source(path: String, host_parent: Node) -> Dictionary:
	var loaded := _load_scene(path)
	if loaded.has("error"):
		return loaded
	var root: Node = loaded.root
	var host := SubViewport.new()
	host.own_world_3d = true
	host.size = Vector2i(2, 2)
	host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	host_parent.add_child(host)
	host.add_child(root)
	var clips: Array = []
	for pl in root.find_children("*", "AnimationPlayer", true, false):
		var player := pl as AnimationPlayer
		for nm in player.get_animation_list():
			if str(nm) != "RESET":
				clips.append({"name": str(nm), "player": player, "length": player.get_animation(nm).length})
	var meshes: Array = []
	for m in root.find_children("*", "MeshInstance3D", true, false):
		if (m as MeshInstance3D).mesh != null:
			meshes.append(m)
	return {"host": host, "root": root, "clips": clips, "meshes": meshes}


static func close_anim_source(src: Dictionary) -> void:
	if src.has("host") and is_instance_valid(src.host):
		(src.host as Node).queue_free()


## Samples a clip at n evenly spaced times. Returns {"objects": [{name, cols, frames: [PackedVector3Array world CCW]}]}.
static func bake_clip(src: Dictionary, clip_idx: int, n: int) -> Dictionary:
	if src.clips.is_empty():
		return {"error": "The file has no animations."}
	clip_idx = clampi(clip_idx, 0, src.clips.size() - 1)
	var entry: Dictionary = src.clips[clip_idx]
	var player: AnimationPlayer = entry.player
	var length := maxf(float(entry.length), 0.001)
	var sks: Array = src.root.find_children("*", "Skeleton3D", true, false)
	var objs: Array = []
	for mi in src.meshes:
		objs.append({"name": str(mi.name), "tris": PackedVector3Array(), "cols": PackedColorArray(),
			"frames": [], "mi": mi})
	player.play(entry.name)
	for f in n:
		player.seek(length * float(f) / float(n), true)
		for sk in sks:
			(sk as Skeleton3D).force_update_all_bone_transforms()
		for o in objs:
			var cols := PackedColorArray()
			var fr := _frame_tris(o.mi, cols)
			if f == 0:
				o.cols = cols
			o.frames.append(fr)
	player.stop()
	var keep: Array = []
	for o in objs:
		if o.frames[0].size() >= 3:
			o.erase("mi")
			keep.append(o)
	if keep.is_empty():
		return {"error": "The animated file has no triangle meshes."}
	return {"objects": keep}


## World-space CCW triangles of one mesh instance in its current pose (CPU skinning).
static func _frame_tris(mi: MeshInstance3D, cols_out: PackedColorArray) -> PackedVector3Array:
	var out := PackedVector3Array()
	var mesh := mi.mesh
	if mesh == null:
		return out
	var skin: Skin = mi.skin
	var sk: Skeleton3D = null
	if skin != null and not mi.skeleton.is_empty():
		sk = mi.get_node_or_null(mi.skeleton) as Skeleton3D
	var skin_mats: Array = []
	if sk != null and skin != null:
		for k in skin.get_bind_count():
			var bi := skin.get_bind_bone(k)
			if bi < 0:
				bi = sk.find_bone(skin.get_bind_name(k))
			skin_mats.append(sk.get_bone_global_pose(bi) * skin.get_bind_pose(k) if bi >= 0 else Transform3D.IDENTITY)
	var world: Transform3D = sk.global_transform if sk != null else mi.global_transform
	for s in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arrays := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones = arrays[Mesh.ARRAY_BONES]
		var weights = arrays[Mesh.ARRAY_WEIGHTS]
		var stride := 8 if (mesh.surface_get_format(s) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS) != 0 else 4
		var skinned: bool = sk != null and bones != null and weights != null and weights.size() >= v.size() * stride
		var pos := PackedVector3Array()
		pos.resize(v.size())
		for i in v.size():
			if skinned:
				var acc := Vector3.ZERO
				var wsum := 0.0
				for j in stride:
					var w: float = weights[i * stride + j]
					if w > 0.0:
						var bi: int = bones[i * stride + j]
						if bi < skin_mats.size():
							acc += (skin_mats[bi] * v[i]) * w
							wsum += w
				pos[i] = world * (acc / wsum if wsum > 0.0 else v[i])
			else:
				pos[i] = mi.global_transform * v[i]
		var col := DEFAULT_COLOR
		var mat := mi.get_active_material(s)
		if mat == null:
			mat = mesh.surface_get_material(s)
		if mat is BaseMaterial3D:
			col = (mat as BaseMaterial3D).albedo_color
			col.a = 1.0
		var ix = arrays[Mesh.ARRAY_INDEX]
		var tri_list := PackedInt32Array()
		if ix != null and (ix as PackedInt32Array).size() > 0:
			tri_list = ix
		else:
			tri_list.resize(v.size())
			for i in v.size():
				tri_list[i] = i
		for i in range(0, tri_list.size() - 2, 3):
			out.append(pos[tri_list[i]])
			out.append(pos[tri_list[i + 2]])
			out.append(pos[tri_list[i + 1]])
			cols_out.append(col)
	return out


## Adds baked-clip objects as animated Mesh parts. Returns "" or an error message.
static func add_animated_to_scene(scene, objs: Array) -> String:
	var total := 0
	for o in objs:
		total += o.frames[0].size() / 3
	if total > MeshEdit.MAX_TRIS:
		return "The animated mesh has %d triangles (limit %d). Decimate it in Blender first." % [total, MeshEdit.MAX_TRIS]
	if scene.parts.size() + objs.size() > scene.MAX_PARTS:
		return "Not enough free part slots (limit %d)." % scene.MAX_PARTS
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for o in objs:
		for v in o.frames[0]:
			mn = mn.min(v)
			mx = mx.max(v)
	var ext := mx - mn
	var maxdim := maxf(ext.x, maxf(ext.y, ext.z))
	var sc := 1.0
	if maxdim < 1.0 or maxdim > 12.0:
		sc = 4.0 / maxf(maxdim, 0.0001)
	var shift := Vector3((mn.x + mx.x) * 0.5 * sc, mn.y * sc, (mn.z + mx.z) * 0.5 * sc)
	var made: Array = []
	for o in objs:
		var f0 := PackedVector3Array()
		for v in o.frames[0]:
			f0.append(v * sc - shift)
		var palette := PackedColorArray()
		var idx := PackedInt32Array()
		for c in o.cols:
			idx.append(MeshEdit.palette_index(palette, c))
		var np = scene.add_part("mesh", {"name": o.name, "color": palette[0]})
		if np == null:
			break
		MeshEdit.rebake(np, f0, idx, palette)
		var c0: Vector3 = np.position
		var h: Vector3 = np.size * 0.5
		var norm: Array = []
		for fr in o.frames:
			var nf := PackedVector3Array()
			nf.resize(fr.size())
			for i in fr.size():
				var q: Vector3 = fr[i] * sc - shift - c0
				nf[i] = Vector3(q.x / h.x, q.y / h.y, q.z / h.z)
			norm.append(nf)
		np.anim_frames = norm
		np.cur_frame = 0
		scene.anim_store[np.id] = norm
		scene.rebuild_part(np)
		made.append(np)
	if made.is_empty():
		return "Could not create parts."
	scene.set_selection(made)
	return ""


# ================================================================ MagicaVoxel (.vox)

## Voxel faces as one object (Y-up). Colours come from the file palette (max 24 distinct kept).
static func parse_vox(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "Could not open the file."}
	var b := f.get_buffer(f.get_length())
	if b.size() < 20 or b.slice(0, 4).get_string_from_ascii() != "VOX ":
		return {"error": "Not a MagicaVoxel (.vox) file."}
	var pal := PackedColorArray()
	for i in 256:
		pal.append(Color.from_hsv(float(i) / 256.0, 0.55, 0.9))
	var voxels := {}
	var got_model := false
	var pos := 8
	var stack: Array = []
	while pos + 12 <= b.size():
		var id := b.slice(pos, pos + 4).get_string_from_ascii()
		var csize := b.decode_s32(pos + 4)
		var kids := b.decode_s32(pos + 8)
		var cpos := pos + 12
		if id == "XYZI" and not got_model:
			var n := b.decode_s32(cpos)
			for i in n:
				var o := cpos + 4 + i * 4
				voxels[Vector3i(b[o], b[o + 1], b[o + 2])] = b[o + 3]
			got_model = true
		elif id == "RGBA":
			for i in 255:
				var o := cpos + i * 4
				pal[i + 1] = Color8(b[o], b[o + 1], b[o + 2])
		if id == "MAIN":
			pos = cpos  # descend into children
		else:
			pos = cpos + csize + kids
	if voxels.is_empty():
		return {"error": "The .vox file has no voxels."}
	# limit colours
	var used := {}
	for k in voxels:
		used[voxels[k]] = true
	var remap := {}
	if used.size() > 24:
		for i in used:
			var c: Color = pal[i]
			remap[i] = Color(roundf(c.r * 2.0) / 2.0, roundf(c.g * 2.0) / 2.0, roundf(c.b * 2.0) / 2.0)
	var dirs := [
		[Vector3i(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)],
		[Vector3i(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)],
		[Vector3i(0, 1, 0), Vector3(0, 0, 1), Vector3(1, 0, 0)],
		[Vector3i(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)],
		[Vector3i(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)],
		[Vector3i(0, 0, -1), Vector3(0, 1, 0), Vector3(1, 0, 0)],
	]
	var obj := _new_obj(path.get_file().get_basename())
	for k in voxels:
		var ci: int = voxels[k]
		var col: Color = remap.get(ci, pal[ci])
		for d in dirs:
			var nb: Vector3i = k + (d[0] as Vector3i)
			if voxels.has(nb):
				continue
			var base := Vector3(k)
			if d[0].x + d[0].y + d[0].z > 0:
				base += Vector3(d[0])
			var u: Vector3 = d[1]
			var v: Vector3 = d[2]
			var c0 := _zup(base)
			var c1 := _zup(base + u)
			var c2 := _zup(base + u + v)
			var c3 := _zup(base + v)
			obj.tris.append_array(PackedVector3Array([c0, c1, c2, c0, c2, c3]))
			obj.cols.append(col)
			obj.cols.append(col)
		if obj.tris.size() / 3 > MeshEdit.MAX_TRIS * 2:
			return {"error": "The voxel model is too large (more than %d faces). Use a smaller model." % MeshEdit.MAX_TRIS}
	return {"objects": [obj]}


static func _zup(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)
