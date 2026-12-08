extends RefCounted
## Built-in pixel textures + helpers to prepare user images (size / colour limits).

const NAMES := ["Checker", "Bricks", "Stripes", "Dots", "Planks", "Grass", "Stone tiles", "Diagonal"]
const MAX_SIZE := 128


static func builtin(name_: String) -> Image:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	match name_:
		"Checker":
			img.fill(Color("#e8e8f0"))
			img.fill_rect(Rect2i(0, 0, 8, 8), Color("#3a3a4a"))
			img.fill_rect(Rect2i(8, 8, 8, 8), Color("#3a3a4a"))
		"Bricks":
			img.fill(Color("#8a8a8a"))
			for row in 4:
				var off := 0 if row % 2 == 0 else 4
				for col in 3:
					var x := (col * 8 + off) % 16
					img.fill_rect(Rect2i(x, row * 4, 7, 3), Color("#b5523b") if (row + col) % 3 else Color("#a24632"))
					if x + 7 > 16:
						img.fill_rect(Rect2i(0, row * 4, (x + 7) - 16, 3), Color("#b5523b"))
		"Stripes":
			img.fill(Color("#f2d14c"))
			for i in 16:
				if (i / 4) % 2 == 0:
					img.fill_rect(Rect2i(0, i, 16, 1), Color("#2b2b33"))
		"Dots":
			img.fill(Color("#2a6f97"))
			for y in 4:
				for x in 4:
					img.set_pixel(x * 4 + 1, y * 4 + 1, Color("#e9f5f9"))
					img.set_pixel(x * 4 + 2, y * 4 + 1, Color("#e9f5f9"))
					img.set_pixel(x * 4 + 1, y * 4 + 2, Color("#e9f5f9"))
					img.set_pixel(x * 4 + 2, y * 4 + 2, Color("#e9f5f9"))
		"Planks":
			img.fill(Color("#a9743f"))
			for r in 4:
				img.fill_rect(Rect2i(0, r * 4 + 3, 16, 1), Color("#6b4423"))
				img.set_pixel((r * 5 + 3) % 16, r * 4 + 1, Color("#8a5a2e"))
				img.set_pixel((r * 7 + 9) % 16, r * 4 + 2, Color("#8a5a2e"))
				img.fill_rect(Rect2i((r * 6) % 16, r * 4, 1, 3), Color("#6b4423"))
		"Grass":
			var rng := RandomNumberGenerator.new()
			rng.seed = 7
			img.fill(Color("#3f8f3f"))
			for i in 60:
				img.set_pixel(rng.randi() % 16, rng.randi() % 16, [Color("#2f6f33"), Color("#58a84a"), Color("#357d3a")][rng.randi() % 3])
		"Stone tiles":
			img.fill(Color("#5b6070"))
			for t in 4:
				for u in 4:
					img.fill_rect(Rect2i(t * 4, u * 4, 3, 3), Color("#8b91a1") if (t + u) % 2 == 0 else Color("#7a8091"))
		_:  # Diagonal
			for y in 16:
				for x in 16:
					img.set_pixel(x, y, Color("#e63946") if ((x + y) / 4) % 2 == 0 else Color("#f1faee"))
	return img


## RGBA8, at most MAX_SIZE px, opaque, and (colour textures) at most 64 distinct colours.
static func prepare(src: Image, quantize := true) -> Image:
	var img := Image.new()
	img.copy_from(src)
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	if maxi(w, h) > MAX_SIZE:
		var s := float(MAX_SIZE) / float(maxi(w, h))
		img.resize(maxi(int(w * s), 1), maxi(int(h * s), 1), Image.INTERPOLATE_NEAREST)
	if not quantize:
		return img
	var seen := {}
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a < 0.5:
				c = Color(0.75, 0.0, 0.75)  # transparent texels become magenta so they are visible
			c.a = 1.0
			img.set_pixel(x, y, c)
			seen[c.to_html(false)] = true
	if seen.size() > 64:
		for y in img.get_height():
			for x in img.get_width():
				var c := img.get_pixel(x, y)
				img.set_pixel(x, y, Color(roundf(c.r * 3.0) / 3.0, roundf(c.g * 3.0) / 3.0, roundf(c.b * 3.0) / 3.0))
	return img


static func unique_colors(img: Image) -> PackedColorArray:
	var seen := {}
	var out := PackedColorArray()
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var k := c.to_html(false)
			if not seen.has(k):
				seen[k] = true
				out.append(c)
	return out


## Tangent-space normal map from the brightness of a colour texture (bright = high).
static func normal_from_height(src: Image, strength: float) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var hgt := PackedFloat32Array()
	hgt.resize(w * h)
	for y in h:
		for x in w:
			var c := src.get_pixel(x, y)
			hgt[y * w + x] = c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	for y in h:
		for x in w:
			var l := hgt[y * w + posmod(x - 1, w)]
			var r := hgt[y * w + posmod(x + 1, w)]
			var u := hgt[posmod(y - 1, h) * w + x]
			var d := hgt[posmod(y + 1, h) * w + x]
			var n := Vector3((l - r) * strength, (d - u) * strength, 1.0).normalized()
			out.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1.0))
	return out
