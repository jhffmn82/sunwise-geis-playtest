extends RefCounted

static var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_poses.json"))
static var sheets := {}
static var rivals := {}

static func frame(directory: String, id: String, cropped := false) -> Texture2D:
	var actor: Dictionary = layout.get(directory.trim_prefix("/campaign/greybox/").trim_prefix("res://"), {})
	if not actor.has(id):
		return null
	var row: Array = actor[id]
	var name: String = row[0]
	var atlas: ImageTexture = rivals.get(name, sheets.get(name))
	if atlas == null:
		var image := Image.load_from_file(name)
		if image == null:
			return null
		atlas = ImageTexture.create_from_image(image)
		if sheets.size() >= 20:
			sheets.erase(sheets.keys()[0])
		sheets[name] = atlas
	var pose := AtlasTexture.new()
	pose.atlas = atlas
	pose.filter_clip = true
	pose.region = Rect2(row[1],row[2],row[3],row[4])
	if not cropped:
		pose.margin = Rect2(row[5],row[6],row[7]-row[3],row[8]-row[4])
	return pose
