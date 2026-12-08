extends RefCounted
## Shader sources (kept inline so the extension is plain .gd/.tscn/.json).

const COLOR := """
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D ramp : source_color, filter_nearest, repeat_disable;
uniform int bands = 4;
uniform vec3 light_dir = vec3(0.4, 0.7, 0.6);
uniform float dither_light = 0.0;    // ordered dither on transitions toward the highlights
uniform float dither_shadow = 0.0;   // ordered dither on transitions toward the shadows
uniform float dither_max_res = 320.0;
uniform int light_type = 0;          // 0 directional, 1 point
uniform vec3 light_pos = vec3(3.0, 6.0, 4.0);
uniform float light_range = 14.0;
uniform float light_bias = 0.0;
uniform int pass_mode = 0;   // 0 final, 1 flat colour, 2 view-space normals
uniform int base_band = 2;
uniform bool use_tex = false;
uniform sampler2D tex : source_color, filter_nearest, repeat_enable;
uniform vec2 tex_size = vec2(16.0, 16.0);
uniform float tex_scale = 8.0;
uniform vec2 tex_off = vec2(0.0, 0.0);
uniform bool use_nmap = false;
uniform sampler2D nmap : filter_nearest, repeat_enable;
uniform vec2 nmap_size = vec2(16.0, 16.0);
uniform float nmap_strength = 1.0;
uniform bool srgb_out = false;   // true on renderers that sRGB-encode shader output (Vulkan)

varying vec3 wn;
varying vec3 wpos;
varying vec3 lpos;
varying vec3 lnrm;

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

float lum(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

float lin(float c) {
	return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
}

float enc(float c) {
	return srgb_out ? lin(c) : c;
}

void vertex() {
	wn = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lpos = VERTEX;
	lnrm = NORMAL;
}

void fragment() {
	// triplanar (blocky) projection: dominant axis of the geometric normal picks the plane
	vec3 an = abs(lnrm);
	vec2 uv;
	vec3 right;
	vec3 up;
	vec3 nax;
	if (an.y >= an.x && an.y >= an.z) {
		uv = vec2(lpos.x, lpos.z);
		right = vec3(1.0, 0.0, 0.0);
		up = vec3(0.0, 0.0, -1.0);
		nax = vec3(0.0, sign(lnrm.y), 0.0);
	} else if (an.x >= an.z) {
		uv = vec2(lpos.z, -lpos.y);
		right = vec3(0.0, 0.0, 1.0);
		up = vec3(0.0, 1.0, 0.0);
		nax = vec3(sign(lnrm.x), 0.0, 0.0);
	} else {
		uv = vec2(lpos.x, -lpos.y);
		right = vec3(1.0, 0.0, 0.0);
		up = vec3(0.0, 1.0, 0.0);
		nax = vec3(0.0, 0.0, sign(lnrm.z));
	}
	vec2 texel = floor(uv * tex_scale + tex_off) + vec2(0.5);

	vec3 n_world = normalize(wn);
	if (use_nmap) {
		vec3 nm = texture(nmap, texel / nmap_size).rgb * 2.0 - 1.0;
		nm.xy *= nmap_strength;
		vec3 nl = normalize(right * nm.x + up * nm.y + nax * max(nm.z, 0.05));
		n_world = normalize((MODEL_MATRIX * vec4(nl, 0.0)).xyz);
	}

	if (pass_mode == 2) {
		vec3 nv = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz) * 0.5 + vec3(0.5);
		ALBEDO = vec3(enc(nv.x), enc(nv.y), enc(nv.z));
	} else {
		vec3 ldir = normalize(light_dir);
		float att = 1.0;
		if (light_type == 1) {
			vec3 to_l = light_pos - wpos;
			ldir = normalize(to_l);
			att = clamp(1.0 - length(to_l) / max(light_range, 0.01), 0.0, 1.0);
		}
		float lit = dot(n_world, ldir) * 0.5 + 0.5;
		if (light_type == 1) {
			lit *= 0.25 + 0.75 * att;
		}
		lit = clamp(lit + light_bias, 0.0, 0.9999);
		float x = lit * float(bands);
		if (pass_mode == 0 && (dither_light > 0.0 || dither_shadow > 0.0) && VIEWPORT_SIZE.x < dither_max_res) {
			int bx = int(mod(FRAGCOORD.x, 4.0));
			int by = int(mod(FRAGCOORD.y, 4.0));
			float th = (BAYER[by * 4 + bx] + 0.5) / 16.0 - 0.5;
			float fr = x - floor(x);
			float boundary = fr < 0.5 ? floor(x) : floor(x) + 1.0;
			float strength = boundary <= float(base_band) ? dither_shadow : dither_light;
			x = clamp(x + th * strength, 0.0, float(bands) - 0.0001);
		}
		int idx = int(floor(x));
		vec3 band_col = texture(ramp, vec2((float(idx) + 0.5) / float(bands), 0.5)).rgb;
		vec3 base_col = texture(ramp, vec2((float(base_band) + 0.5) / float(bands), 0.5)).rgb;
		vec3 tc = base_col;
		if (use_tex) {
			tc = texture(tex, texel / tex_size).rgb;
		}
		if (pass_mode == 1) {
			ALBEDO = tc;
		} else if (use_tex) {
			float ratio = lum(band_col) / max(lum(base_col), 0.0001);
			ALBEDO = min(tc * ratio, vec3(1.0));
		} else {
			ALBEDO = band_col;
		}
	}
}
"""

## ID + depth pass. R/B = two base-10 digits of the part slot (codes 51 + digit*22, far from
## the crushed dark end), G = depth remapped to [0.15, 1]. `srgb_out` (detected at runtime)
## pre-compensates renderers that sRGB-encode the output so the bytes come back exact.
const ID := """
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform float id_hi = 0.0;   // tens digit code (see Pipeline.decode_slot)
uniform float id_lo = 0.0;   // ones digit code
uniform float dnear = 0.0;
uniform float dfar = 100.0;
uniform bool srgb_out = false;

varying float vdepth;

float lin(float c) {
	return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4);
}

float enc(float c) {
	return srgb_out ? lin(c) : c;
}

void vertex() {
	vdepth = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
}

void fragment() {
	float d = clamp((vdepth - dnear) / max(dfar - dnear, 0.001), 0.0, 1.0);
	ALBEDO = vec3(enc(id_hi), enc(0.15 + 0.85 * d), enc(id_lo));
}
"""

static var _color_shader: Shader
static var _id_shader: Shader


static func color_shader() -> Shader:
	if _color_shader == null:
		_color_shader = Shader.new()
		_color_shader.code = COLOR
	return _color_shader


static func id_shader() -> Shader:
	if _id_shader == null:
		_id_shader = Shader.new()
		_id_shader.code = ID
	return _id_shader
