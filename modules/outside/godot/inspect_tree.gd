extends SceneTree

# Headless live node-tree inspector for `gdesk outside godot tree`.
# Usage: godot --headless --path DIR --script /path/to/inspect_tree.gd -- [--scene res://...] [--frames 2] [--max-depth 12]

func _initialize() -> void:
	var scene_path := ""
	var frames := 2
	var max_depth := 12
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--scene":
				if i + 1 < args.size():
					scene_path = args[i + 1]
					i += 1
			"--frames":
				if i + 1 < args.size():
					frames = clampi(int(args[i + 1]), 0, 600)
					i += 1
			"--max-depth":
				if i + 1 < args.size():
					max_depth = clampi(int(args[i + 1]), 1, 32)
					i += 1
		i += 1

	if scene_path == "":
		scene_path = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if scene_path == "":
		printerr("GDESK_ERR: No main_scene in project.godot and no --scene given.")
		quit(2)
		return
	if not scene_path.begins_with("res://") and not scene_path.begins_with("uid://"):
		scene_path = "res://" + scene_path.trim_prefix("/")

	var packed := ResourceLoader.load(scene_path)
	if packed == null or not (packed is PackedScene):
		printerr("GDESK_ERR: Could not load scene: " + scene_path)
		quit(1)
		return

	var inst := (packed as PackedScene).instantiate()
	if inst == null:
		printerr("GDESK_ERR: Failed to instantiate scene: " + scene_path)
		quit(1)
		return

	root.add_child(inst)
	current_scene = inst
	call_deferred("_run_and_dump", scene_path, frames, max_depth)


func _run_and_dump(scene_path: String, frames: int, max_depth: int) -> void:
	for _f in range(frames):
		await process_frame
	print("GDESK_TREE_BEGIN " + scene_path + " frames=" + str(frames))
	_dump_node(root, 0, max_depth)
	print("GDESK_TREE_END")
	quit(0)


func _dump_node(node: Node, depth: int, max_depth: int) -> void:
	var indent := "  ".repeat(depth)
	var parts: PackedStringArray = []
	var scr: Script = node.get_script()
	if scr != null and scr.resource_path != "":
		parts.append("script=" + scr.resource_path)
	if node is Node2D:
		var p2: Vector2 = (node as Node2D).position
		parts.append("pos=(%.1f,%.1f)" % [p2.x, p2.y])
		if not (node as Node2D).visible:
			parts.append("hidden")
	elif node is Control:
		var pc: Vector2 = (node as Control).position
		var sc: Vector2 = (node as Control).size
		parts.append("rect=(%.0f,%.0f %.0fx%.0f)" % [pc.x, pc.y, sc.x, sc.y])
		if not (node as Control).visible:
			parts.append("hidden")
	elif node is Node3D:
		var p3: Vector3 = (node as Node3D).position
		parts.append("pos=(%.1f,%.1f,%.1f)" % [p3.x, p3.y, p3.z])
		if not (node as Node3D).visible:
			parts.append("hidden")
	if node is Label or node is Button:
		var t := str(node.get("text")).strip_edges().replace("\n", " ")
		if t != "":
			if t.length() > 40:
				t = t.substr(0, 37) + "..."
			parts.append('text="%s"' % t)
	var groups := node.get_groups()
	if groups.size() > 0:
		var gnames: PackedStringArray = []
		for g in groups:
			var gs := str(g)
			if not gs.begins_with("_"):
				gnames.append(gs)
		if gnames.size() > 0:
			parts.append("groups=[" + ",".join(gnames) + "]")

	var extra := ""
	if parts.size() > 0:
		extra = "  " + " ".join(parts)
	print("%s%s (%s)%s" % [indent, node.name, node.get_class(), extra])

	if depth >= max_depth:
		if node.get_child_count() > 0:
			print("%s  ... (%d more children)" % [indent, node.get_child_count()])
		return
	for child in node.get_children():
		_dump_node(child, depth + 1, max_depth)
