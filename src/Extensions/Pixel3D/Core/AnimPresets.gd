extends RefCounted
## Built-in rigid animations. Each preset returns the animated transform of one part for a
## cycle position t in [0,1). Rotations / scales happen around `pivot` (ground, model centre).

const NAMES := ["None", "Turntable", "Bounce", "Hop (squash)", "Wobble", "Float", "Breathe",
	"Shake", "Walk bob", "Ripple", "Limb swing"]
const HINTS := {
	"None": "No procedural motion.",
	"Turntable": "Whole model spins 360° around the vertical axis.",
	"Bounce": "Ball-like bounce.",
	"Hop (squash)": "Jump with squash and stretch.",
	"Wobble": "Side-to-side tilt.",
	"Float": "Gentle hover with a slight twist.",
	"Breathe": "Subtle grow / shrink.",
	"Shake": "Quick left-right jitter.",
	"Walk bob": "Up-down bob with a roll (two steps per cycle).",
	"Ripple": "Parts bob one after another (best with many parts).",
	"Limb swing": "Parts swing from their top (select the limbs and tick 'Selected parts only').",
}


static func _about(xf: Transform3D, rot: Basis, pivot: Vector3) -> Transform3D:
	return Transform3D(rot, pivot - rot * pivot) * xf


static func _scale_about(xf: Transform3D, s: Vector3, pivot: Vector3) -> Transform3D:
	var b := Basis.from_scale(s)
	return Transform3D(b, pivot - b * pivot) * xf


static func pose(name_: String, xf: Transform3D, p, idx: int, n: int, t: float, amp: float,
		pivot: Vector3) -> Transform3D:
	var a := TAU * t
	match name_:
		"Turntable":
			return _about(xf, Basis(Vector3.UP, a), pivot)
		"Bounce":
			xf.origin.y += absf(sin(PI * t)) * 2.0 * amp
			return xf
		"Hop (squash)":
			var h := sin(PI * t)
			var g := (1.0 - h) * (1.0 - h)
			xf = _scale_about(xf, Vector3(1.0 + 0.10 * amp * g, 1.0 - 0.20 * amp * g, 1.0 + 0.10 * amp * g), pivot)
			xf.origin.y += h * 2.0 * amp
			return xf
		"Wobble":
			return _about(xf, Basis(Vector3.BACK, sin(a) * deg_to_rad(8.0) * amp), pivot)
		"Float":
			xf.origin.y += (sin(a) * 0.5 + 0.5) * 0.6 * amp
			return _about(xf, Basis(Vector3.UP, sin(a) * deg_to_rad(6.0) * amp), pivot)
		"Breathe":
			return _scale_about(xf, Vector3.ONE * (1.0 + 0.06 * amp * sin(a)), pivot)
		"Shake":
			xf.origin.x += sin(a * 3.0) * 0.15 * amp
			return xf
		"Walk bob":
			xf.origin.y += absf(sin(a)) * 0.3 * amp
			return _about(xf, Basis(Vector3.BACK, sin(a) * deg_to_rad(4.0) * amp), pivot)
		"Ripple":
			xf.origin.y += (sin(a + TAU * float(idx) / float(maxi(n, 1))) * 0.5 + 0.5) * 0.7 * amp
			return xf
		"Limb swing":
			var top: Vector3 = xf * Vector3(0.0, p.size.y * 0.5, 0.0)
			var ang := sin(a + float(idx % 2) * PI) * deg_to_rad(30.0) * amp
			return _about(xf, Basis(Vector3.RIGHT, ang), top)
	return xf
