extends RefCounted
## Reads Pixelorama's palette + tool colour (defensive: API differs per version).

const FALLBACK := ["#1a1c2c", "#5d275d", "#b13e53", "#ef7d57", "#ffcd75", "#a7f070", "#38b764",
	"#257179", "#29366f", "#3b5dc9", "#41a6f6", "#73eff7", "#f4f4f4", "#94b0c2", "#566c86", "#333c57"]

var api: Node


func _init(a: Node = null) -> void:
	api = a


func _sub(name: String):
	if api == null:
		return null
	return api.get(name)


func palette_name() -> String:
	var pal = _current_palette()
	if pal != null and pal.get("name") != null:
		return str(pal.get("name"))
	return "Built-in (Sweetie 16)"


func _current_palette():
	var p = _sub("palette")
	if p == null or not p.has_method("autoload"):
		return null
	var palettes = p.autoload()
	if palettes == null:
		return null
	return palettes.get("current_palette")


func is_pixelorama_palette() -> bool:
	return _current_palette() != null


func get_palette() -> PackedColorArray:
	var out := PackedColorArray()
	var pal = _current_palette()
	if pal != null:
		var cols = pal.get("colors")
		if cols is Dictionary:
			var keys: Array = cols.keys()
			keys.sort()
			for k in keys:
				var c = cols[k]
				if c is Color:
					out.append(c)
				elif c is Object and c.get("color") is Color:
					out.append(c.get("color"))
		elif cols is Array:
			for c in cols:
				if c is Color:
					out.append(c)
				elif c is Object and c.get("color") is Color:
					out.append(c.get("color"))
	if out.is_empty():
		for h in FALLBACK:
			out.append(Color(h))
	return out


## Left-mouse tool colour of Pixelorama, or null.
func tool_color():
	var t = _sub("tools")
	if t == null or not t.has_method("autoload"):
		return null
	var tools = t.autoload()
	if tools != null and tools.has_method("get_assigned_color"):
		var c = tools.get_assigned_color(MOUSE_BUTTON_LEFT)
		if c is Color:
			return c
	return null
