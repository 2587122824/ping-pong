extends SceneTree

# 炸弹降临动画探针：开局与重生都从上方缓降落地，落定后高度 / 缩放归位。

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = load("res://formation_battle_v03.tscn")
	var battle: Variant = scene.instantiate()
	battle.show_tutorial_on_ready = false
	root.add_child(battle)
	await process_frame
	await process_frame

	assert(battle.bomb_node != null, "bomb node built")

	# 开局降临：进度从 0 开始，初始位置高于落地高度
	battle.restart()
	assert(battle.bomb_spawn_t < 1.0, "spawn not settled: %.2f" % battle.bomb_spawn_t)
	var high_y: float = battle.bomb_node.position.y
	assert(high_y > battle.BOMB_REST_Y, "dropping from above: %.2f" % high_y)

	for i in range(60):
		battle._update_bomb_visual(0.016)
		await process_frame

	assert(absf(battle.bomb_spawn_t - 1.0) < 0.001, "spawn settled: %.2f" % battle.bomb_spawn_t)
	assert(absf(battle.bomb_node.position.y - battle.BOMB_REST_Y) < 0.01, "rest y: %.2f" % battle.bomb_node.position.y)
	assert(absf(battle.bomb_node.scale.x - 1.0) < 0.01, "rest scale: %.2f" % battle.bomb_node.scale.x)

	# 引爆 -> 冷却隐藏 -> 重生再次降临
	battle._detonate("timer")
	assert(battle.bomb_cooldown > 0.0, "cooldown after detonate")
	assert(not battle.bomb_node.visible, "bomb hidden during cooldown")

	battle.bomb_cooldown = 0.0
	battle.bomb_spawn_t = 0.0
	assert(battle.bomb_spawn_t < 1.0, "respawn spawn starts")
	for i in range(60):
		battle._update_bomb_visual(0.016)
		await process_frame

	assert(absf(battle.bomb_spawn_t - 1.0) < 0.001, "respawn settled: %.2f" % battle.bomb_spawn_t)
	assert(absf(battle.bomb_node.position.y - battle.BOMB_REST_Y) < 0.01, "respawn rest y: %.2f" % battle.bomb_node.position.y)
	assert(battle.bomb_node.visible, "bomb visible after respawn")

	print("bomb spawn probe ok: rest_y=%.2f" % battle.bomb_node.position.y)
	battle.queue_free()
	quit()
