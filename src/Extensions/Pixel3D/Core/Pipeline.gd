extends RefCounted
## CPU post-process: turns the raw colour + id/depth renders into clean pixel art.
##  - snaps every pixel to its part's exact ramp colour (kills filtering/colour-space noise)
##  - optional snap to the Pixelorama palette
##  - outer / inner outlines (inner use the id + depth pass)

const ID_STEP := 3  # (legacy)


## Part slot from the id render (R and B hold the two base-10 digits), or -1.
static func decode_slot(idd: PackedByteArray, o: int, count: int) -> int:
	if idd[o + 3] < 128:
		return -1
	var a := roundi((float(idd[o]) - 51.0) / 22.0)
	var b := roundi((float(idd[o + 2]) - 51.0) / 22.0)
	if a < 0 or a > 9 or b < 0 or b > 9:
		return -1
	var slot := a * 10 + b
	return slot if slot < count else -1


## Depth byte (0 = near .. 255 = far) from the G channel (encoded as 0.15 + 0.85 * d).
static func decode_depth(g: int) -> int:
	return clampi(roundi((float(g) - 38.25) / 216.75 * 255.0), 0, 255)


static func compose(color_img: Image, id_img: Image, parts: Array, style: Dictionary,
		depth_range: Vector2, palette: PackedColorArray) -> Image:
	return compose_ex(color_img, id_img, parts, style, depth_range, palette).image


## Same as compose() but also returns {"owner": PackedInt32Array (part slot per pixel, -1 none),
## "outline": Image (outline pixels only)}.
static func compose_ex(color_img: Image, id_img: Image, parts: Array, style: Dictionary,
		depth_range: Vector2, palette: PackedColorArray) -> Dictionary:
	var w := color_img.get_width()
	var h := color_img.get_height()
	var n := w * h
	var cd := color_img.get_data()
	var has_id := id_img != null and id_img.get_width() == w and id_img.get_height() == h
	var idd := id_img.get_data() if has_id else PackedByteArray()

	# ramps as flat int triplets, per slot + one combined list
	var ramps: Array = []
	var all_ramp := PackedInt32Array()
	for p in parts:
		var flat := PackedInt32Array()
		if p.tex_key != "" and p.tex_cands.size() >= 3:
			flat = p.tex_cands
		else:
			for c in p.ramp:
				flat.append(c.r8)
				flat.append(c.g8)
				flat.append(c.b8)
		ramps.append(flat)
		if p.visible:
			all_ramp.append_array(flat)

	var opaque := PackedByteArray()
	opaque.resize(n)
	var pid := PackedInt32Array()
	pid.resize(n)
	pid.fill(-1)
	var dep := PackedByteArray()
	dep.resize(n)
	var out := PackedByteArray()
	out.resize(n * 4)
	var outline_idx := PackedInt32Array()
	var caches: Array = []
	for _p in parts:
		caches.append({})
	var all_cache := {}

	for i in n:
		var o := i * 4
		if cd[o + 3] < 128:
			continue
		opaque[i] = 1
		var slot := -1
		if has_id and idd[o + 3] >= 128:
			slot = decode_slot(idd, o, parts.size())
			dep[i] = decode_depth(idd[o + 1])
		pid[i] = slot
		var cands: PackedInt32Array = ramps[slot] if slot >= 0 else all_ramp
		var r := cd[o]
		var g := cd[o + 1]
		var b := cd[o + 2]
		if cands.size() >= 3:
			var ckey: int = (r << 16) | (g << 8) | b
			var cache: Dictionary = caches[slot] if slot >= 0 else all_cache
			var hit = cache.get(ckey)
			if hit == null:
				var best := 0
				var best_d := 1 << 30
				for k in range(0, cands.size(), 3):
					var dr := r - cands[k]
					var dg := g - cands[k + 1]
					var db := b - cands[k + 2]
					var d := dr * dr + dg * dg + db * db
					if d < best_d:
						best_d = d
						best = k
				hit = (cands[best] << 16) | (cands[best + 1] << 8) | cands[best + 2]
				cache[ckey] = hit
			r = (hit >> 16) & 255
			g = (hit >> 8) & 255
			b = hit & 255
		out[o] = r
		out[o + 1] = g
		out[o + 2] = b
		out[o + 3] = 255

	var outline_mode := int(style.get("outline", 0))
	var inner_mode := int(style.get("inner", 0)) if has_id else 0
	var fixed: Color = style.get("outline_color", Color.BLACK)
	var shade_mode := bool(style.get("outline_part_shade", false))
	var span := maxf(depth_range.y - depth_range.x, 0.001)
	var thr := maxi(1, roundi(float(style.get("depth_thr", 0.4)) / span * 255.0))

	if outline_mode != 0 or inner_mode != 0:
		var edge_col := func(slot: int) -> Color:
			if shade_mode and slot >= 0 and slot < parts.size() and parts[slot].ramp.size() > 0:
				return parts[slot].ramp[0].darkened(0.45)
			return fixed
		var dirs := [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
		var lines: Array = []  # [index, Color]
		var outs: Array = []
		for y in h:
			for x in w:
				var i := y * w + x
				if opaque[i] == 1:
					var edge := false
					for d in dirs:
						var nx: int = x + d.x
						var ny: int = y + d.y
						if nx < 0 or ny < 0 or nx >= w or ny >= h:
							continue
						var j := ny * w + nx
						if opaque[j] == 0:
							if outline_mode == 2:
								edge = true
						elif inner_mode != 0 and pid[j] != pid[i]:
							var di := int(dep[i])
							var dj := int(dep[j])
							if inner_mode == 1:
								if di - dj >= thr:
									edge = true
							elif di > dj or (di == dj and pid[i] > pid[j]):
								edge = true
					if edge:
						lines.append([i, edge_col.call(pid[i])])
						outline_idx.append(i)
				elif outline_mode == 1:
					for d in dirs:
						var nx: int = x + d.x
						var ny: int = y + d.y
						if nx < 0 or ny < 0 or nx >= w or ny >= h:
							continue
						var j := ny * w + nx
						if opaque[j] == 1:
							outs.append([i, edge_col.call(pid[j]), pid[j]])
							outline_idx.append(i)
							break
		for e in lines:
			_put(out, e[0], e[1])
		for e in outs:
			_put(out, e[0], e[1])
			pid[e[0]] = e[2]  # outer outline belongs to the object it surrounds

	if bool(style.get("palette_snap", false)) and palette.size() > 0:
		var pal_i := PackedInt32Array()
		for c in palette:
			pal_i.append(c.r8)
			pal_i.append(c.g8)
			pal_i.append(c.b8)
		var cache := {}
		for i in n:
			var o := i * 4
			if out[o + 3] == 0:
				continue
			var key: int = (out[o] << 16) | (out[o + 1] << 8) | out[o + 2]
			if not cache.has(key):
				var best := 0
				var best_d := 1 << 30
				for k in range(0, pal_i.size(), 3):
					var dr: int = out[o] - pal_i[k]
					var dg: int = out[o + 1] - pal_i[k + 1]
					var db: int = out[o + 2] - pal_i[k + 2]
					var d := dr * dr + dg * dg + db * db
					if d < best_d:
						best_d = d
						best = k
				cache[key] = (pal_i[best] << 16) | (pal_i[best + 1] << 8) | pal_i[best + 2]
			var v: int = cache[key]
			out[o] = (v >> 16) & 255
			out[o + 1] = (v >> 8) & 255
			out[o + 2] = v & 255

	var oline := PackedByteArray()
	oline.resize(n * 4)
	for i in outline_idx:
		for k in 4:
			oline[i * 4 + k] = out[i * 4 + k]
	return {
		"image": Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out),
		"owner": pid,
		"outline": Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, oline),
	}


## One image per owner slot (only slots that own pixels). Slot -1 = pixels without an owner.
static func split_layers(img: Image, owner: PackedInt32Array) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var bufs := {}
	for i in w * h:
		if data[i * 4 + 3] == 0:
			continue
		var o := owner[i]
		if not bufs.has(o):
			var b := PackedByteArray()
			b.resize(w * h * 4)
			bufs[o] = b
		var b2: PackedByteArray = bufs[o]
		for k in 4:
			b2[i * 4 + k] = data[i * 4 + k]
		bufs[o] = b2
	var out := {}
	for o in bufs:
		out[o] = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bufs[o])
	return out


## Depth pass (near = white) from the id/depth render.
static func depth_image(id_img: Image) -> Image:
	var w := id_img.get_width()
	var h := id_img.get_height()
	var d := id_img.get_data()
	var out := PackedByteArray()
	out.resize(w * h * 4)
	for i in w * h:
		if d[i * 4 + 3] >= 128:
			var v := 255 - decode_depth(d[i * 4 + 1])
			out[i * 4] = v
			out[i * 4 + 1] = v
			out[i * 4 + 2] = v
			out[i * 4 + 3] = 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


## Copies the opaque pixels of a raw pass render (normals / flat colours) as-is.
static func mask_image(src: Image) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var d := src.get_data()
	var out := PackedByteArray()
	out.resize(w * h * 4)
	for i in w * h:
		if d[i * 4 + 3] >= 128:
			out[i * 4] = d[i * 4]
			out[i * 4 + 1] = d[i * 4 + 1]
			out[i * 4 + 2] = d[i * 4 + 2]
			out[i * 4 + 3] = 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


## Flat-colour pass snapped to each part's exact base colours / texture colours.
static func flat_image(src: Image, id_img: Image, parts: Array) -> Image:
	var raw := mask_image(src)
	if id_img == null or id_img.get_size() != raw.get_size():
		return raw
	var w := raw.get_width()
	var h := raw.get_height()
	var d := raw.get_data()
	var idd := id_img.get_data()
	var cands: Array = []
	for p in parts:
		var flat := PackedInt32Array()
		if p.tex_key != "" and p.tex_flat.size() >= 3:
			flat = p.tex_flat
		else:
			for ramp in p.ramps:
				var base: Color = ramp[maxi(ramp.size() - 2, 0)]
				flat.append(base.r8); flat.append(base.g8); flat.append(base.b8)
		cands.append(flat)
	var cache := {}
	for i in w * h:
		var o := i * 4
		if d[o + 3] == 0 or idd[o + 3] < 128:
			continue
		var slot := decode_slot(idd, o, parts.size())
		if slot < 0:
			continue
		var c: PackedInt32Array = cands[slot]
		if c.size() < 3:
			continue
		var key: int = (slot << 24) | (d[o] << 16) | (d[o + 1] << 8) | d[o + 2]
		var hit = cache.get(key)
		if hit == null:
			var best := 0
			var bd := 1 << 30
			for k in range(0, c.size(), 3):
				var dr: int = d[o] - c[k]
				var dg: int = d[o + 1] - c[k + 1]
				var db: int = d[o + 2] - c[k + 2]
				var dd := dr * dr + dg * dg + db * db
				if dd < bd:
					bd = dd
					best = k
			hit = (c[best] << 16) | (c[best + 1] << 8) | c[best + 2]
			cache[key] = hit
		d[o] = (hit >> 16) & 255
		d[o + 1] = (hit >> 8) & 255
		d[o + 2] = hit & 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, d)


static func _put(out: PackedByteArray, i: int, c: Color) -> void:
	var o := i * 4
	out[o] = c.r8
	out[o + 1] = c.g8
	out[o + 2] = c.b8
	out[o + 3] = 255


## Places img on a transparent canvas of `size`. mode: 0 center, 1 stretch (nearest), 2 top-left.
static func fit_to_canvas(img: Image, size: Vector2i, mode: int) -> Image:
	var dst := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var src := img.duplicate() as Image
	src.convert(Image.FORMAT_RGBA8)
	if mode == 1:
		src.resize(size.x, size.y, Image.INTERPOLATE_NEAREST)
		return src
	var off := Vector2i((size.x - src.get_width()) / 2, (size.y - src.get_height()) / 2) if mode == 0 else Vector2i.ZERO
	var src_rect := Rect2i(Vector2i.ZERO, src.get_size())
	var d := off
	if d.x < 0:
		src_rect.position.x = -d.x
		src_rect.size.x += d.x
		d.x = 0
	if d.y < 0:
		src_rect.position.y = -d.y
		src_rect.size.y += d.y
		d.y = 0
	src_rect = src_rect.intersection(Rect2i(Vector2i.ZERO, src.get_size()))
	if src_rect.size.x > 0 and src_rect.size.y > 0:
		dst.blit_rect(src, src_rect, d)
	return dst


static func spritesheet(images: Array, columns: int) -> Image:
	if images.is_empty():
		return null
	var iw: int = images[0].get_width()
	var ih: int = images[0].get_height()
	columns = clampi(columns, 1, images.size())
	var rows := int(ceil(float(images.size()) / float(columns)))
	var sheet := Image.create(iw * columns, ih * rows, false, Image.FORMAT_RGBA8)
	for i in images.size():
		var im: Image = images[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, iw, ih), Vector2i((i % columns) * iw, (i / columns) * ih))
	return sheet
