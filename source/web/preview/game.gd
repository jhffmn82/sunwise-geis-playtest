extends SceneTree
## Only the local browser launcher runs this entry point.

var audio := AudioEffectCapture.new()
var relay := Thread.new()
var lock := Mutex.new()
var connected := false
var closed := false
var stopping := false
var inbox: Array[Dictionary] = []
var announce_ready := false
var outgoing_frame := PackedByteArray()
var started := false
var in_flight := 0
var encode_task := -1
var skipped_frame := false
var requested_width := 960
var sample_started := 0
var displayed_frames := 0
var opening_ready := false
var drawn_scene := 0
var drawn_size := Vector2i.ZERO
var black_since := -1


func _initialize() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(960, 540)
	root.position = Vector2i(-16000, -16000)
	audio.buffer_length = 0.5
	AudioServer.add_bus_effect(0, audio)
	RenderingServer.frame_post_draw.connect(_after_draw)
	var port := OS.get_environment("SUNWISE_PREVIEW_PORT")
	if port.is_empty():
		port = "8765"
	if relay.start(_stream.bind(port, OS.get_environment("SUNWISE_PREVIEW_TOKEN"), int(AudioServer.get_mix_rate()))) != OK:
		quit(1)


# Keep capture and the socket on one thread so a room load or GPU readback
# cannot starve the audio device's ring buffer or delay already mixed sound.
func _stream(port: String, token: String, rate: int) -> void:
	var socket := WebSocketPeer.new()
	socket.handshake_headers = ["X-Preview: " + token]
	socket.outbound_buffer_size = 2097152
	var chunk := maxi(1, roundi(rate * 0.02))
	var packet := PackedByteArray()
	packet.resize(1 + 4 * chunk)
	packet[0] = 1
	var online := false
	var err := socket.connect_to_url("ws://127.0.0.1:%s/frames" % port)
	while err == OK:
		socket.poll()
		var state := socket.get_ready_state()
		lock.lock()
		var done := stopping
		lock.unlock()
		if done or state == WebSocketPeer.STATE_CLOSED:
			break
		if state == WebSocketPeer.STATE_OPEN:
			if not online:
				online = true
				audio.clear_buffer()
				socket.send_text(JSON.stringify({"sampleRate": rate}))
				lock.lock()
				connected = true
				lock.unlock()
			while socket.get_available_packet_count() > 0:
				var input = JSON.parse_string(socket.get_packet().get_string_from_utf8())
				if input is Dictionary:
					lock.lock()
					inbox.append(input)
					lock.unlock()
			while audio.get_frames_available() >= chunk:
				var pcm := audio.get_buffer(chunk)
				for i in pcm.size():
					packet.encode_s16(1 + 4 * i, roundi(clampf(pcm[i].x, -1.0, 1.0) * 32767))
					packet.encode_s16(3 + 4 * i, roundi(clampf(pcm[i].y, -1.0, 1.0) * 32767))
				err = socket.put_packet(packet)
				if err != OK:
					break
			lock.lock()
			var ready := announce_ready
			announce_ready = false
			var frame := PackedByteArray()
			if socket.get_current_outbound_buffered_amount() < 65536:
				frame = outgoing_frame
				outgoing_frame = PackedByteArray()
			lock.unlock()
			if ready:
				socket.send_text('{"inputReady":true}')
			if not frame.is_empty() and err == OK:
				err = socket.put_packet(frame)
		OS.delay_msec(4)
	lock.lock()
	closed = true
	lock.unlock()


func _process(_delta: float) -> bool:
	lock.lock()
	var ended := closed
	var online := connected
	var events := inbox
	inbox = []
	lock.unlock()
	if ended:
		return true
	if not online:
		return false
	if not started:
		started = true
		change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene"))
	if not opening_ready and current_scene != null and current_scene.scene_file_path == "res://scenes/opening.tscn":
		opening_ready = true
		lock.lock()
		announce_ready = true
		lock.unlock()
	for input in events:
		_browser_input(input)
	return false


func _after_draw() -> void:
	if encode_task != -1 and WorkerThreadPool.is_task_completed(encode_task):
		WorkerThreadPool.wait_for_task_completion(encode_task)
		encode_task = -1
		if skipped_frame:
			in_flight -= 1
	if not opening_ready or current_scene == null:
		drawn_scene = 0
		return
	var scene_id := current_scene.get_instance_id()
	if drawn_scene != scene_id or drawn_size != root.size:
		drawn_scene = scene_id
		drawn_size = root.size
		return
	if encode_task != -1 or in_flight >= 3:
		return
	lock.lock()
	var pending := not outgoing_frame.is_empty()
	lock.unlock()
	if pending:
		return
	var frame := root.get_texture().get_image()
	if frame != null and not frame.is_empty():
		in_flight += 1
		encode_task = WorkerThreadPool.add_task(_encode.bind(frame))


func _encode(frame: Image) -> void:
	skipped_frame = false
	# A newly allocated viewport or movie texture can briefly return black.
	# Hold the previous painting for a transient clear, then allow a real fade.
	if _is_black(frame):
		var now := Time.get_ticks_msec()
		if black_since == -1:
			black_since = now
		if now - black_since < 120:
			skipped_frame = true
			return
	else:
		black_since = -1
	var packet := PackedByteArray([0])
	packet.append_array(frame.save_jpg_to_buffer(0.78))
	lock.lock()
	outgoing_frame = packet
	lock.unlock()


func _is_black(frame: Image) -> bool:
	for y in 5:
		for x in 9:
			var c := frame.get_pixel((2 * x + 1) * frame.get_width() / 18, (2 * y + 1) * frame.get_height() / 10)
			if maxf(c.r, maxf(c.g, c.b)) > 0.015:
				return false
	return true


func _finalize() -> void:
	lock.lock()
	stopping = true
	lock.unlock()
	if relay.is_started():
		relay.wait_to_finish()
	if encode_task != -1:
		WorkerThreadPool.wait_for_task_completion(encode_task)


func _browser_input(input: Dictionary) -> void:
	match input.get("type", ""):
		"displayed":
			in_flight = maxi(0, in_flight - 1)
			_track_delivery()
		"viewport":
			requested_width = clampi(roundi(float(input.get("width", 960)) / 16), 20, 120) * 16
			_resize(mini(requested_width, 1280))
		"key":
			var key := OS.find_keycode_from_string(str(input.get("key", "")))
			if key == KEY_NONE:
				return
			var event := InputEventKey.new()
			event.physical_keycode = key
			event.keycode = key
			event.pressed = input.get("down", false)
			Input.parse_input_event(event)
		"motion", "click":
			var at := Vector2(clampf(input.get("x", 0.0), 0, 1), clampf(input.get("y", 0.0), 0, 1))
			at *= Vector2(root.size)
			var event: InputEventMouse
			if input.type == "click":
				var button := InputEventMouseButton.new()
				button.button_index = clampi(input.get("button", 1), 1, 5)
				button.pressed = input.get("down", false)
				event = button
			else:
				event = InputEventMouseMotion.new()
			event.position = at
			event.global_position = at
			Input.parse_input_event(event)
		"button":
			var event := InputEventJoypadButton.new()
			event.button_index = clampi(input.get("index", 0), 0, JOY_BUTTON_MAX - 1)
			event.pressed = input.get("down", false)
			Input.parse_input_event(event)
		"axis":
			var event := InputEventJoypadMotion.new()
			event.axis = clampi(input.get("axis", 0), 0, JOY_AXIS_MAX - 1)
			event.axis_value = clampf(input.get("value", 0.0), -1, 1)
			Input.parse_input_event(event)


func _resize(width: int) -> void:
	root.size = Vector2i(width, width * 9 / 16)
	sample_started = Time.get_ticks_msec()
	displayed_frames = 0


func _track_delivery() -> void:
	var now := Time.get_ticks_msec()
	var elapsed := now - sample_started
	displayed_frames += 1
	if elapsed < 3000:
		return
	var fps := displayed_frames * 1000.0 / elapsed
	var width := root.size.x
	var floor_width := mini(requested_width, 640)
	if elapsed < 5000 and fps < 27 and width > floor_width:
		_resize(maxi(floor_width, width - 192))
	elif fps > 48 and width < requested_width:
		_resize(mini(requested_width, width + 128))
	else:
		sample_started = now
		displayed_frames = 0
