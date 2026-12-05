extends Node

const Level = preload("res://scripts/level.gd")
const Paint = preload("res://scripts/painted_room.gd")
const EnemyArt = preload("res://scripts/web_enemy_art.gd")
static var rooms := {}
static var models := {}
static var court_art := {}
static var common_art := {}
static var track_file := ""
static var track: AudioStreamOggVorbis
static var departure_floor := ""
static var departure_room := ""
static var instance: Node
static var departing: Node
static var arriving: Node

static func enter(node: Node, path: String) -> void:
	install(node.get_tree())
	instance._mount.call_deferred(node, path)

func _mount(node: Node, path: String) -> void:
	var tree := get_tree()
	if not is_instance_valid(node) or tree.current_scene != node or is_instance_valid(arriving):
		return
	var scene: PackedScene = load(path)
	arriving = scene.instantiate()
	departing = node
	departing.process_mode = Node.PROCESS_MODE_DISABLED
	# Checkpoints in the incoming scene read SceneTree.current_scene during _ready.
	arriving.tree_entered.connect(func(): tree.current_scene = arriving, CONNECT_ONE_SHOT)
	tree.root.add_child(arriving)

static func drawn(node: Node) -> void:
	if arriving == node and is_instance_valid(departing):
		var window := JavaScriptBridge.get_interface("window")
		window.lastPreparedRoom.previousWasPresent = departing.is_inside_tree()
		instance._retire.call_deferred()

func _retire() -> void:
	if is_instance_valid(departing):
		if departing.get_parent():
			departing.get_parent().remove_child(departing)
		departing.queue_free()
	departing = null
	arriving = null

static func install(tree: SceneTree) -> void:
	if not is_instance_valid(instance):
		instance = new()
		instance.process_mode = Node.PROCESS_MODE_ALWAYS
		tree.root.add_child.call_deferred(instance)

static func first_room(floor_name: String) -> String:
	if floor_name == departure_floor:
		return departure_room
	for raw in FileAccess.get_file_as_string("res://floors/%s.txt" % floor_name).split("\n"):
		var line := raw.strip_edges()
		if not line.is_empty() and not line.begins_with(";"):
			var variants := line.get_slice(" ", 0).split("/")
			departure_floor = floor_name
			departure_room = variants[0] if variants.size() == 1 else variants[randi() % variants.size()]
			var main = load("res://scripts/main.gd")
			if main.FRIENDS.has(departure_room):
				var choices: Array = main.FRIENDS[departure_room]
				departure_room = choices.pick_random()
			return departure_room
	return ""

static func discard_except(room: String) -> void:
	for other in rooms.keys():
		if other != room:
			var slot: Dictionary = rooms[other]
			slot.level.free()
			if slot.paint != null:
				slot.paint.free()
			rooms.erase(other)
	if room != "hearth":
		court_art.clear()
		for model in models.values():
			model.free()
		models.clear()

static func take(room: String) -> Dictionary:
	var slot: Dictionary = rooms.get(room,{})
	rooms.erase(room)
	return slot

static func music(path: String) -> AudioStreamOggVorbis:
	if track_file != path.simplify_path() or track == null:
		track_file = path.simplify_path()
		track = AudioStreamOggVorbis.load_from_file(path)
	return track

static func art(path: String) -> Texture2D:
	if not common_art.has(path):
		common_art[path] = ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(path))
	return common_art[path]

static func court_texture(path: String, mipmaps: bool) -> ImageTexture:
	JavaScriptBridge.get_interface("window").noteHearthPicture(path, mipmaps)
	if court_art.has(path):
		var texture: ImageTexture = court_art[path]
		court_art.erase(path)
		return texture
	var im := preload("res://scripts/web_image.gd").read(path)
	if mipmaps:
		im.generate_mipmaps()
	return ImageTexture.create_from_image(im)

func _process(_dt: float) -> void:
	var page := JavaScriptBridge.get_interface("window")
	if not page.hasRoomJob:
		return
	var job = page.takeRoomJob()
	if job == null:
		return
	var room := str(job.room)
	match str(job.type):
		"music":
			music(str(job.file))
			page.preparedTrack = str(job.track)
		"wheel":
			load("res://scripts/spells.gd").prepare_web_wheel()
			page.roadWheelReady = true
		"geometry":
			var level := Level.new()
			level.load_file("res://levels/%s.txt" % room, bool(job.labels))
			rooms[room] = {level = level, paint = null, built = false}
			if bool(job.painted):
				var paint := Paint.new()
				rooms[room].paint = paint
		"paint", "enemy", "common", "court", "rival":
			var pixels := JavaScriptBridge.js_buffer_to_packed_byte_array(job.pixels)
			var format := Image.FORMAT_R8 if str(job.type) == "paint" and bool(job.redOnly) else Image.FORMAT_RGBA8
			if str(job.type) == "enemy":
				format = Image.FORMAT_DXT5
			var img := Image.create_from_data(int(job.width),int(job.height),false,format,pixels)
			if str(job.type) == "rival":
				preload("res://scripts/web_poses.gd").rivals[str(job.file)] = ImageTexture.create_from_image(img)
			elif str(job.type) == "court":
				if bool(job.mipmaps):
					img.generate_mipmaps()
				court_art[str(job.file)] = ImageTexture.create_from_image(img)
			elif str(job.type) == "common":
				common_art[str(job.file)] = ImageTexture.create_from_image(img)
			elif str(job.type) == "enemy":
				EnemyArt.put(str(job.file),img)
			elif rooms.has(room):
				var tex := ImageTexture.create_from_image(img)
				if int(job.logicalW) > 0:
					tex.set_size_override(Vector2i(int(job.logicalW),int(job.logicalH)))
				rooms[room].paint._cache[str(job.file)] = tex
		"assemble":
			if rooms.has(room) and rooms[room].paint != null:
				rooms[room].paint.load_room(Paint.build_dir(room))
				rooms[room].built = true
		"model":
			if models.has(str(job.file)):
				page.finishRoomJob()
				return
			var doc := GLTFDocument.new()
			var state := GLTFState.new()
			if doc.append_from_file(str(job.file),state) == OK:
				var model := doc.generate_scene(state)
				if model != null:
					models[str(job.file)] = model
	page.finishRoomJob()
