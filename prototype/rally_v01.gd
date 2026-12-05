extends Node3D

# 回合球验证原型 rally_v01（单路 × 3 排 × 6 牌）
# 依据 2026-12-05 思路图：每路一颗球来回飞；落侧单位按站位自动回球、耗 1 次出手；
# 空路失守丢一分、炸弹朝该侧推一格；回球质量由克制决定（压制 / 勉强→机会球 / 相持）；
# 终结招式只能打机会球，一板打死推两格；炸弹按格离散推进，只弹结论词不显示倍率。
# 本原型为单路验证版，不改动 V0.3 布阵战斗。

const ROWS := 3
const ROW_KEYS := ["near", "mid", "far"]
const ROW_NAMES := {"near": "近台", "mid": "中台", "far": "远台"}
const ROW_X := {"near": 0.95, "mid": 1.85, "far": 2.75}

const BOMB_MIN := -3
const BOMB_MAX := 3
const RALLY_INTERVAL := 0.9
const BALL_FLIGHT := 0.45
const MAX_LOG := 8

const TYPE_COLORS := {
	"fast": Color("#fb923c"),
	"spin": Color("#f472b6"),
	"control": Color("#34d399"),
	"counter": Color("#60a5fa")
}
const WORD_COLORS := {
	"压制": Color("#4cc9f0"),
	"勉强": Color("#ff8fa3"),
	"机会球": Color("#ff8fa3"),
	"相持": Color("#94a3b8"),
	"得分": Color("#fbbf24"),
	"失守": Color("#ef4444")
}

# 攻方类型 → 守方类型：>1.25 克制，<0.8 被反制，其余相持
const COUNTER := {
	"fast": {"fast": 1.0, "spin": 0.7, "control": 1.3, "counter": 0.7},
	"spin": {"fast": 1.4, "spin": 1.0, "control": 0.7, "counter": 0.6},
	"control": {"fast": 0.8, "spin": 1.4, "control": 1.0, "counter": 0.9},
	"counter": {"fast": 1.2, "spin": 1.4, "control": 1.1, "counter": 1.0}
}

# 单路验证用 6 张牌：每张只保留一个关键词；depth = 回球打到对方哪一排
const CARDS := {
	"serve": {"name": "转不转发球", "type": "control", "zone": "far", "keyword": "发球", "actions": 5, "depth": "far"},
	"short": {"name": "摆短", "type": "control", "zone": "near", "keyword": "短球", "actions": 5, "depth": "near"},
	"long": {"name": "劈长", "type": "control", "zone": "far", "keyword": "长球", "actions": 5, "depth": "far"},
	"loop": {"name": "前冲弧圈", "type": "spin", "zone": "mid", "keyword": "压制", "actions": 5, "depth": "mid"},
	"fast": {"name": "正手快攻", "type": "fast", "zone": "near", "keyword": "抢攻", "actions": 5, "depth": "near"},
	"smash": {"name": "正手扣杀", "type": "counter", "zone": "mid", "keyword": "终结", "actions": 1, "depth": "far", "finisher": true}
}
const HAND_ORDER := ["fast", "short", "long", "loop", "serve", "smash"]

# ---------------------------------------------------------------- 状态
var ui_enabled := true
var auto_tick := true
# true = 轮到我方时等待玩家点牌出手；false = 我方也由计时器自动打（探针/演示用）
var player_manual := true
var phase := "deploy"
var battle_time := 0.0
var rally_timer := 0.0

var board := {"player": [null, null, null], "enemy": [null, null, null]}
var bomb_pos := 0
# 球：ball_side = 必须回球的一方；ball_quality = 来球质量 normal/pressed/chance
var ball_side := "enemy"
var ball_quality := "normal"
var ball_depth := "far"
var ball_last_type := "serve"

var exchanges := 0
var kills := 0
var drops := 0
var last_word := ""
var end_reason := ""

# 探针可读统计
var stat_pressed := 0
var stat_chance := 0
var stat_normal := 0

# 回合流水（最近若干条）
var rally_log: Array[String] = []
var rally_log_color: Array[Color] = []
# 当前高亮击球方
var active_side := ""
var active_row := -1
var active_timer := 0.0

# ---------------------------------------------------------------- 3D 节点
var battle_camera: Camera3D
var ball_node: MeshInstance3D
var ball_material: StandardMaterial3D
var bomb_node: MeshInstance3D
var tokens := {"player": [null, null, null], "enemy": [null, null, null]}
var token_labels := {"player": [null, null, null], "enemy": [null, null, null]}
var slots := {"player": [null, null, null], "enemy": [null, null, null]}
var floaters: Array = []
var status_label: Label
var log_label: Label
var start_button: Button
var hand_buttons: Dictionary = {}
var hand_bar: HBoxContainer
var action_bar: HBoxContainer
var action_buttons: Array[Button] = []
var result_panel: PanelContainer
var result_label: Label
var result_button: Button
var bomb_ticks: Array[MeshInstance3D] = []
var bomb_vis_x := 0.0
# 合成音效缓存 kind -> AudioStreamWAV；播放节点 kind -> AudioStreamPlayer
var sfx_cache: Dictionary = {}
var sfx_players: Dictionary = {}
# 球飞行补间
var ball_from := Vector3.ZERO
var ball_to := Vector3.ZERO
var ball_t := 1.0


func _ready() -> void:
	if ui_enabled:
		_build_world()
		_build_ui()
	restart()


func restart() -> void:
	phase = "deploy"
	battle_time = 0.0
	rally_timer = 0.0
	bomb_pos = 0
	exchanges = 0
	kills = 0
	drops = 0
	stat_pressed = 0
	stat_chance = 0
	stat_normal = 0
	last_word = "布阵中"
	end_reason = ""
	rally_log.clear()
	rally_log_color.clear()
	active_side = ""
	active_row = -1
	active_timer = 0.0
	bomb_vis_x = 0.0
	for side in ["player", "enemy"]:
		for row in range(ROWS):
			board[side][row] = null
	_deploy_opening()
	_serve()
	_add_log("布置我方阵容，摆好后点「开始对打」", Color("#e2e8f0"))
	if ui_enabled:
		if result_panel != null:
			result_panel.visible = false
		_refresh()


# 进入正式对打（玩家点开始按钮，或探针直接调用）
func _start_battle() -> void:
	if phase != "deploy":
		return
	phase = "battle"
	rally_timer = 0.0
	_add_log("开始对打！", Color("#fbbf24"))
	_refresh()


# 固定开场布阵：敌方自动摆一套；我方给一套默认阵，玩家可点手牌替换
func _deploy_opening() -> void:
	_deploy("serve", "player", 2)
	_deploy("loop", "player", 1)
	_deploy("fast", "player", 0)
	_deploy("long", "enemy", 2)
	_deploy("fast", "enemy", 1)
	_deploy("short", "enemy", 0)


func _deploy(card_id: String, side: String, row: int) -> void:
	var c: Dictionary = CARDS[card_id]
	board[side][row] = {
		"card": card_id, "name": String(c["name"]), "type": String(c["type"]),
		"keyword": String(c["keyword"]), "actions": int(c["actions"]),
		"finisher": bool(c.get("finisher", false)), "row": row, "side": side
	}


func _serve() -> void:
	ball_side = "enemy"
	ball_quality = "normal"
	ball_depth = "far"
	ball_last_type = "serve"


# ---------------------------------------------------------------- 战斗推进
func tick(delta: float) -> void:
	if phase != "battle":
		return
	# 轮到我方且为手动模式：不自动推进，等玩家点牌
	if ball_side == "player" and player_manual:
		return
	var step := minf(delta, 0.1)
	rally_timer += step
	battle_time += step
	while rally_timer >= RALLY_INTERVAL and phase == "battle":
		rally_timer -= RALLY_INTERVAL
		_exchange()


func _exchange() -> void:
	var side := ball_side
	var receiver = _find_receiver(side)
	if receiver == null:
		_drop_point(side)
		return
	_resolve_hit(side, receiver, String(receiver["card"]))


func _resolve_hit(side: String, unit: Dictionary, card_id: String) -> void:
	var c: Dictionary = CARDS[card_id]
	# 终结招式门槛：只有机会球才能出手
	if bool(c.get("finisher", false)) and ball_quality != "chance":
		_drop_point(side, "终结需机会球")
		return

	var opp := "player" if side == "enemy" else "enemy"
	active_side = side
	active_row = int(unit["row"])
	active_timer = 0.6

	# 终结机会球：一板打死，推两格
	if bool(c.get("finisher", false)) and ball_quality == "chance":
		unit["actions"] = int(unit["actions"]) - 1
		kills += 1
		_push_bomb(opp, 2)
		last_word = "得分！一板打死"
		_add_log("%s %s 一板打死！推炸弹 2 格" % [_side_text(side), String(c["name"])], WORD_COLORS["得分"])
		_floater(_slot_pos(opp, int(unit["row"])), last_word, WORD_COLORS["得分"])
		_play_sfx("score")
		_after_point()
		_exit_if_empty(unit)
		return

	# 普通回球：克制关系决定来球质量
	var ctype := String(c["type"])
	var mult := float(COUNTER[ctype].get(ball_last_type, 1.0))
	var new_quality := "normal"
	var word := "相持"
	if mult >= 1.25:
		new_quality = "pressed"
		word = "压制"
		stat_pressed += 1
	elif mult <= 0.8:
		new_quality = "chance"
		word = "勉强"
		stat_chance += 1
	else:
		stat_normal += 1

	unit["actions"] = int(unit["actions"]) - 1
	_exit_if_empty(unit)

	# 落点按近→中→远轮转，调动对方不同站位，避免球一直锁在同一排
	var recv_idx := _depth_row(ball_depth)
	ball_depth = ROW_KEYS[(recv_idx + 1) % ROWS]
	ball_side = opp
	ball_quality = new_quality
	ball_last_type = ctype
	exchanges += 1
	last_word = word
	_play_sfx("hit")
	# 流水：我方 弧圈 压制 → 敌方 接
	var opp_unit = _find_receiver(opp)
	var opp_name := String(opp_unit["name"]) if opp_unit != null else "空台"
	_add_log("%s %s %s → %s %s" % [
		_side_text(side), String(c["name"]), word, _side_text(opp), opp_name],
		WORD_COLORS.get(word, WORD_COLORS["相持"]))
	if new_quality == "chance":
		_add_log("  ↳ 机会球，等终结招式出手", WORD_COLORS["机会球"])


func _find_receiver(side: String):
	var row := _depth_row(ball_depth)
	var unit = board[side][row]
	if unit != null and int(unit["actions"]) > 0:
		return unit
	return null


func _depth_row(depth: String) -> int:
	return ROW_KEYS.find(depth)


func _drop_point(side: String, reason := "空路失守") -> void:
	drops += 1
	# 失守方向：炸弹朝失守方推一格
	_push_bomb(side, 1)
	last_word = reason
	_add_log("%s %s，炸弹推 1 格" % [_side_text(side), reason], WORD_COLORS["失守"])
	_floater(_slot_pos(side, _depth_row(ball_depth)), "失守", WORD_COLORS["失守"])
	_play_sfx("drop")
	_after_point()


func _push_bomb(target_side: String, grids: int) -> void:
	if target_side == "player":
		bomb_pos -= grids
	else:
		bomb_pos += grids
	_check_baseline()


func _check_baseline() -> void:
	if bomb_pos <= BOMB_MIN:
		phase = "lost"
		end_reason = "我方底线被突破"
		_play_sfx("lose")
	elif bomb_pos >= BOMB_MAX:
		phase = "won"
		end_reason = "敌方底线被突破"
		_play_sfx("win")


func _after_point() -> void:
	if phase == "battle":
		_serve()


func _exit_if_empty(unit: Dictionary) -> void:
	if int(unit["actions"]) <= 0:
		board[String(unit["side"])][int(unit["row"])] = null


func _side_text(side: String) -> String:
	return "我方" if side == "player" else "敌方"


# 预判：该排单位接当前来球的克制结果（占优 / 被动 / 均势）
func _predict_word(unit: Dictionary) -> String:
	var mult := float(COUNTER[String(unit["type"])].get(ball_last_type, 1.0))
	if mult >= 1.25:
		return "占优"
	if mult <= 0.8:
		return "被动"
	return "均势"


func _add_log(text: String, color: Color) -> void:
	rally_log.append(text)
	rally_log_color.append(color)
	if rally_log.size() > MAX_LOG:
		rally_log.pop_front()
		rally_log_color.pop_front()


# ---------------------------------------------------------------- 视觉搭建
func _build_world() -> void:
	var world := Node3D.new()
	world.name = "RallyWorld"
	add_child(world)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.0
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	world.add_child(sun)

	battle_camera = Camera3D.new()
	battle_camera.fov = 40.0
	world.add_child(battle_camera)
	battle_camera.look_at_from_position(Vector3(0.0, 5.4, 4.3), Vector3(0.0, 0.0, 0.0), Vector3.UP)
	battle_camera.current = true

	# 台面底座
	var frame := MeshInstance3D.new()
	var frame_box := BoxMesh.new()
	frame_box.size = Vector3(6.6, 0.16, 2.4)
	frame.mesh = frame_box
	frame.material_override = _material(Color("#1a212c"))
	frame.position = Vector3(0.0, -0.18, 0.0)
	world.add_child(frame)

	# 中线
	var net := MeshInstance3D.new()
	var net_box := BoxMesh.new()
	net_box.size = Vector3(0.06, 0.5, 2.2)
	net.mesh = net_box
	net.material_override = _material(Color("#3b4a5c"))
	net.position = Vector3(0.0, 0.25, 0.0)
	world.add_child(net)

	# 6 个槽位
	for side in ["player", "enemy"]:
		for row in range(ROWS):
			var slot := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.78, 0.06, 1.5)
			slot.mesh = box
			var zone: String = ROW_KEYS[row]
			slot.material_override = _material(Color("#2b3a4d") if zone == "mid" else Color("#243040"))
			slot.position = _slot_pos(side, row)
			world.add_child(slot)
			slots[side][row] = slot

	# 炸弹刻度（-3 .. +3）
	for g in range(BOMB_MIN, BOMB_MAX + 1):
		var tick := MeshInstance3D.new()
		var tbox := BoxMesh.new()
		tbox.size = Vector3(0.05, 0.05, 0.5)
		tick.mesh = tbox
		tick.material_override = _material(Color("#334155"))
		tick.position = Vector3(_bomb_x(g), -0.1, 0.0)
		world.add_child(tick)
		bomb_ticks.append(tick)

	# 球
	ball_node = MeshInstance3D.new()
	var ball_mesh := SphereMesh.new()
	ball_mesh.radius = 0.13
	ball_mesh.height = 0.26
	ball_node.mesh = ball_mesh
	ball_material = _material(Color("#f8fafc"), true)
	ball_node.material_override = ball_material
	ball_node.position = Vector3(0.0, 0.45, 0.0)
	world.add_child(ball_node)

	# 炸弹（离散格标记）
	bomb_node = MeshInstance3D.new()
	var bomb_mesh := SphereMesh.new()
	bomb_mesh.radius = 0.26
	bomb_mesh.height = 0.52
	bomb_node.mesh = bomb_mesh
	bomb_node.material_override = _material(Color("#262c34"))
	bomb_node.position = Vector3(0.0, 0.3, 0.0)
	world.add_child(bomb_node)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	status_label = Label.new()
	status_label.position = Vector2(16, 16)
	status_label.add_theme_font_size_override("font_size", 18)
	status_label.add_theme_color_override("font_color", Color("#e2e8f0"))
	layer.add_child(status_label)

	log_label = Label.new()
	log_label.position = Vector2(16, 56)
	log_label.size = Vector2(430, 220)
	log_label.add_theme_font_size_override("font_size", 15)
	log_label.add_theme_color_override("font_color", Color("#cbd5e1"))
	log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layer.add_child(log_label)

	# 部署阶段手牌栏：点牌摆到我方对应站位
	hand_bar = HBoxContainer.new()
	hand_bar.position = Vector2(300, 636)
	hand_bar.add_theme_constant_override("separation", 10)
	layer.add_child(hand_bar)
	for card_id in HAND_ORDER:
		var c: Dictionary = CARDS[card_id]
		var btn := Button.new()
		btn.text = "%s·%s〔%s〕" % [String(c["keyword"]), String(c["name"]), ROW_NAMES[String(c["zone"])]]
		btn.custom_minimum_size = Vector2(138, 44)
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(_on_hand_card.bind(String(card_id)))
		hand_bar.add_child(btn)
		hand_buttons[String(card_id)] = btn

	# 对局阶段操作栏：直接点我方三排单位接球
	action_bar = HBoxContainer.new()
	action_bar.position = Vector2(360, 636)
	action_bar.add_theme_constant_override("separation", 14)
	layer.add_child(action_bar)
	for row in range(ROWS):
		var ab := Button.new()
		ab.custom_minimum_size = Vector2(180, 44)
		ab.add_theme_font_size_override("font_size", 15)
		ab.pressed.connect(_player_play_row.bind(row))
		action_bar.add_child(ab)
		action_buttons.append(ab)

	var restart_btn := Button.new()
	restart_btn.text = "重开"
	restart_btn.custom_minimum_size = Vector2(80, 44)
	restart_btn.position = Vector2(16, 636)
	restart_btn.pressed.connect(restart)
	layer.add_child(restart_btn)

	start_button = Button.new()
	start_button.text = "开始对打"
	start_button.custom_minimum_size = Vector2(120, 44)
	start_button.position = Vector2(110, 636)
	start_button.add_theme_font_size_override("font_size", 16)
	start_button.pressed.connect(_start_battle)
	layer.add_child(start_button)

	# 终局结算面板（默认隐藏）
	result_panel = PanelContainer.new()
	result_panel.position = Vector2(430, 250)
	result_panel.custom_minimum_size = Vector2(420, 220)
	var result_box := VBoxContainer.new()
	result_box.add_theme_constant_override("separation", 18)
	result_box.alignment = BoxContainer.ALIGNMENT_CENTER
	result_panel.add_child(result_box)
	result_label = Label.new()
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_label.add_theme_font_size_override("font_size", 28)
	result_box.add_child(result_label)
	result_button = Button.new()
	result_button.text = "再来一局"
	result_button.custom_minimum_size = Vector2(160, 44)
	result_button.add_theme_font_size_override("font_size", 16)
	result_button.pressed.connect(restart)
	result_box.add_child(result_button)
	layer.add_child(result_panel)
	result_panel.visible = false


func _on_hand_card(card_id: String) -> void:
	if phase != "deploy":
		return
	# 布阵：替换我方对应站位
	var c: Dictionary = CARDS[card_id]
	var row := ROW_KEYS.find(String(c["zone"]))
	_deploy(card_id, "player", row)
	_add_log("我方摆出 %s（%s）" % [String(c["name"]), ROW_NAMES[String(c["zone"])]], TYPE_COLORS[String(c["type"])])
	_play_sfx("deploy")
	_refresh()


# 对局：点我方某一排单位接球
func _player_play_row(row: int) -> void:
	if phase != "battle" or ball_side != "player":
		return
	var recv_row := _depth_row(ball_depth)
	if row != recv_row:
		_add_log("来球落在%s，点那一排接" % ROW_NAMES[ROW_KEYS[recv_row]], WORD_COLORS["勉强"])
		return
	var unit = board["player"][row]
	if unit == null:
		_add_log("我方 %s 站位无人，接球失守" % ROW_NAMES[ROW_KEYS[row]], WORD_COLORS["失守"])
		_drop_point("player", "空路失守")
		return
	if int(unit["actions"]) <= 0:
		_add_log("我方 %s 已无出手次数" % ROW_NAMES[ROW_KEYS[row]], WORD_COLORS["失守"])
		return
	var c: Dictionary = CARDS[String(unit["card"])]
	if bool(c.get("finisher", false)) and ball_quality != "chance":
		_add_log("%s 需要机会球才能出手" % String(c["name"]), WORD_COLORS["机会球"])
		return
	_resolve_hit("player", unit, String(unit["card"]))


func _slot_pos(side: String, row: int) -> Vector3:
	var sign := -1.0 if side == "player" else 1.0
	return Vector3(sign * float(ROW_X[ROW_KEYS[row]]), 0.06, 0.0)


func _bomb_x(grid: int) -> float:
	return float(grid) / float(BOMB_MAX) * 2.4


func _material(color: Color, emissive := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if emissive:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 0.5
	return material


func _refresh() -> void:
	for side in ["player", "enemy"]:
		for row in range(ROWS):
			var unit = board[side][row]
			var token: MeshInstance3D = tokens[side][row]
			var label: Label3D = token_labels[side][row]
			if unit == null:
				if token != null:
					token.visible = false
				if label != null:
					label.visible = false
				continue
			if token == null:
				token = MeshInstance3D.new()
				var sph := SphereMesh.new()
				sph.radius = 0.26
				sph.height = 0.52
				token.mesh = sph
				add_child(token)
				tokens[side][row] = token
				label = Label3D.new()
				label.font_size = 20
				label.pixel_size = 0.009
				label.outline_size = 8
				label.outline_modulate = Color("#0b1220")
				label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
				add_child(label)
				token_labels[side][row] = label
			token.visible = true
			token.position = _slot_pos(side, row) + Vector3(0.0, 0.3, 0.0)
			var is_active: bool = side == active_side and row == active_row and active_timer > 0.0
			var mat := _material(TYPE_COLORS[String(unit["type"])], true)
			mat.emission_energy_multiplier = 1.1 if is_active else 0.5
			token.material_override = mat
			token.scale = Vector3.ONE * (1.18 if is_active else 1.0)
			label.visible = true
			label.position = _slot_pos(side, row) + Vector3(0.0, 0.78, 0.0)
			label.text = "%s·%s" % [String(unit["keyword"]), int(unit["actions"])]
			label.modulate = TYPE_COLORS[String(unit["type"])]

	# 来球落点排槽位高亮（我方待接排）
	var recv_row := _depth_row(ball_depth)
	var my_turn := phase == "battle" and ball_side == "player"
	for side in ["player", "enemy"]:
		for row in range(ROWS):
			var slot: MeshInstance3D = slots[side][row]
			if slot == null:
				continue
			var hot: bool = side == "player" and my_turn and row == recv_row
			var base := Color("#2b3a4d") if ROW_KEYS[row] == "mid" else Color("#243040")
			var sm := _material(Color("#fbbf24") if hot else base, hot)
			sm.emission_energy_multiplier = 0.35 if hot else 0.0
			slot.material_override = sm
	if status_label != null:
		var q_text := {"normal": "相持球", "pressed": "压制球", "chance": "机会球"}
		if phase == "deploy":
			status_label.text = "布阵中 ｜ 点下方手牌替换我方站位，摆好后点「开始对打」"
		elif phase == "won":
			status_label.text = "胜利！%s" % end_reason
		elif phase == "lost":
			status_label.text = "失利 ｜ %s" % end_reason
		else:
			var turn_text := "轮到你：点高亮站位接球" if ball_side == "player" else "敌方回球中…"
			status_label.text = "回合 %d  击杀 %d  失守 %d  炸弹格 %d ｜ %s ｜ %s" % [
				exchanges, kills, drops, bomb_pos, turn_text, q_text.get(ball_quality, "相持球")]
	if log_label != null:
		var lines: Array[String] = []
		for i in range(rally_log.size()):
			lines.append(rally_log[i])
		log_label.text = "\n".join(lines)

	# 终局结算面板
	if result_panel != null:
		var ended := phase == "won" or phase == "lost"
		result_panel.visible = ended
		if ended:
			var title := "胜利！" if phase == "won" else "失利"
			result_label.text = "%s\n回合 %d ｜ 击杀 %d ｜ 失守 %d" % [title, exchanges, kills, drops]
			result_label.modulate = WORD_COLORS["得分"] if phase == "won" else WORD_COLORS["失守"]

	# 阶段化底部栏：布阵用手牌栏；对局用三排单位操作栏；终局全部收起
	var in_deploy := phase == "deploy"
	var ended := phase == "won" or phase == "lost"
	if hand_bar != null:
		hand_bar.visible = in_deploy
	if action_bar != null:
		action_bar.visible = not in_deploy and not ended
	if start_button != null:
		start_button.visible = in_deploy

	for row in range(ROWS):
		if row >= action_buttons.size():
			continue
		var ab: Button = action_buttons[row]
		if ab == null:
			continue
		var unit = board["player"][row]
		if unit == null:
			ab.text = "%s｜空台" % ROW_NAMES[ROW_KEYS[row]]
			ab.disabled = true
			continue
		var c: Dictionary = CARDS[String(unit["card"])]
		var is_target: bool = row == recv_row
		var predict := _predict_word(unit)
		ab.text = "%s｜%s·%d ·%s" % [ROW_NAMES[ROW_KEYS[row]], String(unit["keyword"]), int(unit["actions"]), predict]
		var no_actions := int(unit["actions"]) <= 0
		var finisher_blocked := bool(c.get("finisher", false)) and ball_quality != "chance"
		ab.disabled = not my_turn or not is_target or no_actions or finisher_blocked
		ab.modulate = Color("#fbbf24") if (my_turn and is_target) else Color("#94a3b8")


func _floater(world_pos: Vector3, text: String, color: Color) -> void:
	var label := Label3D.new()
	label.text = text
	label.font_size = 22
	label.pixel_size = 0.009
	label.outline_size = 10
	label.outline_modulate = Color("#0b1220")
	label.modulate = color
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = world_pos + Vector3(0.0, 1.15, 0.0)
	add_child(label)
	floaters.append({"node": label, "life": 1.0})


func _process(delta: float) -> void:
	if auto_tick:
		tick(delta)

	if active_timer > 0.0:
		active_timer -= delta

	# 球沿弧线飞向当前回球方落点
	var target_row := _depth_row(ball_depth)
	var target := _slot_pos(ball_side, target_row)
	if ball_t >= 1.0:
		ball_from = ball_node.position if ball_node != null else Vector3.ZERO
		ball_to = target
		ball_t = 0.0
	ball_t = minf(1.0, ball_t + delta / BALL_FLIGHT)
	var arc := 0.5 if ball_quality == "chance" else 0.3
	var pos: Vector3 = ball_from.lerp(ball_to, ball_t)
	pos.y = 0.45 + sin(PI * ball_t) * arc
	if ball_node != null:
		ball_node.position = pos
	# 球色随质量
	if ball_material != null:
		var ball_col := Color("#f8fafc")
		if ball_quality == "pressed":
			ball_col = Color("#4cc9f0")
		elif ball_quality == "chance":
			ball_col = Color("#ff8fa3")
		ball_material.albedo_color = ball_col
		ball_material.emission = ball_col

	# 炸弹滑向离散格
	bomb_vis_x = move_toward(bomb_vis_x, _bomb_x(bomb_pos), delta * 4.0)
	if bomb_node != null:
		bomb_node.position = Vector3(bomb_vis_x, 0.3, 0.0)

	# 跳字衰减
	for i in range(floaters.size() - 1, -1, -1):
		var f: Dictionary = floaters[i]
		f["life"] = float(f["life"]) - delta
		var node: Label3D = f["node"]
		if node == null or not is_instance_valid(node):
			floaters.remove_at(i)
			continue
		node.position += Vector3(0.0, delta * 0.4, 0.0)
		node.modulate.a = clampf(float(f["life"]), 0.0, 1.0)
		if float(f["life"]) <= 0.0:
			node.queue_free()
			floaters.remove_at(i)
	if ui_enabled:
		_refresh()


func state_text() -> String:
	return "phase=%s bomb=%d exchanges=%d kills=%d drops=%d last=%s" % [
		phase, bomb_pos, exchanges, kills, drops, last_word]


# ---------------------------------------------------------------- 合成音效（无外部音频文件）
func _play_sfx(kind: String) -> void:
	if not ui_enabled:
		return
	var player: AudioStreamPlayer
	if sfx_players.has(kind):
		player = sfx_players[kind]
	else:
		player = AudioStreamPlayer.new()
		add_child(player)
		sfx_players[kind] = player
	if player.playing:
		player.stop()
	player.stream = _sfx_stream(kind)
	player.play()


func _sfx_stream(kind: String) -> AudioStreamWAV:
	if sfx_cache.has(kind):
		return sfx_cache[kind]
	var rate := 22050
	var samples: Array = []
	match kind:
		"deploy": samples = _sfx_tone(660.0, 0.06, 0.2, "square")
		"hit": samples = _sfx_hit(0.09)
		"score": samples = _sfx_tone(523.0, 0.07, 0.22, "sine") + _sfx_tone(784.0, 0.11, 0.22, "sine")
		"drop": samples = _sfx_tone(180.0, 0.14, 0.24, "square")
		"win": samples = _sfx_win()
		"lose": samples = _sfx_lose()
	var n := samples.size()
	if n > 0:
		var attack := mini(int(rate * 0.006), n / 2)
		var release := mini(int(rate * 0.012), n / 2)
		for i in range(n):
			var f := 1.0
			if attack > 0 and i < attack:
				f *= float(i + 1) / float(attack)
			if release > 0 and i >= n - release:
				f *= float(n - i) / float(release)
			samples[i] = float(samples[i]) * f
	var bytes := PackedByteArray()
	for s in samples:
		var fv := clampf(float(s), -1.0, 1.0)
		var v := clampi(int(round(fv * 32767.0)), -32768, 32767)
		bytes.append(v & 0xff)
		bytes.append((v >> 8) & 0xff)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.stereo = false
	stream.data = bytes
	sfx_cache[kind] = stream
	return stream


func _sfx_tone(freq: float, dur: float, vol: float, wave: String) -> Array:
	var rate := 22050
	var n := int(rate * dur)
	var out: Array = []
	for i in range(n):
		var t := float(i) / rate
		var env := exp(-t * 18.0)
		var v := 0.0
		match wave:
			"sine": v = sin(TAU * freq * t)
			"square": v = 1.0 if fmod(TAU * freq * t, TAU) < PI else -1.0
			_: v = sin(TAU * freq * t)
		out.append(v * vol * env)
	return out


func _sfx_hit(dur: float) -> Array:
	var rate := 22050
	var n := int(rate * dur)
	var out: Array = []
	var smoothed := 0.0
	for i in range(n):
		var t := float(i) / rate
		var env := exp(-t * 22.0)
		var raw := randf() * 2.0 - 1.0
		smoothed = lerpf(smoothed, raw, 0.35)
		var thump := sin(TAU * 180.0 * t) * 0.5
		out.append((smoothed * 0.5 + thump) * 0.3 * env)
	return out


func _sfx_win() -> Array:
	var out: Array = _sfx_tone(523.25, 0.12, 0.22, "sine")
	out += _sfx_tone(659.25, 0.12, 0.22, "sine")
	out += _sfx_tone(783.99, 0.12, 0.22, "sine")
	out += _sfx_tone(1046.5, 0.32, 0.24, "sine")
	return out


func _sfx_lose() -> Array:
	var out: Array = _sfx_tone(392.0, 0.14, 0.2, "sine")
	out += _sfx_tone(329.63, 0.14, 0.2, "sine")
	out += _sfx_tone(261.63, 0.3, 0.2, "sine")
	return out
