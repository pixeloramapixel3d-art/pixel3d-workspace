extends Control
## One interactive 3D view. The workspace creates four (perspective, top, front, right)
## that share the same world. Handles camera, picking, multi-select, face picking and
## the move / rotate / scale gizmos (drawn as a 2D overlay, hit-tested in screen space).

signal committed(key: String)
signal view_changed
signal activated(view)

enum Tool { SELECT, MOVE, ROTATE, SCALE }
enum Drag { NONE, ORBIT, PAN, AXIS_MOVE, PLANE_MOVE, AXIS_SCALE, RING_ROT, LIGHT }

const MeshEdit = preload("res://src/Extensions/Pixel3D/Core/MeshEdit.gd")
const LAYER_MASK := 1 | 4  # parts + edit helpers
const AXIS_COL := [Color(0.95, 0.30, 0.30), Color(0.40, 0.90, 0.40), Color(0.35, 0.55, 1.0)]
const HI_COL := Color(1.0, 0.9, 0.3)
const TOOL_NAMES := ["Select", "Move", "Rotate", "Scale"]
const KIND_TITLES := {"persp": "Perspective", "top": "Top", "front": "Front", "right": "Right"}

var scene
var kind := "persp"
var tool := Tool.MOVE
var vp: SubViewport
var container: SubViewportContainer
var cam: Camera3D
var overlay: Control
var yaw := deg_to_rad(40.0)
var pitch := deg_to_rad(28.0)
var dist := 22.0
var target := Vector3(0, 1.5, 0)
var ortho := false
var show_frame := true
var allow_orbit := true
var active := false
var show_border := false

var _drag := Drag.NONE
var _drag_button := 0
var _hover := -1
var _ds := {}
var _moved := false


func setup(s, kind_ := "persp") -> void:
	scene = s
	kind = kind_
	clip_contents = true
	match kind:
		"top":
			ortho = true; allow_orbit = false; yaw = 0.0; pitch = PI * 0.5; dist = 14.0
		"front":
			ortho = true; allow_orbit = false; yaw = 0.0; pitch = 0.0; dist = 14.0
		"right":
			ortho = true; allow_orbit = false; yaw = PI * 0.5; pitch = 0.0; dist = 14.0
	vp = SubViewport.new()
	vp.world_3d = scene.world
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_WHEN_PARENT_VISIBLE
	container = SubViewportContainer.new()
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(container)
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	container.add_child(vp)
	cam = Camera3D.new()
	cam.cull_mask = LAYER_MASK
	cam.near = 0.05
	cam.far = 600.0
	cam.fov = 45.0
	cam.current = true
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.11, 0.15)
	cam.environment = env
	vp.add_child(cam)
	overlay = Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.focus_mode = Control.FOCUS_CLICK
	add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.draw.connect(_on_draw)
	overlay.gui_input.connect(_on_gui_input)
	scene.changed.connect(overlay.queue_redraw)
	scene.selection_changed.connect(overlay.queue_redraw)
	scene.face_selection_changed.connect(overlay.queue_redraw)
	_update_cam()


# ---------------------------------------------------------------- camera

func _update_cam() -> void:
	if cam == null:
		return
	var dir := Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
	var up := Vector3.UP
	if absf(dir.y) > 0.999:
		up = Vector3(0, 0, -1)
	cam.transform = Transform3D(Basis.IDENTITY, target + dir * dist).looking_at(target, up)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL if ortho else Camera3D.PROJECTION_PERSPECTIVE
	cam.size = dist * 0.9
	if overlay:
		overlay.queue_redraw()
	view_changed.emit()


func set_ortho(v: bool) -> void:
	if kind != "persp":
		return
	ortho = v
	_update_cam()


func view_preset(preset: String) -> void:
	if kind != "persp":
		return
	match preset:
		"front": yaw = 0.0; pitch = 0.0
		"back": yaw = PI; pitch = 0.0
		"right": yaw = PI * 0.5; pitch = 0.0
		"left": yaw = -PI * 0.5; pitch = 0.0
		"top": yaw = 0.0; pitch = 1.5
		"iso": yaw = deg_to_rad(45.0); pitch = deg_to_rad(35.264)
		"render":
			yaw = deg_to_rad(float(scene.style.cam_az))
			pitch = deg_to_rad(clampf(float(scene.style.cam_el), -85.0, 85.0))
			target = scene.style.target
	_update_cam()


func focus_selection() -> void:
	if scene.selected != null:
		target = scene.selected.position
		dist = clampf(scene.selected.size.length() * 2.5 + 4.0, 4.0, 80.0)
	else:
		target = scene.style.target
	_update_cam()


func placement_point() -> Vector3:
	return Vector3(_snap(target.x), 0.0, _snap(target.z))


func _zoom(f: float) -> void:
	dist = clampf(dist * f, 2.0, 150.0)
	_update_cam()


func _wpp(point: Vector3) -> float:
	var h := maxf(float(vp.size.y), 1.0)
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return cam.size / h
	var d := (cam.global_position - point).length()
	return 2.0 * d * tan(deg_to_rad(cam.fov) * 0.5) / h


func _snap(v: float) -> float:
	if bool(scene.style.snap):
		return snappedf(v, float(scene.style.grid_step))
	return v


func set_tool(t: int) -> void:
	tool = t
	_hover = -1
	overlay.queue_redraw()
	view_changed.emit()


# ---------------------------------------------------------------- input

func _on_gui_input(e: InputEvent) -> void:
	if cam == null or not cam.is_inside_tree():
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.pressed:
			activated.emit(self)
			match mb.button_index:
				MOUSE_BUTTON_WHEEL_UP:
					_zoom(0.9)
				MOUSE_BUTTON_WHEEL_DOWN:
					_zoom(1.1)
				MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
					_begin_view_drag(mb)
				MOUSE_BUTTON_LEFT:
					overlay.grab_focus()
					if mb.alt_pressed:
						_begin_view_drag(mb)
					else:
						_left_press(mb.position, mb.shift_pressed or mb.is_command_or_control_pressed())
		elif mb.button_index == _drag_button and _drag != Drag.NONE:
			_end_drag()
	elif e is InputEventMouseMotion:
		_motion(e as InputEventMouseMotion)
	elif e is InputEventMagnifyGesture:
		_zoom(1.0 / maxf((e as InputEventMagnifyGesture).factor, 0.1))
	elif e is InputEventPanGesture and allow_orbit:
		var pg := e as InputEventPanGesture
		yaw -= pg.delta.x * 0.03
		pitch = clampf(pitch + pg.delta.y * 0.03, -1.5, 1.5)
		_update_cam()


func _begin_view_drag(mb: InputEventMouseButton) -> void:
	_drag_button = mb.button_index
	if mb.shift_pressed or not allow_orbit:
		_drag = Drag.PAN
	else:
		_drag = Drag.ORBIT


func _motion(mm: InputEventMouseMotion) -> void:
	match _drag:
		Drag.ORBIT:
			yaw -= mm.relative.x * 0.01
			pitch = clampf(pitch + mm.relative.y * 0.01, -1.5, 1.5)
			_update_cam()
		Drag.PAN:
			var wpp := _wpp(target)
			var b := cam.global_transform.basis
			target += (-b.x * mm.relative.x + b.y * mm.relative.y) * wpp
			_update_cam()
		Drag.AXIS_MOVE, Drag.PLANE_MOVE, Drag.AXIS_SCALE, Drag.RING_ROT, Drag.LIGHT:
			_drag_update(mm)
		_:
			if scene.selected != null and tool != Tool.SELECT and not scene.face_mode:
				var h := _hit_handle(mm.position)
				if h != _hover:
					_hover = h
					overlay.queue_redraw()


func _end_drag() -> void:
	var was := _drag
	_drag = Drag.NONE
	_drag_button = 0
	if was == Drag.LIGHT and _moved:
		committed.emit("light")
	elif was in [Drag.AXIS_MOVE, Drag.PLANE_MOVE, Drag.AXIS_SCALE, Drag.RING_ROT] and _moved:
		committed.emit("drag")
	_moved = false
	_ds = {}
	overlay.queue_redraw()


## World position of the light icon (sun: a fixed distance from the target; point: its position).
func _light_world() -> Vector3:
	if int(scene.style.light_type) == 1:
		return scene.light_world_pos()
	var t: Vector3 = scene.style.target
	return t + scene.light_world_dir() * (_wpp(t) * 130.0)


func _light_hit(pos: Vector2) -> bool:
	if not bool(scene.style.show_light):
		return false
	var sp = _sp(_light_world())
	return sp != null and pos.distance_to(sp) < 14.0


func _left_press(pos: Vector2, additive: bool) -> void:
	_moved = false
	if _light_hit(pos):
		var t0: Vector3 = scene.style.target
		_drag = Drag.LIGHT
		_drag_button = MOUSE_BUTTON_LEFT
		_ds = {"radius": maxf((_light_world() - t0).length(), 1.0)}
		return
	var ro := cam.project_ray_origin(pos)
	var rd := cam.project_ray_normal(pos)
	if scene.face_mode:
		var fh: Dictionary = scene.pick(ro, rd)
		if fh.has("part"):
			if not scene.is_selected(fh.part):
				scene.select(fh.part)
			var reg := MeshEdit.region(MeshEdit.ccw_local(fh.part), fh.tri, scene.face_single)
			scene.set_face_selection(fh.part, reg, additive)
		else:
			scene.clear_face_selection()
		return
	var p = scene.selected
	if p != null and tool != Tool.SELECT and not additive:
		var hi := _hit_handle(pos)
		if hi >= 0:
			_begin_handle_drag(hi, pos)
			return
	var hit: Dictionary = scene.pick(ro, rd)
	if hit.has("part"):
		var np = hit.part
		if additive:
			scene.select(np, true)
			return
		if not scene.is_selected(np):
			scene.select(np)
		else:
			scene.selected = np  # keep the multi-selection, make this the primary
			scene.selection_changed.emit()
		if tool == Tool.MOVE:
			_begin_plane_drag(pos, np, ro, rd)
	elif not additive:
		scene.select(null)


# ---------------------------------------------------------------- handles

func _sp(v: Vector3) -> Variant:
	if cam.is_position_behind(v):
		return null
	return cam.unproject_position(v)


func _compute_handles(p) -> Array:
	var out: Array = []
	var c: Vector3 = p.position
	var glen := _wpp(c) * 80.0
	var basis: Basis = p.get_basis()
	match tool:
		Tool.MOVE:
			for i in 3:
				var dir := Vector3.ZERO
				dir[i] = 1.0
				var a = _sp(c)
				var b = _sp(c + dir * glen)
				if a != null and b != null:
					out.append({"kind": "move", "axis": i, "dir": dir, "segs": [[a, b]], "tip": b})
		Tool.SCALE:
			for i in 3:
				for s in [1.0, -1.0]:
					var dir: Vector3 = basis[i] * s
					var face: Vector3 = c + dir * (p.size[i] * 0.5)
					var a = _sp(face)
					var b = _sp(face + dir * glen * 0.45)
					if a != null and b != null:
						out.append({"kind": "scale", "axis": i, "sign": s, "dir": dir, "base": face,
							"segs": [[a, b]], "tip": b})
		Tool.ROTATE:
			var radius := glen * 0.95
			for i in 3:
				var n := Vector3.ZERO
				n[i] = 1.0
				var bn := n.cross(Vector3.UP if i != 1 else Vector3.RIGHT).normalized()
				var bt := n.cross(bn)
				var segs: Array = []
				var prev = null
				for k in 49:
					var t := TAU * float(k) / 48.0
					var pt = _sp(c + (bn * cos(t) + bt * sin(t)) * radius)
					if prev != null and pt != null:
						segs.append([prev, pt])
					prev = pt
				out.append({"kind": "rot", "axis": i, "n": n, "bn": bn, "bt": bt, "segs": segs, "tip": null})
	return out


func _hit_handle(pos: Vector2) -> int:
	var p = scene.selected
	if p == null or tool == Tool.SELECT or scene.face_mode:
		return -1
	var hs := _compute_handles(p)
	var best := -1
	var best_d := 10.0
	for i in hs.size():
		var h: Dictionary = hs[i]
		if h.kind == "move" and pos.distance_to(h.segs[0][0]) < 16.0:
			continue  # near the gizmo centre: let the click drag the part body instead
		var d := 1e9
		for s in h.segs:
			d = minf(d, _dist_seg(pos, s[0], s[1]))
		if h.tip != null:
			d = minf(d, pos.distance_to(h.tip) - 4.0)
		if d < best_d:
			best_d = d
			best = i
	return best


static func _dist_seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Parameter t of the closest point on the line (p0 + u*t) to the ray, or NAN.
static func _axis_param(ro: Vector3, rd: Vector3, p0: Vector3, u: Vector3) -> float:
	var w0 := p0 - ro
	var b := u.dot(rd)
	var d := u.dot(w0)
	var e := rd.dot(w0)
	var denom := 1.0 - b * b
	if absf(denom) < 1e-4:
		return NAN
	return (b * e - d) / denom


# ---------------------------------------------------------------- drags

func _ray(pos: Vector2) -> Array:
	return [cam.project_ray_origin(pos), cam.project_ray_normal(pos)]


func _others_snapshot(primary) -> Dictionary:
	var d := {}
	for o in scene.selection:
		if o != primary:
			d[o] = o.position
	return d


func _begin_handle_drag(idx: int, pos: Vector2) -> void:
	var p = scene.selected
	var hs := _compute_handles(p)
	if idx >= hs.size():
		return
	var h: Dictionary = hs[idx]
	var r := _ray(pos)
	_drag_button = MOUSE_BUTTON_LEFT
	_hover = idx
	match h.kind:
		"move":
			var t0 := _axis_param(r[0], r[1], p.position, h.dir)
			if is_nan(t0):
				return
			_drag = Drag.AXIS_MOVE
			_ds = {"part": p, "pos0": p.position, "dir": h.dir, "t0": t0, "axis": h.axis,
				"others": _others_snapshot(p)}
		"scale":
			var t0 := _axis_param(r[0], r[1], h.base, h.dir)
			if is_nan(t0):
				return
			_drag = Drag.AXIS_SCALE
			_ds = {"part": p, "pos0": p.position, "size0": p.size, "dir": h.dir, "base": h.base,
				"t0": t0, "axis": h.axis}
		"rot":
			var pl := Plane(h.n, h.n.dot(p.position))
			var hit = pl.intersects_ray(r[0], r[1])
			if hit == null:
				return
			var v: Vector3 = hit - p.position
			_drag = Drag.RING_ROT
			_ds = {"part": p, "basis0": p.get_basis(), "n": h.n, "bn": h.bn, "bt": h.bt,
				"a0": atan2(v.dot(h.bt), v.dot(h.bn)), "center": p.position}


## Plane used when dragging a part body: the view plane for axis-aligned ortho views,
## the ground plane otherwise.
func _drag_normal() -> Vector3:
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		var f := (-cam.global_transform.basis.z).abs()
		for i in 3:
			if f[i] > 0.99:
				var n := Vector3.ZERO
				n[i] = 1.0
				return n
	return Vector3.UP


func _begin_plane_drag(pos: Vector2, part, ro: Vector3, rd: Vector3) -> void:
	var n := _drag_normal()
	var pl := Plane(n, n.dot(part.position))
	var hit = pl.intersects_ray(ro, rd)
	if hit == null:
		return
	_drag = Drag.PLANE_MOVE
	_drag_button = MOUSE_BUTTON_LEFT
	_ds = {"part": part, "pos0": part.position, "off": hit - part.position, "m0": pos, "n": n,
		"others": _others_snapshot(part)}


func _drag_light(mm: InputEventMouseMotion) -> void:
	var r := _ray(mm.position)
	var ro: Vector3 = r[0]
	var rd: Vector3 = r[1]
	if int(scene.style.light_type) == 1:
		var f := -cam.global_transform.basis.z
		var cur: Vector3 = scene.light_world_pos()
		var hit = Plane(f, f.dot(cur)).intersects_ray(ro, rd)
		if hit != null:
			_moved = true
			scene.set_style("light_pos", hit)
		return
	var t: Vector3 = scene.style.target
	var rad: float = _ds.radius
	var oc := ro - t
	var b := oc.dot(rd)
	var c := oc.dot(oc) - rad * rad
	var disc := b * b - c
	var p: Vector3
	if disc >= 0.0:
		var tt := -b - sqrt(disc)
		if tt < 0.0:
			tt = -b + sqrt(disc)
		p = ro + rd * tt
	else:
		p = ro + rd * (-b)
	var d := (p - t).normalized()
	var local := d
	if bool(scene.style.light_follow):
		local = scene.render_transform().basis.inverse() * d
	scene.style["light_az"] = snappedf(rad_to_deg(atan2(local.x, local.z)), 0.5)
	_moved = true
	scene.set_style("light_el", snappedf(rad_to_deg(asin(clampf(local.y, -1.0, 1.0))), 0.5))


func _drag_update(mm: InputEventMouseMotion) -> void:
	if _drag == Drag.LIGHT:
		_drag_light(mm)
		return
	if _ds.is_empty():
		return
	var part = _ds.part
	if not scene.parts.has(part):
		_end_drag()
		return
	var r := _ray(mm.position)
	match _drag:
		Drag.AXIS_MOVE:
			var t := _axis_param(r[0], r[1], _ds.pos0, _ds.dir)
			if is_nan(t):
				return
			var np: Vector3 = _ds.pos0 + _ds.dir * (t - _ds.t0)
			np[_ds.axis] = _snap(np[_ds.axis])
			_set_pos(part, np)
		Drag.PLANE_MOVE:
			var np: Vector3 = _ds.pos0
			var n: Vector3 = _ds.n
			if mm.shift_pressed and n == Vector3.UP:
				np.y = _snap(_ds.pos0.y + (_ds.m0.y - mm.position.y) * _wpp(_ds.pos0))
			else:
				var pl := Plane(n, n.dot(_ds.pos0))
				var hit = pl.intersects_ray(r[0], r[1])
				if hit == null:
					return
				var q: Vector3 = hit - _ds.off
				for i in 3:
					if n[i] == 0.0:
						np[i] = _snap(q[i])
			_set_pos(part, np)
		Drag.AXIS_SCALE:
			var t := _axis_param(r[0], r[1], _ds.base, _ds.dir)
			if is_nan(t):
				return
			var delta: float = t - _ds.t0
			var ax: int = _ds.axis
			var minsz := maxf(float(scene.style.grid_step), 0.125) if bool(scene.style.snap) else 0.1
			var s0: Vector3 = _ds.size0
			var ns := s0
			var np: Vector3 = _ds.pos0
			if mm.alt_pressed:
				ns[ax] = maxf(_snap(s0[ax] + 2.0 * delta), minsz)
			else:
				ns[ax] = maxf(_snap(s0[ax] + delta), minsz)
				np = _ds.pos0 + _ds.dir * ((ns[ax] - s0[ax]) * 0.5)
			if ns != part.size or np != part.position:
				part.size = ns
				part.position = np
				_moved = true
				scene.part_changed(part, true, false)
		Drag.RING_ROT:
			var n: Vector3 = _ds.n
			var pl := Plane(n, n.dot(_ds.center))
			var hit = pl.intersects_ray(r[0], r[1])
			if hit == null:
				return
			var v: Vector3 = hit - _ds.center
			var ang := atan2(v.dot(_ds.bt), v.dot(_ds.bn))
			var delta := wrapf(ang - _ds.a0, -PI, PI)
			if bool(scene.style.snap):
				var step := deg_to_rad(maxf(float(scene.style.rot_step), 0.5))
				delta = snappedf(delta, step)
			var nb: Basis = (Basis(n, delta) * _ds.basis0).orthonormalized()
			var e := nb.get_euler(EULER_ORDER_YXZ)
			var nr := Vector3(rad_to_deg(e.x), rad_to_deg(e.y), rad_to_deg(e.z))
			nr = Vector3(snappedf(nr.x, 0.001), snappedf(nr.y, 0.001), snappedf(nr.z, 0.001))
			if nr != part.rotation_deg:
				part.rotation_deg = nr
				_moved = true
				scene.part_changed(part, false, false)


func _set_pos(part, np: Vector3) -> void:
	if np == part.position:
		return
	var delta: Vector3 = np - _ds.pos0
	part.position = np
	var others: Dictionary = _ds.get("others", {})
	for o in others:
		o.position = others[o] + delta
		scene.update_transform(o)
	_moved = true
	scene.part_changed(part, false, false)


# ---------------------------------------------------------------- drawing

func _on_draw() -> void:
	if cam == null or not cam.is_inside_tree():
		return
	if show_frame and kind == "persp":
		_draw_frame()
	_draw_faces()
	_draw_light()
	for p in scene.selection:
		_draw_bbox(p, p == scene.selected)
	var sel = scene.selected
	if sel != null and tool != Tool.SELECT and not scene.face_mode:
		var hs := _compute_handles(sel)
		for i in hs.size():
			var h: Dictionary = hs[i]
			var act := (_drag != Drag.NONE and _hover == i)
			var col: Color = HI_COL if (i == _hover or act) else AXIS_COL[h.axis]
			for s in h.segs:
				overlay.draw_line(s[0], s[1], col, 3.0 if h.kind == "rot" else 2.5, true)
			if h.tip != null:
				if h.kind == "scale":
					overlay.draw_rect(Rect2(h.tip - Vector2(5, 5), Vector2(10, 10)), col)
				else:
					overlay.draw_circle(h.tip, 5.5, col)
	var font := ThemeDB.fallback_font
	var mode_txt: String = "Face mode" if scene.face_mode else TOOL_NAMES[tool]
	var txt := "%s  |  %s  |  grid %s%s%s" % [KIND_TITLES.get(kind, kind), mode_txt, str(scene.style.grid_step),
		" (snap)" if bool(scene.style.snap) else " (free)", "  |  Ortho" if (ortho and kind == "persp") else ""]
	overlay.draw_string(font, Vector2(8, overlay.size.y - 8), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
		Color(0.8, 0.82, 0.9, 0.85))
	if show_border:
		overlay.draw_rect(Rect2(Vector2.ZERO, overlay.size), Color(1.0, 0.9, 0.3, 0.9) if active else Color(1, 1, 1, 0.15), false, 2.0)


func _draw_light() -> void:
	if not bool(scene.style.show_light):
		return
	var wp := _light_world()
	var sp = _sp(wp)
	if sp == null:
		return
	var col: Color = scene.style.light_color
	if col == Color.WHITE:
		col = Color(1.0, 0.88, 0.4)
	var t: Vector3 = scene.style.target
	var tp = _sp(t)
	if tp != null:
		overlay.draw_dashed_line(sp, tp, Color(col, 0.55), 1.0, 5.0)
	overlay.draw_circle(sp, 7.0, col)
	overlay.draw_arc(sp, 7.0, 0.0, TAU, 20, Color(0, 0, 0, 0.6), 1.5)
	for i in 8:
		var a := TAU * float(i) / 8.0
		overlay.draw_line(sp + Vector2(cos(a), sin(a)) * 10.0, sp + Vector2(cos(a), sin(a)) * 14.0, col, 1.5)
	var font := ThemeDB.fallback_font
	overlay.draw_string(font, sp + Vector2(12, 18), "Light" if int(scene.style.light_type) == 0 else "Point light",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(col, 0.9))


func _draw_bbox(p, primary: bool) -> void:
	var h: Vector3 = p.size * 0.5
	var xf: Transform3D = p.get_transform()
	var pts: Array = []
	for i in 8:
		var l := Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z)
		pts.append(_sp(xf * l))
	var col := Color(1, 1, 1, 0.8) if primary else Color(1.0, 0.85, 0.4, 0.7)
	for i in 8:
		for bit in [1, 2, 4]:
			if i & bit == 0:
				var a = pts[i]
				var b = pts[i | bit]
				if a != null and b != null:
					overlay.draw_line(a, b, col, 1.0, true)


func _draw_faces() -> void:
	var p = scene.face_part
	if p == null or scene.face_tris.is_empty() or not scene.parts.has(p):
		return
	var xf: Transform3D = p.get_transform()
	var tris: PackedVector3Array = p.tris
	var n := 0
	for t in scene.face_tris:
		if t * 3 + 2 >= tris.size():
			continue
		var a = _sp(xf * tris[t * 3])
		var b = _sp(xf * tris[t * 3 + 1])
		var c = _sp(xf * tris[t * 3 + 2])
		if a == null or b == null or c == null:
			continue
		overlay.draw_colored_polygon(PackedVector2Array([a, b, c]), Color(1.0, 0.8, 0.2, 0.40))
		overlay.draw_polyline(PackedVector2Array([a, b, c, a]), Color(1.0, 0.85, 0.3, 0.9), 1.0)
		n += 1
		if n > 800:
			break


func _draw_frame() -> void:
	var xf: Transform3D = scene.render_transform()
	var half: float = scene.ortho_size() * 0.5
	var t: Vector3 = scene.style.target
	var corners: Array = []
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			corners.append(_sp(t + xf.basis.x * (half * sx) + xf.basis.y * (half * sy)))
	var order := [0, 1, 3, 2, 0]
	for i in 4:
		var a = corners[order[i]]
		var b = corners[order[i + 1]]
		if a != null and b != null:
			overlay.draw_dashed_line(a, b, Color(1.0, 0.85, 0.3, 0.55), 1.0, 6.0)
