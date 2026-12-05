extends SceneTree

# 回合球验证原型探针：自动对打统计回合/击杀/失守/炸弹格；并单测终结招式机会球门槛。
# 运行：
# & $env:LOCALAPPDATA\Programs\Godot\4.7.2\Godot_v4.7.2-stable_win64.exe --headless --path prototype --script res://tests/probe_rally_v01.gd

const MAX_SECONDS := 60.0
const STEP := 0.1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = load("res://rally_v01.tscn")
	var battle: Variant = scene.instantiate()
	battle.ui_enabled = false
	battle.auto_tick = false
	battle.player_manual = false
	root.add_child(battle)
	await process_frame
	battle.restart()
	battle._start_battle()

	var steps := 0
	while String(battle.phase) == "battle" and steps < int(MAX_SECONDS / STEP):
		battle.tick(STEP)
		steps += 1

	print("自动对打：", battle.state_text())
	print("  质量分布 压制=%d 机会=%d 相持=%d" % [
		battle.stat_pressed, battle.stat_chance, battle.stat_normal])
	assert(int(battle.exchanges) > 0, "至少发生一次来回对打")

	# 单测：终结招式只能打机会球
	battle.restart()
	battle._deploy("smash", "player", 1)
	# 普通来球：扣杀不得出手，按失守处理
	battle.ball_side = "player"
	battle.ball_quality = "normal"
	battle.ball_depth = "mid"
	battle.ball_last_type = "fast"
	var drops_before := int(battle.drops)
	battle._exchange()
	assert(int(battle.drops) == drops_before + 1, "普通球下终结招式不出手（记失守）")
	assert(int(battle.kills) == 0, "普通球不产生击杀")

	# 机会球：扣杀一板打死，推两格
	battle.restart()
	battle._deploy("smash", "player", 1)
	battle.ball_side = "player"
	battle.ball_quality = "chance"
	battle.ball_depth = "mid"
	battle.ball_last_type = "fast"
	var bomb_before := int(battle.bomb_pos)
	battle._exchange()
	assert(int(battle.kills) == 1, "机会球下终结招式击杀")
	assert(int(battle.bomb_pos) == bomb_before + 2, "击杀推炸弹两格（朝敌方半场）")
	print("终结门槛单测通过：普通球不出手，机会球一板打死推 2 格")

	# 手牌部署：点扣杀摆到我方中台
	battle.restart()
	battle._on_hand_card("smash")
	var mid = battle.board["player"][1]
	assert(mid != null && String(mid["card"]) == "smash", "手牌可部署到我方对应站位")

	# 手动回合：轮到我方时点对应站位牌出手，球打回敌方
	battle.restart()
	battle._start_battle()
	battle.player_manual = true
	battle.ball_side = "player"
	battle.ball_quality = "normal"
	battle.ball_depth = "mid"
	battle.ball_last_type = "fast"
	battle._player_play("loop")
	assert(String(battle.ball_side) == "enemy", "我方出手后球回到敌方")
	assert(int(battle.exchanges) == 1, "记一次来回")

	battle.queue_free()
	quit()
