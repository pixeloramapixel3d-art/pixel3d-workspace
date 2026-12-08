extends RefCounted
## Triangle-mesh editing: face regions, extrude / intrude / inset, convert, merge, paint.
## All geometry here is "CCW local": counter-clockwise seen from outside, already scaled
## by the part size (the same space as Part.tris after swapping b/c).

const MAX_TRIS := 8000


static func key(v: Vector3) -> Vector3i:
	return Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))


## Part.tris is emitted clockwise (Godot front faces); convert to CCW-from-outside.
static func ccw_local(p) -> PackedVector3Array:
	var out := PackedVector3Array()
	var t: PackedVector3Array = p.tris
	out.resize(t.size())
	for i in range(0, t.size() - 2, 3):
		out[i] = t[i]
		out[i + 1] = t[i + 2]
		out[i + 2] = t[i + 1]
	return out


static func tri_normal(a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var n := (b - a).cross(c - a)
	return n.normalized() if n.length_squared() > 1e-12 else Vector3.ZERO


## Per-triangle palette index array (zeros when the part has a single colour).
static func tri_idx(p, count: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	if p.mesh_palette.size() > 1 and p.mesh_idx.size() == count:
		idx = p.mesh_idx.duplicate()
	else:
		idx.resize(count)
	return idx


## Connected, coplanar triangles around `start` (or just `start` when single).
static func region(tris: PackedVector3Array, start: int, single: bool) -> PackedInt32Array:
	var n := tris.size() / 3
	var out := PackedInt32Array()
	if start < 0 or start >= n:
		return out
	if single:
		out.append(start)
		return out
	var normals: Array = []
	var vid := {}
	var edges := {}  # undirected edge -> [tri,...]
	for i in n:
		var a := tris[i * 3]
		var b := tris[i * 3 + 1]
		var c := tris[i * 3 + 2]
		normals.append(tri_normal(a, b, c))
		var ids := []
		for v in [a, b, c]:
			var k := key(v)
			if not vid.has(k):
				vid[k] = vid.size()
			ids.append(vid[k])
		for e in 3:
			var u: int = ids[e]
			var w: int = ids[(e + 1) % 3]
			var ek: int = mini(u, w) * 1000003 + maxi(u, w)
			if not edges.has(ek):
				edges[ek] = []
			edges[ek].append(i)
	var n0: Vector3 = normals[start]
	if n0 == Vector3.ZERO:
		out.append(start)
		return out
	var seen := {start: true}
	var queue := [start]
	var plane_d := n0.dot(tris[start * 3])
	while not queue.is_empty():
		var cur: int = queue.pop_back()
		out.append(cur)
		var ids2 := []
		for v in [tris[cur * 3], tris[cur * 3 + 1], tris[cur * 3 + 2]]:
			ids2.append(vid[key(v)])
		for e in 3:
			var u2: int = ids2[e]
			var w2: int = ids2[(e + 1) % 3]
			var ek2: int = mini(u2, w2) * 1000003 + maxi(u2, w2)
			for nb in edges[ek2]:
				if seen.has(nb):
					continue
				var nn: Vector3 = normals[nb]
				if nn.dot(n0) > 0.9995 and absf(nn.dot(tris[nb * 3]) - plane_d) < 0.01:
					seen[nb] = true
					queue.append(nb)
	return out


## Extrudes (dist>0) or intrudes (dist<0) a face region straight along its normal.
## inset>0 additionally pulls the region's border inward by that constant width (an inset);
## extrude/intrude themselves never change the face size.
## Returns {"tris", "idx", "cap": PackedInt32Array (indices of the new cap triangles)}
static func extrude(tris: PackedVector3Array, idx: PackedInt32Array, reg: PackedInt32Array,
		dist: float, inset := 0.0) -> Dictionary:
	var in_region := {}
	for r in reg:
		in_region[r] = true
	var nsum := Vector3.ZERO
	for r in reg:
		var a := tris[r * 3]
		var b := tris[r * 3 + 1]
		var c := tris[r * 3 + 2]
		nsum += (b - a).cross(c - a)
	var n := nsum.normalized() if nsum.length_squared() > 1e-12 else Vector3.UP
	# boundary edges (directed edge whose reverse is not in the region)
	var directed := {}
	for r in reg:
		for e in 3:
			var u := tris[r * 3 + e]
			var w := tris[r * 3 + (e + 1) % 3]
			directed[[key(u), key(w)]] = [u, w, r]
	var boundary: Array = []
	for dk in directed:
		if not directed.has([dk[1], dk[0]]):
			boundary.append(directed[dk])
	# per-vertex inward offset (miter) for insets; interior vertices stay in the plane
	var offs := {}
	if inset > 0.0:
		var inward := {}  # vertex key -> [inward normals of its border edges]
		for e in boundary:
			var dir: Vector3 = (e[1] - e[0]).normalized()
			var inn := n.cross(dir).normalized()
			for v in [e[0], e[1]]:
				var k := key(v)
				if not inward.has(k):
					inward[k] = []
				inward[k].append(inn)
		for k in inward:
			var list: Array = inward[k]
			var m := Vector3.ZERO
			if list.size() == 2:
				var denom := maxf(1.0 + (list[0] as Vector3).dot(list[1]), 0.25)
				m = (list[0] + list[1]) / denom * inset
			else:
				for v in list:
					m += v
				m = m / float(list.size()) * inset
			offs[k] = m
	var move := func(v: Vector3) -> Vector3:
		return v + offs.get(key(v), Vector3.ZERO) + n * dist
	var out_t := PackedVector3Array()
	var out_i := PackedInt32Array()
	for t in tris.size() / 3:
		if not in_region.has(t):
			out_t.append(tris[t * 3])
			out_t.append(tris[t * 3 + 1])
			out_t.append(tris[t * 3 + 2])
			out_i.append(idx[t])
	for d in boundary:
		var u: Vector3 = d[0]
		var w: Vector3 = d[1]
		var cu: Vector3 = move.call(u)
		var cw: Vector3 = move.call(w)
		var col: int = idx[d[2]]
		out_t.append_array(PackedVector3Array([u, w, cw]))
		out_i.append(col)
		out_t.append_array(PackedVector3Array([u, cw, cu]))
		out_i.append(col)
	var cap := PackedInt32Array()
	for r in reg:
		cap.append(out_t.size() / 3)
		out_t.append(move.call(tris[r * 3]))
		out_t.append(move.call(tris[r * 3 + 1]))
		out_t.append(move.call(tris[r * 3 + 2]))
		out_i.append(idx[r])
	return {"tris": out_t, "idx": out_i, "cap": cap}


## Writes CCW-local triangles back into a part (re-centres + re-normalises the bbox).
static func rebake(p, tris: PackedVector3Array, idx: PackedInt32Array, palette: PackedColorArray) -> void:
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for v in tris:
		mn = mn.min(v)
		mx = mx.max(v)
	var c := (mn + mx) * 0.5
	var e := (mx - mn).max(Vector3(0.01, 0.01, 0.01))
	var h := e * 0.5
	var norm := PackedVector3Array()
	norm.resize(tris.size())
	for i in tris.size():
		var v := tris[i] - c
		norm[i] = Vector3(v.x / h.x, v.y / h.y, v.z / h.z)
	p.position += p.get_basis() * c
	p.size = e
	p.mesh_tris = norm
	p.anim_frames = []
	p.cur_frame = 0
	p.shape = "mesh"
	p.flip = false
	# compact palette to used entries
	var used := {}
	for k in idx:
		used[k] = true
	var remap := {}
	var pal := PackedColorArray()
	for k in range(palette.size()):
		if used.has(k):
			remap[k] = pal.size()
			pal.append(palette[k])
	if pal.is_empty():
		pal.append(p.color)
	var new_idx := PackedInt32Array()
	new_idx.resize(idx.size())
	for i in idx.size():
		new_idx[i] = remap.get(idx[i], 0)
	if pal.size() > 1:
		p.mesh_palette = pal
		p.mesh_idx = new_idx
	else:
		p.mesh_palette = PackedColorArray()
		p.mesh_idx = PackedInt32Array()
		p.color = pal[0]


## Palette index for a colour (adds it when new).
static func palette_index(palette: PackedColorArray, c: Color) -> int:
	for i in palette.size():
		if palette[i].to_html(false) == c.to_html(false):
			return i
	palette.append(c)
	return palette.size() - 1
