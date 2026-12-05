extends RefCounted

static func prepare(node: Node, group: String) -> bool:
	var page := JavaScriptBridge.get_interface("window")
	var mode := node.process_mode
	node.process_mode = Node.PROCESS_MODE_DISABLED
	page.prepareCampaign(group, str(load("res://scripts/season_visit.gd").chosen_bearer()))
	while page.campaignLoading:
		await node.get_tree().process_frame
	node.process_mode = mode
	return bool(page.campaignLoadOK)
