extends RefCounted

static var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_enemies.json"))
static var pages := {}
static var sizes: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_enemy_pages.json"))

static func put(path: String, image: Image) -> void:
	if image.is_compressed() and not RenderingServer.has_os_feature("s3tc"):
		image.decompress()
	var tex := ImageTexture.create_from_image(image)
	var size: Array = sizes[path]
	if size.size() == 4:
		tex.set_size_override(Vector2i(int(size[2]),int(size[3])))
	pages[path] = {tex = tex, frames = {}}

static func acquire(path: String) -> Dictionary:
	if not pages.has(path):
		var size: Array = sizes[path]
		var bytes := FileAccess.get_file_as_bytes(path).decompress(int(size[0])*int(size[1]),FileAccess.COMPRESSION_DEFLATE)
		put(path, Image.create_from_data(int(size[0]),int(size[1]),false,Image.FORMAT_DXT5,bytes))
		JavaScriptBridge.get_interface("window").enemyPageMiss(path)
	return pages[path]

static func trim() -> void:
	var window := JavaScriptBridge.get_interface("window")
	for path in pages.keys():
		if not window.keepEnemyPage(path):
			pages.erase(path)

static func pixels(texture: Texture2D) -> Image:
	if texture is AtlasTexture:
		var source: Image = texture.atlas.get_image()
		if source.is_compressed():
			source.decompress()
		var image := Image.create_empty(texture.get_width(),texture.get_height(),false,source.get_format())
		image.blit_rect(source, Rect2i(texture.region), Vector2i(texture.margin.position))
		return image
	return texture.get_image()

static func texture(path: String) -> Texture2D:
	var key := path.simplify_path().trim_prefix("/campaign/").replace("res://","greybox/")
	var base := key.get_base_dir()
	while not base.is_empty() and base != ".":
		if layout.has(base):
			var row: Array = layout[base].get(key.trim_prefix(base + "/"), [])
			if not row.is_empty():
				return frame(row)
			break
		base = base.get_base_dir()
	JavaScriptBridge.get_interface("window").enemyPageMiss(path)
	return ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(path))

static func frame(row: Array) -> AtlasTexture:
	var path: String = row[0]
	var page := acquire(path)
	var pos := Vector2(row[1], row[2])
	if not page.frames.has(pos):
		var tex := AtlasTexture.new()
		tex.atlas = page.tex
		tex.filter_clip = true
		tex.region = Rect2(pos, Vector2(row[3], row[4]))
		tex.margin = Rect2(row[5], row[6], row[7] - row[3], row[8] - row[4])
		page.frames[pos] = tex
	return page.frames[pos]

static func prepare(set_path: String, c: Dictionary) -> Dictionary:
	if c.pending.is_empty():
		return c
	var records: Dictionary = layout[set_path.simplify_path().trim_prefix("/campaign/").trim_suffix("/")]
	for move in c.man.moves:
		for file in c.man.moves[move].frames:
			var row: Array = records[file]
			c.tex[move].append(row)
	var first: Array = records[c.man.moves[c.man.moves.keys()[0]].frames[0]]
	c.body = Rect2(first[5] - c.man.pivot[0], first[6] - c.man.pivot[1], first[3], first[4]).grow(-6.0)
	c.pending.clear()
	return c
