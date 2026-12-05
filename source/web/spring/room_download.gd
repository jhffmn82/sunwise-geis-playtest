extends RefCounted

static var mounted := {}


static func open(room: String, tree: SceneTree) -> bool:
	if not OS.has_feature("web"):
		return true
	var page := JavaScriptBridge.get_interface("window")
	page.fetchSpringRoom(room)
	while page.springFiles == null:
		await tree.process_frame
	var paths: Array = JSON.parse_string(str(page.springFiles))
	for path: String in paths:
		if mounted.has(path):
			continue
		if not ProjectSettings.load_resource_pack(path):
			page.springError("The room could not open. Reload to try again.")
			return false
		mounted[path] = true
	return true
