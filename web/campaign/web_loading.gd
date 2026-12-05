extends RefCounted

static func wait_for_exit(node: Node, group: String) -> bool:
	var tree := node.get_tree()
	preload("res://scripts/web_rooms.gd").install(tree)
	var page := JavaScriptBridge.get_interface("window")
	var ticket := int(page.selectCampaignExit(group, str(load("res://scripts/season_visit.gd").chosen_bearer())))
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
	page.prepareCampaign(group, str(load("res://scripts/season_visit.gd").chosen_bearer()))
	while page.campaignLoading:
		await node.get_tree().process_frame
	preload("res://scripts/web_enemy_art.gd").trim()
	var rivals := preload("res://scripts/web_poses.gd").rivals
	for file in rivals.keys():
		if not page.keepEnemyPage(file):
			rivals.erase(file)
	node.process_mode = mode
	return bool(page.campaignLoadOK)
