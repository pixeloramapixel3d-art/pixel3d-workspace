extends RefCounted
## Builds a dark->light colour ramp from one base colour (hue-shifted shading).


## light_col tints the highlight bands, shadow_col the shadow bands (white = no tint).
static func make(base: Color, bands: int, hue_shift: float, contrast: float,
		light_col := Color.WHITE, shadow_col := Color.WHITE) -> PackedColorArray:
	var out := PackedColorArray()
	bands = maxi(bands, 2)
	var base_idx := maxi(bands - 2, 0)
	for k in bands:
		var d := float(k - base_idx)
		var h := base.h
		var s := base.s
		var v := base.v
		var target := 0.66 if d < 0.0 else 0.12
		var delta := fposmod(target - h + 0.5, 1.0) - 0.5
		h = fposmod(h + delta * hue_shift * minf(absf(d), 3.0) * 0.12, 1.0)
		v = clampf(v + d * 0.13 * contrast, 0.04, 1.0)
		s = clampf(s * (1.0 - d * 0.06) + hue_shift * 0.03 * absf(d), 0.0, 1.0)
		var c := Color.from_hsv(h, s, v, 1.0)
		if d > 0.0 and light_col != Color.WHITE:
			c = c.lerp(c * light_col, minf(d, 2.0) * 0.4)
		elif d < 0.0 and shadow_col != Color.WHITE:
			c = c.lerp(c * shadow_col, minf(-d, 2.0) * 0.4)
		c.a = 1.0
		out.append(c)
	return out


static func to_texture(ramp: PackedColorArray) -> ImageTexture:
	var img := Image.create(ramp.size(), 1, false, Image.FORMAT_RGBA8)
	for i in ramp.size():
		img.set_pixel(i, 0, ramp[i])
	return ImageTexture.create_from_image(img)
