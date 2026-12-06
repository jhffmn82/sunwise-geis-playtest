extends RefCounted

static func bearer(node: Node, group: String) -> String:
	if group != "hearth" and node.has_method("road_character"):
		var character := str(node.call("road_character"))
		return character if not character.is_empty() else "autumn"
	return str(load("res://scripts/season_visit.gd").chosen_bearer())

static func sync_items(include_starter := false) -> void:
	var rewards = load("res://scripts/b1_rewards.gd")
	var items: Array = rewards.trinkets.duplicate()
	for boon in rewards.boons:
		if rewards.BOON_ACTORS.has(boon):
			items.append(boon)
	if include_starter and load("res://scripts/campaign_save.gd").service_unlocked("Old runner"):
		var starter: String = rewards.starter_trinket()
		if not starter.is_empty() and not items.has(starter):
			items.append(starter)
	items.sort()
	JavaScriptBridge.get_interface("window").setCampaignItems(JSON.stringify(items))

static func sync_spells(character: String) -> void:
	var school: Dictionary = load("res://scripts/almanac.gd").SCHOOLS[character]
	var owned = load("res://scripts/%s.gd" % school.script).get(school.owned)
	var active: String = load("res://scripts/spells.gd").spell
	JavaScriptBridge.get_interface("window").setCampaignSpells(character, active, JSON.stringify(owned))

static func wait_for_exit(node: Node, group: String) -> bool:
	sync_items(not node.has_method("road_character"))
	if node.has_method("road_character"):
		sync_spells(bearer(node, group))
	var tree := node.get_tree()
	preload("res://scripts/web_rooms.gd").install(tree)
	var page := JavaScriptBridge.get_interface("window")
	var ticket := int(page.selectCampaignExit(group, bearer(node, group)))
	while node.is_inside_tree():
		var state := int(page.campaignExitState(ticket))
		if state != 0:
			return state == 1
		await tree.process_frame
	return false

static func prepare(node: Node, group: String) -> bool:
	preload("res://scripts/web_rooms.gd").install(node.get_tree())
	var page := JavaScriptBridge.get_interface("window")
	if not (group == "hearth" and page.carryTutorial):
		preload("res://scripts/web_rooms.gd").discard_except(group)
	var mode := node.process_mode
	node.process_mode = Node.PROCESS_MODE_DISABLED
	if group != "storybook" and not await wait_for_exit(node, group):
		return false
	page.prepareCampaign(group, bearer(node, group))
	while page.campaignLoading:
		await node.get_tree().process_frame
	preload("res://scripts/web_enemy_art.gd").trim()
	var rivals := preload("res://scripts/web_poses.gd").rivals
	for file in rivals.keys():
		if not page.keepEnemyPage(file):
			rivals.erase(file)
	node.process_mode = mode
	return bool(page.campaignLoadOK)
