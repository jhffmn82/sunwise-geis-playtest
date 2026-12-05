extends RefCounted

static var folders := {}


## The UI sizes portraits, pyre frames and visitors from their original painted dimensions.
static func texture(png: String) -> Texture2D:
	var path := png.get_basename() + ".webp"
	if not FileAccess.file_exists(path):
		return ImageTexture.create_from_image(Image.load_from_file(png)) if FileAccess.file_exists(png) else null
	var folder := path.get_base_dir()
	if not folders.has(folder):
		folders[folder] = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("sizes.json")))
	var size: Array = folders[folder][path.get_file().get_basename()]
	var tx := ImageTexture.create_from_image(Image.load_from_file(path))
	tx.set_size_override(Vector2i(size[0], size[1]))
	return tx
