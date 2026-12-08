extends RefCounted
## One primitive in the model. Pure data + cached runtime nodes.

const MeshBuilder = preload("res://src/Extensions/Pixel3D/Core/MeshBuilder.gd")

var id := 0
var name := "Part"
var shape := "box"
var position := Vector3.ZERO
var rotation_deg := Vector3.ZERO
var size := Vector3(2, 2, 2)
var segments := 8
var rings := 4
var smooth := false
var color := Color("#4f8fba")
var visible := true
var flip := false                          # imported meshes: invert normals
var mesh_tris := PackedVector3Array()      # shape "mesh": triangles normalised to [-1,1]
var mesh_palette := PackedColorArray()     # per-face colours (empty = whole part uses `color`)
var mesh_idx := PackedInt32Array()         # palette index per triangle
var tex_key := ""                          # texture library key ("" = plain colour ramp)
var tex_scale := 8.0                       # texels per world unit
var tex_off := Vector2.ZERO                # texel offset
var nmap_key := ""                         # normal map library key
var nmap_strength := 1.0
var anim_frames: Array = []                # baked clip: PackedVector3Array per frame (normalised like mesh_tris)
var cur_frame := 0

# runtime (not serialised)
var node_color: MeshInstance3D
var node_id: MeshInstance3D
var mats: Array = []                       # one ShaderMaterial per palette colour
var mat_id: ShaderMaterial
var surf_pal := PackedInt32Array()
var tris := PackedVector3Array()
var normals := PackedVector3Array()
var ramp := PackedColorArray()            # concatenation of every palette ramp
var ramps: Array = []                      # PackedColorArray per palette colour
var tex_cands := PackedInt32Array()        # flat r,g,b of every colour a textured part can show
var tex_flat := PackedInt32Array()         # flat r,g,b of the texture's own colours


func palette_colors() -> PackedColorArray:
	if mesh_palette.size() > 0:
		return mesh_palette
	return PackedColorArray([color])


func get_basis() -> Basis:
	return Basis.from_euler(Vector3(deg_to_rad(rotation_deg.x), deg_to_rad(rotation_deg.y),
		deg_to_rad(rotation_deg.z)), EULER_ORDER_YXZ)


func get_transform() -> Transform3D:
	return Transform3D(get_basis(), position)


func to_dict() -> Dictionary:
	var d := {
		"id": id, "name": name, "shape": shape,
		"position": [position.x, position.y, position.z],
		"rotation": [rotation_deg.x, rotation_deg.y, rotation_deg.z],
		"size": [size.x, size.y, size.z],
		"segments": segments, "rings": rings, "smooth": smooth,
		"color": color.to_html(false), "visible": visible, "flip": flip,
	}
	if tex_key != "":
		d["tex"] = tex_key
		d["tex_scale"] = tex_scale
		d["tex_off"] = [tex_off.x, tex_off.y]
	if nmap_key != "":
		d["nmap"] = nmap_key
		d["nmap_strength"] = nmap_strength
	if shape == "mesh":
		var flat := []
		flat.resize(mesh_tris.size() * 3)
		for i in mesh_tris.size():
			flat[i * 3] = snappedf(mesh_tris[i].x, 0.0001)
			flat[i * 3 + 1] = snappedf(mesh_tris[i].y, 0.0001)
			flat[i * 3 + 2] = snappedf(mesh_tris[i].z, 0.0001)
		d["mesh"] = flat
		if mesh_palette.size() > 1:
			var pal := []
			for c in mesh_palette:
				pal.append(c.to_html(false))
			d["mesh_palette"] = pal
			d["mesh_idx"] = Array(mesh_idx)
	return d


func from_dict(d: Dictionary) -> void:
	id = int(d.get("id", id))
	name = str(d.get("name", name))
	shape = str(d.get("shape", shape))
	if not MeshBuilder.ALL_SHAPES.has(shape):
		shape = "box"
	position = _v3(d.get("position"), position)
	rotation_deg = _v3(d.get("rotation"), rotation_deg)
	size = _v3(d.get("size"), size)
	size = size.max(Vector3(0.01, 0.01, 0.01))
	segments = int(d.get("segments", segments))
	rings = int(d.get("rings", rings))
	smooth = bool(d.get("smooth", smooth))
	color = Color.html(str(d.get("color", color.to_html(false))))
	visible = bool(d.get("visible", visible))
	flip = bool(d.get("flip", flip))
	tex_key = str(d.get("tex", ""))
	nmap_key = str(d.get("nmap", ""))
	nmap_strength = clampf(float(d.get("nmap_strength", nmap_strength)), 0.0, 3.0)
	tex_scale = clampf(float(d.get("tex_scale", tex_scale)), 0.25, 256.0)
	var to = d.get("tex_off")
	if to is Array and to.size() >= 2:
		tex_off = Vector2(float(to[0]), float(to[1]))
	var m = d.get("mesh")
	if m is Array and m.size() >= 9:
		var pv := PackedVector3Array()
		for i in range(0, m.size() - 2, 3):
			pv.append(Vector3(float(m[i]), float(m[i + 1]), float(m[i + 2])))
		mesh_tris = pv
	mesh_palette = PackedColorArray()
	mesh_idx = PackedInt32Array()
	var mp = d.get("mesh_palette")
	var mi = d.get("mesh_idx")
	if mp is Array and mp.size() > 1 and mi is Array and mi.size() * 3 == mesh_tris.size():
		for h in mp:
			mesh_palette.append(Color.html(str(h)))
		for v in mi:
			mesh_idx.append(clampi(int(v), 0, mp.size() - 1))
	if shape == "mesh" and mesh_tris.size() < 3:
		shape = "box"


func copy_from(o: RefCounted) -> void:
	from_dict(o.to_dict())


static func _v3(v, fallback: Vector3) -> Vector3:
	if v is Array and v.size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return fallback
