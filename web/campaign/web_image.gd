extends RefCounted

static func read(path: String) -> Image:
	if path.ends_with(".png") and FileAccess.file_exists(path + ".campaign-webp"):
		var im := Image.new()
		if im.load_webp_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
			return im
		return null
	return Image.load_from_file(path)
