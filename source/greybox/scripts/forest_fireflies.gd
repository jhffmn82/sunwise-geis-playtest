extends RefCounted
## Each clearing has a small swarm in world space. Godot culls whole swarms as the camera moves.

static func plant(parent: Node2D, clearings: Array) -> void:
	var glow := ShaderMaterial.new()
	glow.shader = preload("res://shaders/forest_fireflies.gdshader")
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var rng := RandomNumberGenerator.new()
	rng.seed = 423
	for clearing: Array in clearings:
		var swarm := MultiMesh.new()
		swarm.transform_format = MultiMesh.TRANSFORM_2D
		swarm.use_custom_data = true
		swarm.mesh = quad
		swarm.instance_count = rng.randi_range(7, 11)
		for i in swarm.instance_count:
			var perch := Vector2(rng.randf_range(-330, 330), rng.randf_range(-82, 82))
			swarm.set_instance_transform_2d(i, Transform2D(0, perch))
			swarm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
		# Include the shader's flight path and halo beyond the perches.
		swarm.custom_aabb = AABB(Vector3(-425, -146, -1), Vector3(850, 292, 2))
		var node := MultiMeshInstance2D.new()
		node.name = "Fireflies"
		node.position = Vector2(clearing[0], clearing[1])
		node.multimesh = swarm
		node.material = glow
		parent.add_child(node)
