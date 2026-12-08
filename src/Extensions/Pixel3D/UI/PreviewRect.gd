extends Control
## Shows the final pixel-art image with integer scaling over a checkerboard.

var tex: ImageTexture
var img_size := Vector2i(64, 64)
var _checker: ImageTexture


func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	custom_minimum_size = Vector2(220, 220)
	var c := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	c.fill(Color(0.30, 0.30, 0.34))
	c.fill_rect(Rect2i(0, 0, 8, 8), Color(0.22, 0.22, 0.26))
	c.fill_rect(Rect2i(8, 8, 8, 8), Color(0.22, 0.22, 0.26))
	_checker = ImageTexture.create_from_image(c)


func set_image(img: Image) -> void:
	if img == null or img.is_empty():
		return
	tex = ImageTexture.create_from_image(img)
	img_size = img.get_size()
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.12, 0.12, 0.15))
	if tex == null:
		return
	var s := minf(size.x / float(img_size.x), size.y / float(img_size.y))
	if s >= 1.0:
		s = floorf(s)
	var dsz := Vector2(img_size) * s
	var off := ((size - dsz) * 0.5).floor()
	var r := Rect2(off, dsz)
	draw_texture_rect(_checker, r, true)
	draw_texture_rect(tex, r, false)
	draw_rect(r.grow(1), Color(1, 1, 1, 0.18), false, 1.0)
