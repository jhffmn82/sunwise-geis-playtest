extends Node
## The existing hearth runs in the road's scene tree so the current walk survives the visit.

const ORDER := ["spring", "summer", "autumn", "winter", "night"]
const PROFILE := "user://fire_visits.cfg"
const Save := preload("res://scripts/campaign_save.gd")
const VISITORS := {
	spring = [
		["Bláthnaid", "fire_bloom", "res://art/border/bloom_stand.webp", 121],
		["Réaltín", "fire_reader", "hearth/art/starreader.png", 154]],
	summer = [
		["Gaothnait", "fire_wind", "sprites/wind/hearth/wind-v3/idle_left/000.png", 136],
		["Faolán", "fire_runner", "hearth/art/runner.png", 155]],
	autumn = [["Seanchán", "fire_almanac", "hearth/art/almanac.png", 128]],
	winter = [["Fionnait", "fire_frost", "sprites/frost/hearth/idle_left/000.png", 139]],
}
static var last_fire := ""
static var just_trained := false
static var visits := ConfigFile.new()
static var loaded := false
var hearth


static func met(which: String) -> bool:
	if not loaded:
		if not reviewing() and FileAccess.file_exists(PROFILE):
			var err := visits.load(PROFILE)
			if err != OK:
				push_warning("Could not read fire visits: " + error_string(err))
		loaded = true
	return visits.get_value("fires", which, false)


static func arrive(which: String) -> void:
	met(which)
	last_fire = which
	Save.data.set_value("campaign", "hearth_fire", which)
	visits.set_value("fires", which, true)
	visits.set_value("hearth", "last_fire", which)
	if reviewing():
		return
	var err := visits.save(PROFILE)
	if err != OK:
		push_warning("Could not save fire visit: " + error_string(err))
	Save.checkpoint(false)


static func fall(outs: int) -> void:
	last_fire = ""
	Save.data.set_value("campaign", "hearth_fire", "")
	Save.data.set_value("campaign", "wake", "first" if outs == 1 else "later")
	Save.checkpoint(false)


static func complete_practice() -> void:
	met("spring")
	just_trained = true
	visits.set_value("hearth", "tutorial_complete", true)
	if not reviewing():
		var err := visits.save(PROFILE)
		if err != OK:
			push_warning("Could not save tutorial completion: " + error_string(err))
	Save.checkpoint(false)


static func stars_path() -> String:
	return "user://review_stars.json" if reviewing() else ProjectSettings.globalize_path("res://").path_join("../hearth/save/stars.json").simplify_path()


static func reviewing() -> bool:
	return "--review-fire" in OS.get_cmdline_user_args()


func _ready() -> void:
	for music: AudioStreamPlayer in get_tree().get_nodes_in_group("road_music"):
		music.stop()
		music.queue_free()
	var road = load("res://scripts/b1_rewards.gd")
	var path := ProjectSettings.globalize_path("res://").path_join("../hearth/hearth.gd").simplify_path()
	hearth = load(path).new()
	if reviewing() and "--all-bearers" in OS.get_cmdline_user_args():
		for fire in ORDER:
			visits.set_value("fires", fire, true)
	for key in ["spring", "summer", "winter", "night"]:
		if met(key):
			hearth.unlocked_bearers.append(key)
	hearth.bearer = chosen_bearer()
	hearth.bearer_changed.connect(_remember_bearer)
	hearth.stage = ORDER.find(last_fire) + 1
	for i in ORDER.size():
		if met(ORDER[i]):
			hearth.stage = maxi(hearth.stage, i + 1)
	hearth.campaign_return = "opening" if last_fire.is_empty() else last_fire
	hearth.practice_available = hearth.stage == 0 and last_fire.is_empty()
	hearth.guide_practice = hearth.practice_available and not visits.get_value("hearth", "tutorial_complete", false)
	if hearth.practice_available and not hearth.guide_practice:
		hearth.campaign_return = "trained"
	if hearth.practice_available and visits.get_value("hearth", "opening_complete", false):
		hearth.campaign_return = "trained"
	hearth.wake_dialogue = Save.data.get_value("campaign", "wake", "")
	hearth.road_cinders = road.cinders
	hearth.stars_path = stars_path()
	if Save.active:
		hearth.saved_stars = Save.data.get_value("wallet", "stars", [])
		hearth.buy_star = Save.purchase
		Save.checkpoint(false)
	hearth.gate_crossed.connect(_depart, CONNECT_ONE_SHOT)
	get_tree().set_auto_accept_quit(true)
	add_child(hearth)
	if Save.active:
		add_child(preload("res://ui/campaign_menu.gd").new())
	hearth.visit.opening_completed.connect(_remember_opening)
	hearth.visit.practice_requested.connect(_start_practice, CONNECT_ONE_SHOT)
	if just_trained:
		just_trained = false
		hearth.her.position = hearth.dummy_at + Vector3(-0.75, 0, 0.85)
		hearth.her.reset_physics_interpolation()
		hearth._frame_court()
		hearth.cam.reset_physics_interpolation()
	if not InputMap.has_action("jump"):
		preload("res://scripts/controls.gd").setup()
	hearth.visit.handoff_requested.connect(_show_handoff)
	hearth.visit.service_requested.connect(_show_service)
	if hearth.wake_dialogue.is_empty():
		_welcome_next.call_deferred()
	else:
		hearth.visit.wake_completed.connect(_finish_wake, CONNECT_ONE_SHOT)


func _finish_wake() -> void:
	Save.data.erase_section_key("campaign", "wake")
	Save.checkpoint(false)
	_welcome_next.call_deferred()


func _remember_opening() -> void:
	if Save.active:
		visits.set_value("hearth", "opening_complete", true)
		var err := visits.save(PROFILE)
		if err != OK:
			push_warning("Could not save the opening visit: " + error_string(err))


func _welcome_next() -> void:
	for npc in Save.SERVICE_COST:
		if hearth.talk_spot.has(npc) and not Save.data.get_value("welcomed", npc, false):
			hearth.visit._open_service(npc)
			return


func _show_service(npc: String, done: Callable) -> void:
	var visit = hearth.visit
	var scene: String = visit.OTHERS[npc]
	var close := func():
		done.call()
		_welcome_next.call_deferred()
	if not Save.data.get_value("welcomed", npc, false):
		visit.say(visit.lines(scene, "", "arrival"), func():
			Save.remember_welcome(npc)
			_service_offer(npc, scene, close))
	else:
		_service_offer(npc, scene, close)


func _service_offer(npc: String, scene: String, close: Callable) -> void:
	var visit = hearth.visit
	if Save.service_unlocked(npc):
		visit.say(visit.lines(scene, "", "unlocked"), _open_service_page.bind(npc, close))
		return
	var price: int = Save.SERVICE_COST[npc]
	var offer: Array = visit.lines(scene, "", "offer")
	for line in offer:
		line[1] = str(line[1]).format({"cost": price})
	visit.ask_service(offer, price, func(pay: bool):
		if not pay:
			close.call()
			return
		var err := Save.unlock_service(npc)
		if err != OK:
			visit.say(visit.lines(scene, "", "short" if err == ERR_UNAVAILABLE else "save failed"), close)
			return
		visit.cinders = load("res://scripts/b1_rewards.gd").cinders
		visit.refresh()
		visit.say(visit.lines(scene, "", "unlocked"), _open_service_page.bind(npc, close)))


func _open_service_page(npc: String, done: Callable) -> void:
	hearth.visit.busy = true
	hearth.dim_to = 1.0
	var page := preload("res://ui/hearth_service.gd").new()
	if npc == "Old runner":
		page.open_yard(self, done)
	else:
		page.open_almanac(self, hearth.bearer, done)


func _show_handoff(guest: String, current: String, invitation: String, done: Callable) -> void:
	preload("res://ui/ui.gd").handoff(self, guest, current, invitation, done)


static func chosen_bearer() -> String:
	met("spring") # Load the same profile as the fire milestones, including older saves.
	var key := str(visits.get_value("hearth", "bearer", "autumn"))
	return key if key in ["spring", "summer", "winter", "night"] and met(key) else "autumn"


func _remember_bearer(key: String) -> void:
	visits.set_value("hearth", "bearer", key)
	if key == "autumn":
		load("res://scripts/spells.gd").spell = "flame"
	if not reviewing():
		var err := visits.save(PROFILE)
		if err != OK:
			push_warning("Could not save the chosen lightbearer: " + error_string(err))


func _start_practice() -> void:
	load("res://scripts/main.gd").next_floor = "hearth_practice"
	get_tree().change_scene_to_file.call_deferred("res://main.tscn")


func _depart() -> void:
	var road = load("res://scripts/b1_rewards.gd")
	road.cinders = hearth.visit.cinders
	road.stars = hearth.visit.lit.duplicate()
	if last_fire == "night" or last_fire.is_empty():
		road.equip_starter()
	var main = load("res://scripts/main.gd")
	main.starter_spell_pending = last_fire.is_empty() or last_fire == "night"
	main.next_floor = "spring_walk" if last_fire.is_empty() else ORDER[(ORDER.find(last_fire) + 1) % ORDER.size()] + "_walk"
	get_tree().change_scene_to_file.call_deferred("res://main.tscn")
