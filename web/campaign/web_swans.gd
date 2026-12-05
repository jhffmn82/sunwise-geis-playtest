extends RefCounted

# Both swans use the same recent sheets. The final swan releases them before the next room.
const BUDGET := 24 * 1024 * 1024
static var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_swans.json"))
static var pages := {}
static var bytes := 0

static func frame(name: String) -> Dictionary:
	var data: Array = layout[name]
	var path: String = data[0]
	var page: Dictionary
	if pages.has(path):
		page = pages[path]
		pages.erase(path)
	else:
		var image := Image.load_from_file(path)
		var size := image.get_data_size()
		while bytes + size > BUDGET and not pages.is_empty():
			var oldest: String = pages.keys()[0]
			bytes -= int(pages[oldest].size_bytes)
			pages.erase(oldest)
		page = {texture = ImageTexture.create_from_image(image), frames = {}, size_bytes = size}
		bytes += size
	pages[path] = page
	if not page.frames.has(name):
		var texture := AtlasTexture.new()
		texture.atlas = page.texture
		texture.region = Rect2(data[1], data[2], data[3], data[4])
		texture.filter_clip = true
		page.frames[name] = {tex = texture, size = texture.region.size, off = Vector2(data[5], data[6]), head = Vector2(data[7], data[8])}
	return page.frames[name]

static func clear() -> void:
	pages.clear()
	bytes = 0
