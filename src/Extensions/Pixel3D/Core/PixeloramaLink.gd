extends RefCounted
## Everything that touches the open Pixelorama project.

const Pipeline = preload("res://src/Extensions/Pixel3D/Core/Pipeline.gd")

var api: Node
var tree: SceneTree
var linked_layer = null  ## (legacy single layer)
var linked := {}         ## key ("p<id>", "final", "pass:Normals"...) -> Pixelorama layer object


func _init(a: Node, t: SceneTree) -> void:
	api = a
	tree = t


func available() -> bool:
	return api != null and get_project() != null


func get_project():
	if api == null:
		return null
	var pr = api.get("project")
	if pr == null:
		return null
	var cur = pr.get("current_project")
	if cur == null and pr.has_method("get_current_project"):
		cur = pr.get_current_project()
	return cur


func project_size() -> Vector2i:
	var p = get_project()
	if p == null:
		return Vector2i.ZERO
	return Vector2i(p.size)


func project_name() -> String:
	var p = get_project()
	return str(p.name) if p != null else ""


## Copy of the current cel's image (for the reference plane), or null.
func current_cel_image() -> Image:
	if api == null:
		return null
	var pr = api.get("project")
	if pr == null or not pr.has_method("get_current_cel"):
		return null
	var cel = pr.get_current_cel()
	if cel != null and cel.has_method("get_image"):
		var src = cel.get_image()
		if src is Image:
			var im := Image.new()
			im.copy_from(src)
			im.convert(Image.FORMAT_RGBA8)
			return im
	return null


## Model JSON stored on the current layer (round-trips inside the .pxo), or "".
func read_layer_model() -> String:
	var p = get_project()
	if p == null:
		return ""
	var order: Array = [p.current_layer]
	for i in p.layers.size():
		order.append(i)
	for li in order:
		if li < 0 or li >= p.layers.size():
			continue
		var ud = p.layers[li].get("user_data")
		if ud is String and ud.begins_with("{") and ud.contains("\"pixel3d\""):
			return ud
	return ""


func replace_current_cel(img: Image, fit_mode: int) -> String:
	var p = get_project()
	if p == null:
		return "No Pixelorama project is open."
	var pr = api.get("project")
	var fitted := Pipeline.fit_to_canvas(img, Vector2i(p.size), fit_mode)
	pr.set_pixelcel_image(fitted, p.current_frame, p.current_layer)
	return ""


## Adds a new pixel layer above the current one and puts `images` on consecutive
## frames starting at the current frame (frames are appended when missing).
func send_to_new_layer(images: Array, layer_name: String, model_json: String, fit_mode: int) -> String:
	var p = get_project()
	if p == null:
		return "No Pixelorama project is open."
	var pr = api.get("project")
	var above: int = p.current_layer
	var frame0: int = p.current_frame
	var before: int = p.layers.size()
	pr.add_new_layer(above, layer_name, 0)
	await tree.process_frame
	var li: int = p.current_layer
	if p.layers.size() == before:
		return "Pixelorama did not create the layer."
	if li == above or li >= p.layers.size():
		li = mini(above + 1, p.layers.size() - 1)
	var layer = p.layers[li]
	linked_layer = layer
	layer.name = layer_name
	if layer.get("user_data") != null:
		layer.set("user_data", model_json)
	for i in images.size():
		var fi := frame0 + i
		while p.frames.size() <= fi:
			pr.add_new_frame(p.frames.size() - 1)
			await tree.process_frame
		var fitted := Pipeline.fit_to_canvas(images[i], Vector2i(p.size), fit_mode)
		pr.set_pixelcel_image(fitted, fi, li)
	return ""


## One Pixelorama layer per entry, kept in sync between calls (created once, then updated).
## entries: [{"key": String, "name": String, "images": [Image per frame], "visible": bool}]
## The model JSON is stored on the first layer so the .pxo carries it.
func sync_layers(entries: Array, fit_mode: int, model_json: String, start_frame := -1) -> String:
	var p = get_project()
	if p == null:
		return "No Pixelorama project is open."
	var pr = api.get("project")
	var f0: int = p.current_frame if start_frame < 0 else start_frame
	var max_frames := 1
	for e in entries:
		max_frames = maxi(max_frames, e.images.size())
	while p.frames.size() < f0 + max_frames:
		pr.add_new_frame(p.frames.size() - 1)
		await tree.process_frame
	var anchor: int = p.current_layer
	var seen := {}
	var first_layer = null
	for e in entries:
		seen[e.key] = true
		var li := -1
		if linked.has(e.key):
			li = p.layers.find(linked[e.key])
		if li < 0:
			var before: int = p.layers.size()
			pr.add_new_layer(anchor, e.name, 0)
			await tree.process_frame
			if p.layers.size() == before:
				return "Pixelorama did not create the layer '%s'." % e.name
			li = p.current_layer
			if li == anchor or li >= p.layers.size():
				li = mini(anchor + 1, p.layers.size() - 1)
			linked[e.key] = p.layers[li]
			if p.layers[li].get("visible") != null:
				p.layers[li].set("visible", bool(e.get("visible", true)))
		anchor = li
		var layer = p.layers[li]
		layer.name = e.name
		if first_layer == null:
			first_layer = layer
		for i in e.images.size():
			var fitted := Pipeline.fit_to_canvas(e.images[i], Vector2i(p.size), fit_mode)
			pr.set_pixelcel_image(fitted, f0 + i, li)
	if first_layer != null and first_layer.get("user_data") != null:
		first_layer.set("user_data", model_json)
	# layers of objects that no longer exist: blank them out instead of deleting user work
	for k in linked.keys():
		if seen.has(k):
			continue
		var li2: int = p.layers.find(linked[k])
		if li2 >= 0:
			var blank := Image.create(p.size.x, p.size.y, false, Image.FORMAT_RGBA8)
			for i in max_frames:
				pr.set_pixelcel_image(blank, f0 + i, li2)
			var nm := str(p.layers[li2].name)
			if not nm.begins_with("(removed) "):
				p.layers[li2].name = "(removed) " + nm
		linked.erase(k)
	return ""


func has_link() -> bool:
	var p = get_project()
	return p != null and linked_layer != null and p.layers.find(linked_layer) >= 0


func linked_name() -> String:
	return str(linked_layer.name) if linked_layer != null else ""


## Overwrites the cel of the linked layer on the current frame. "NO_LINK" if there is none.
func update_linked(img: Image, model_json: String, fit_mode: int) -> String:
	var p = get_project()
	if p == null:
		return "No Pixelorama project is open."
	var li: int = p.layers.find(linked_layer) if linked_layer != null else -1
	if li < 0:
		return "NO_LINK"
	var pr = api.get("project")
	var fitted := Pipeline.fit_to_canvas(img, Vector2i(p.size), fit_mode)
	pr.set_pixelcel_image(fitted, p.current_frame, li)
	if linked_layer.get("user_data") != null:
		linked_layer.set("user_data", model_json)
	return ""


## New project (own tab) with one frame per image.
func send_to_new_project(images: Array, project_name_: String) -> String:
	if api == null or images.is_empty():
		return "Pixelorama is not available."
	var pr = api.get("project")
	var first: Image = images[0]
	var np = pr.new_project([], project_name_, Vector2(first.get_width(), first.get_height()), Color(0, 0, 0, 0))
	await tree.process_frame
	if np == null:
		np = get_project()
	for i in images.size():
		while np.frames.size() <= i:
			pr.add_new_frame(np.frames.size() - 1)
			await tree.process_frame
		pr.set_pixelcel_image(images[i], i, 0)
	return ""
