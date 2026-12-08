extends RefCounted
## Boolean operations (add / subtract / intersect) on closed triangle meshes using BSP trees
## (the classic csg.js algorithm). Polygons are convex, counter-clockwise from outside, and
## carry a colour index through every split.

const EPS := 1e-4
const MAX_DEPTH_TRIS := 700  # BSP recursion follows the polygon count; keep it well under the call limit


class Poly:
	extends RefCounted
	var v: Array = []
	var n := Vector3.ZERO
	var d := 0.0
	var col := 0

	func _init(verts: Array, c: int) -> void:
		v = verts
		col = c
		var nn := Vector3.ZERO
		for i in verts.size():
			nn += (verts[i] as Vector3).cross(verts[(i + 1) % verts.size()])
		if nn.length_squared() > 1e-14:
			n = nn.normalized()
			d = n.dot(verts[0])

	func valid() -> bool:
		return v.size() >= 3 and n != Vector3.ZERO

	func clone() -> Poly:
		return Poly.new(v.duplicate(), col)

	func flip() -> void:
		v.reverse()
		n = -n
		d = -d

	static func split(p: Poly, pn: Vector3, pd: float, cp_front: Array, cp_back: Array, front: Array, back: Array) -> void:
		var types: Array = []
		var ptype := 0
		for vert in p.v:
			var t := pn.dot(vert) - pd
			var ty := 2 if t < -EPS else (1 if t > EPS else 0)
			ptype |= ty
			types.append(ty)
		match ptype:
			0:
				if pn.dot(p.n) > 0.0:
					cp_front.append(p)
				else:
					cp_back.append(p)
			1:
				front.append(p)
			2:
				back.append(p)
			_:
				var f: Array = []
				var b: Array = []
				var cnt := p.v.size()
				for i in cnt:
					var j := (i + 1) % cnt
					var ti: int = types[i]
					var tj: int = types[j]
					var vi: Vector3 = p.v[i]
					var vj: Vector3 = p.v[j]
					if ti != 2:
						f.append(vi)
					if ti != 1:
						b.append(vi)
					if (ti | tj) == 3:
						var t2 := (pd - pn.dot(vi)) / pn.dot(vj - vi)
						var vm := vi.lerp(vj, t2)
						f.append(vm)
						b.append(vm)
				if f.size() >= 3:
					var pf := Poly.new(f, p.col)
					if pf.valid():
						front.append(pf)
				if b.size() >= 3:
					var pb := Poly.new(b, p.col)
					if pb.valid():
						back.append(pb)



class BspNode:
	extends RefCounted
	var pn := Vector3.ZERO
	var pd := 0.0
	var has_plane := false
	var front: BspNode = null
	var back: BspNode = null
	var polys: Array = []

	func _init(list: Array = []) -> void:
		if list.size() > 0:
			build(list)

	func invert() -> void:
		for p in polys:
			p.flip()
		pn = -pn
		pd = -pd
		var tmp: BspNode = front
		front = back
		back = tmp
		if front != null:
			front.invert()
		if back != null:
			back.invert()

	func clip_polys(list: Array) -> Array:
		if not has_plane:
			return list.duplicate()
		var f: Array = []
		var b: Array = []
		for p in list:
			Poly.split(p, pn, pd, f, b, f, b)
		if front != null:
			f = front.clip_polys(f)
		if back != null:
			b = back.clip_polys(b)
		else:
			b = []
		f.append_array(b)
		return f

	func clip_to(other: BspNode) -> void:
		polys = other.clip_polys(polys)
		if front != null:
			front.clip_to(other)
		if back != null:
			back.clip_to(other)

	func all_polys() -> Array:
		var r: Array = polys.duplicate()
		if front != null:
			r.append_array(front.all_polys())
		if back != null:
			r.append_array(back.all_polys())
		return r

	func build(list: Array) -> void:
		if list.is_empty():
			return
		if not has_plane:
			pn = list[0].n
			pd = list[0].d
			has_plane = true
		var f: Array = []
		var b: Array = []
		for p in list:
			Poly.split(p, pn, pd, polys, polys, f, b)
		if f.size() > 0:
			if front == null:
				front = BspNode.new()
			front.build(f)
		if b.size() > 0:
			if back == null:
				back = BspNode.new()
			back.build(b)


static func _clone_all(list: Array) -> Array:
	var out: Array = []
	for p in list:
		out.append(p.clone())
	return out


## op: "add" (union), "subtract" (a - b), "intersect". Polygons in, polygons out.
static func apply(op: String, a_polys: Array, b_polys: Array) -> Array:
	var a := BspNode.new(_clone_all(a_polys))
	var b := BspNode.new(_clone_all(b_polys))
	match op:
		"subtract":
			a.invert()
			a.clip_to(b)
			b.clip_to(a)
			b.invert()
			b.clip_to(a)
			b.invert()
			a.build(b.all_polys())
			a.invert()
		"intersect":
			a.invert()
			b.clip_to(a)
			b.invert()
			a.clip_to(b)
			b.clip_to(a)
			a.build(b.all_polys())
			a.invert()
		_:
			a.clip_to(b)
			b.clip_to(a)
			b.invert()
			b.clip_to(a)
			b.invert()
			a.build(b.all_polys())
	return a.all_polys()


static func from_tris(tris: PackedVector3Array, idx: PackedInt32Array, col_override := -1) -> Array:
	var out: Array = []
	for i in tris.size() / 3:
		var p := Poly.new([tris[i * 3], tris[i * 3 + 1], tris[i * 3 + 2]], col_override if col_override >= 0 else idx[i])
		if p.valid():
			out.append(p)
	return out


## Fan-triangulates polygons -> {"tris": PackedVector3Array, "idx": PackedInt32Array}
static func to_tris(polys: Array) -> Dictionary:
	var tris := PackedVector3Array()
	var idx := PackedInt32Array()
	for p in polys:
		for k in range(1, p.v.size() - 1):
			var a: Vector3 = p.v[0]
			var b: Vector3 = p.v[k]
			var c: Vector3 = p.v[k + 1]
			if (b - a).cross(c - a).length_squared() < 1e-10:
				continue
			tris.append(a)
			tris.append(b)
			tris.append(c)
			idx.append(p.col)
	return {"tris": tris, "idx": idx}
