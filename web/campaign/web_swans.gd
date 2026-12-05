extends RefCounted

# Both swans use the same recent sheets. The final swan releases them before the next room.
static var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_swans.json"))

static func frame(name: String) -> Dictionary:
	var data: Array = layout[name]
	var path: String = data[0]
	var page: Dictionary = preload("res://scripts/web_enemy_art.gd").acquire(path)
	if not page.frames.has(name):
		var texture := AtlasTexture.new()
		texture.atlas = page.tex
		texture.region = Rect2(data[1], data[2], data[3], data[4])
		texture.filter_clip = true
		page.frames[name] = {tex = texture, size = texture.region.size, off = Vector2(data[5], data[6]), head = Vector2(data[7], data[8])}
	return page.frames[name]

