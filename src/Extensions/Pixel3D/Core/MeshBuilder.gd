extends RefCounted
## Procedural primitive meshes. Shapes are generated in a [-1,1] bounding box,
## scaled to size/2, then oriented and given flat or smooth normals.

const SHAPES := ["box", "wedge", "cylinder", "cone", "pyramid", "sphere"]
const ALL_SHAPES := ["box", "wedge", "cylinder", "cone", "pyramid", "sphere", "mesh"]
const SHAPE_NAMES := {"box": "Box", "wedge": "Wedge", "cylinder": "Cylinder",
	"cone": "Cone", "pyramid": "Pyramid", "sphere": "Sphere", "mesh": "Mesh"}


## Returns {"mesh": ArrayMesh, "tris": PackedVector3Array, "normals": PackedVector3Array,
##           "surf_pal": PackedInt32Array}  (palette index used by each surface)
## `mesh_tris` (shape "mesh"): triangles normalised to the [-1,1] box, counter-clockwise
## seen from outside (OBJ convention). `flip` inverts such an imported mesh.
static func build(shape: String, size: Vector3, segments: int, rings: int, smooth: bool,
		mesh_tris := PackedVector3Array(), flip := false, mesh_idx := PackedInt32Array(),
		n_pal := 1) -> Dictionary:
	var tris: Array = []  # each: [a, b, c, smooth_flag]
	segments = clampi(segments, 3, 24)
	rings = clampi(rings, 2, 16)
	if shape == "mesh" and mesh_tris.size() >= 3:
		var half_m := size * 0.5
		for i in range(0, mesh_tris.size() - 2, 3):
			tris.append([mesh_tris[i] * half_m, mesh_tris[i + 1] * half_m, mesh_tris[i + 2] * half_m, smooth])
		return _finalize(tris, Vector3.ZERO, true, flip, mesh_idx, n_pal)
	match shape:
		"wedge": _wedge(tris)
		"cylinder": _cylinder(tris, segments, smooth)
		"cone": _cone(tris, segments, smooth)
		"pyramid": _cone(tris, 4, false)
		"sphere": _sphere(tris, segments, rings, smooth)
		_: _box(tris)
	var half := size * 0.5
	var interior := Vector3.ZERO
	var count := 0
	for t in tris:
		for k in 3:
			t[k] = t[k] * half
			interior += t[k]
			count += 1
	interior /= float(maxi(count, 1))
	return _finalize(tris, interior)


static func _finalize(tris: Array, interior: Vector3, trust_winding := false, flip := false,
		mesh_idx := PackedInt32Array(), n_pal := 1) -> Dictionary:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var accum := {}
	var face_n: Array = []
	for t in tris:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-12:
			if trust_winding:
				face_n.append(Vector3.UP)  # keep index alignment with the source triangles
			else:
				face_n.append(null)
			continue
		n = n.normalized()
		if trust_winding:
			# input is counter-clockwise from outside: outward normal = n, emit clockwise
			if flip:
				n = -n
			else:
				var tmp2: Vector3 = t[1]
				t[1] = t[2]
				t[2] = tmp2
		else:
			var outward := (a + b + c) / 3.0 - interior
			if n.dot(outward) < 0.0:
				# already clockwise seen from outside (Godot's front face); outward normal is -n
				n = -n
			else:
				var tmp: Vector3 = t[1]
				t[1] = t[2]
				t[2] = tmp
		face_n.append(n)
		if t[3]:
			for k in 3:
				var key := _key(t[k])
				accum[key] = accum.get(key, Vector3.ZERO) + n
	for i in tris.size():
		var t: Array = tris[i]
		var n = face_n[i]
		if n == null:
			continue
		for k in 3:
			verts.append(t[k])
			if t[3]:
				var s: Vector3 = accum[_key(t[k])]
				normals.append(s.normalized() if s.length_squared() > 1e-12 else n)
			else:
				normals.append(n)
	var mesh := ArrayMesh.new()
	var surf_pal := PackedInt32Array()
	if n_pal > 1 and mesh_idx.size() * 3 == verts.size():
		for k in n_pal:
			var sv := PackedVector3Array()
			var sn := PackedVector3Array()
			for i in mesh_idx.size():
				if mesh_idx[i] == k:
					for j in 3:
						sv.append(verts[i * 3 + j])
						sn.append(normals[i * 3 + j])
			if sv.size() > 0:
				var arr := []
				arr.resize(Mesh.ARRAY_MAX)
				arr[Mesh.ARRAY_VERTEX] = sv
				arr[Mesh.ARRAY_NORMAL] = sn
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
				surf_pal.append(k)
	if mesh.get_surface_count() == 0:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		surf_pal.append(0)
	return {"mesh": mesh, "tris": verts, "normals": normals, "surf_pal": surf_pal}


static func _key(v: Vector3) -> Vector3i:
	return Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))


static func _tri(tris: Array, a: Vector3, b: Vector3, c: Vector3, smooth := false) -> void:
	tris.append([a, b, c, smooth])


static func _quad(tris: Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, smooth := false) -> void:
	_tri(tris, a, b, c, smooth)
	_tri(tris, a, c, d, smooth)


static func _box(tris: Array) -> void:
	_quad(tris, Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(1, 1, 1), Vector3(-1, 1, 1))
	_quad(tris, Vector3(1, -1, -1), Vector3(-1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1))
	_quad(tris, Vector3(1, -1, 1), Vector3(1, -1, -1), Vector3(1, 1, -1), Vector3(1, 1, 1))
	_quad(tris, Vector3(-1, -1, -1), Vector3(-1, -1, 1), Vector3(-1, 1, 1), Vector3(-1, 1, -1))
	_quad(tris, Vector3(-1, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, -1), Vector3(-1, 1, -1))
	_quad(tris, Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, -1, 1), Vector3(-1, -1, 1))


## Ramp rising toward -z (back); low edge at the front (+z).
static func _wedge(tris: Array) -> void:
	var b0 := Vector3(-1, -1, -1)
	var b1 := Vector3(1, -1, -1)
	var b2 := Vector3(1, -1, 1)
	var b3 := Vector3(-1, -1, 1)
	var t0 := Vector3(-1, 1, -1)
	var t1 := Vector3(1, 1, -1)
	_quad(tris, b0, b1, b2, b3)
	_quad(tris, b0, b1, t1, t0)
	_quad(tris, t0, t1, b2, b3)
	_tri(tris, b0, t0, b3)
	_tri(tris, b1, b2, t1)


## Polygon points; even counts get flat sides on the axes. Normalised to fill [-1,1].
static func _ring(segments: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var off := PI / float(segments) if segments % 2 == 0 else 0.0
	var mx := 0.0
	var mz := 0.0
	for i in segments:
		var a := off + TAU * float(i) / float(segments)
		var p := Vector2(cos(a), sin(a))
		pts.append(p)
		mx = maxf(mx, absf(p.x))
		mz = maxf(mz, absf(p.y))
	for i in pts.size():
		pts[i] = Vector2(pts[i].x / mx, pts[i].y / mz)
	return pts


static func _cylinder(tris: Array, segments: int, smooth: bool) -> void:
	var r := _ring(segments)
	for i in segments:
		var p := r[i]
		var q := r[(i + 1) % segments]
		var a := Vector3(p.x, -1, p.y)
		var b := Vector3(q.x, -1, q.y)
		var c := Vector3(q.x, 1, q.y)
		var d := Vector3(p.x, 1, p.y)
		_quad(tris, a, b, c, d, smooth)
		_tri(tris, Vector3(0, 1, 0), d, c)
		_tri(tris, Vector3(0, -1, 0), a, b)


static func _cone(tris: Array, segments: int, smooth: bool) -> void:
	var r := _ring(segments)
	var apex := Vector3(0, 1, 0)
	for i in segments:
		var p := r[i]
		var q := r[(i + 1) % segments]
		var a := Vector3(p.x, -1, p.y)
		var b := Vector3(q.x, -1, q.y)
		_tri(tris, apex, a, b, smooth)
		_tri(tris, Vector3(0, -1, 0), a, b)


static func _sphere(tris: Array, segments: int, rings: int, smooth: bool) -> void:
	var ring_pts := _ring(segments)
	var rows: Array = []
	for r in rings + 1:
		var phi := PI * float(r) / float(rings)
		var y := cos(phi)
		var rad := sin(phi)
		var row := PackedVector3Array()
		if r == 0 or r == rings:
			row.append(Vector3(0, y, 0))
		else:
			for i in segments:
				row.append(Vector3(ring_pts[i].x * rad, y, ring_pts[i].y * rad))
		rows.append(row)
	for r in rings:
		var top: PackedVector3Array = rows[r]
		var bot: PackedVector3Array = rows[r + 1]
		for i in segments:
			var j := (i + 1) % segments
			if r == 0:
				_tri(tris, top[0], bot[i], bot[j], smooth)
			elif r == rings - 1:
				_tri(tris, top[i], bot[0], top[j], smooth)
			else:
				_quad(tris, top[i], bot[i], bot[j], top[j], smooth)
