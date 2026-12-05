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
const RALLY_INTERVAL := 0.8
const MAX_SECONDS := 90.0

const TYPE_COLORS := {
	"fast": Color("#fb923c"),
	"spin": Color("#f472b6"),
	"control": Color("#34d399"),
	"counter": Color("#60a5fa")
}

# 攻方类型 → 守方类型：>1.25 克制，<0.8 被反制，其余相持
const COUNTER := {
	"fast": {"fast": 1.0, "spin": 0.7, "control": 1.3, "counter": 0.7},
	"spin": {"fast": 1.4, "spin": 1.0, "control": 0.7, "counter": 0.6},
	"control": {"fast": 0.8, "spin": 1.4, "control": 1.0, "counter": 0.9},
	"counter": {"fast": 1.2, "spin": 1.4, "control": 1.1, "counter": 1.0}
}

# 单路验证用 6 张牌：每张只保留一个关键词
const CARDS := {
	"serve": {"name": "转不转发球", "type": "control", "zone": "far", "keyword": "发球", "actions": 3, "depth": "far"},
	"short": {"name": "摆短", "type": "control", "zone": "near", "keyword": "短球", "actions": 3, "depth": "near"},
	"long": {"name": "劈长", "type": "control", "zone": "far", "keyword": "长球", "actions": 3, "depth": "far"},
	"loop": {"name": "前冲弧圈", "type": "spin", "zone": "mid", "keyword": "压制", "actions": 3, "depth": "mid"},
	"fast": {"name": "正手快攻", "type": "fast", "zone": "near", "keyword": "抢攻", "actions": 3, "depth": "mid"},
	"smash": {"name": "正手扣杀", "type": "counter", "zone": "mid", "keyword": "终结", "actions": 1, "depth": "mid", "finisher": true}
}

# ---------------------------------------------------------------- 状态
var ui_enabled := true
var auto_tick := true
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

# ---------------------------------------------------------------- 3D 节点
var battle_camera: Camera3D
var ball_node: MeshInstance3D
var bomb_node: MeshInstance3D
var tokens := {"player": [null, null, null], "enemy": [null, null, null]}
var token_labels := {"player": [null, null, null], "enemy": [null, null, null]}
var floaters: Array = []
var status_label: Label
var ball_vis_x := 0.0
var bomb_vis_x := 0.0


func _ready() -> void:
	if ui_enabled:
		_build_world()
		_build_ui()
	restart()


func restart() -> void:
	phase = "battle"
	battle_time = 0.0
	rally_timer = 0.0
	bomb_pos = 0
	exchanges = 0
	kills = 0
	drops = 0
	stat_pressed = 0
	stat_chance = 0
	stat_normal = 0
	last_word = "开局发球"
	end_reason = ""
	for side in ["player", "enemy"]:
		for row in range(ROWS):
			board[side][row] = null
	_deploy_opening()
	_serve()
	if ui_enabled:
		_refresh()


# 固定开场布阵（验证版自动摆好，便于直接看对拉）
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
	ball_depth = "mid"
	ball_last_type = "serve"


# ---------------------------------------------------------------- 战斗推进
func tick(delta: float) -> void:
	if phase != "battle":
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
	var unit: Dictionary = receiver
	var card_id := String(unit["card"])
	var c: Dictionary = CARDS[card_id]
	# 终结招式门槛：只有机会球才能出手
	if bool(c.get("finisher", false)) and ball_quality != "chance":
		_drop_point(side, "终结需机会球")
		return

	var opp := "player" if side == "enemy" else "enemy"

	# 终结机会球：一板打死，推两格
	if bool(c.get("finisher", false)) and ball_quality == "chance":
		unit["actions"] = int(unit["actions"]) - 1
		kills += 1
		_push_bomb(opp, 2)
		last_word = "得分！一板打死"
		_floater(_slot_pos(opp, int(unit["row"])), last_word, "#fbbf24")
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

	ball_side = opp
	ball_quality = new_quality
	ball_depth = String(c["depth"])
	ball_last_type = ctype
	exchanges += 1
	last_word = word
	_floater(_slot_pos(side, int(unit["row"])), word, TYPE_COLORS[ctype])
	if new_quality == "chance":
		_floater(_slot_pos(opp, _depth_row(ball_depth)), "机会球", "#ff8fa3")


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
	_floater(_slot_pos(side, _depth_row(ball_depth)), "失守", "#ef4444")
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
	elif bomb_pos >= BOMB_MAX:
		phase = "won"
		end_reason = "敌方底线被突破"


func _after_point() -> void:
	if phase == "battle":
		_serve()


func _exit_if_empty(unit: Dictionary) -> void:
	if int(unit["actions"]) <= 0:
		board[String(unit["side"])][int(unit["row"])] = null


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

	# 球
	ball_node = MeshInstance3D.new()
	var ball_mesh := SphereMesh.new()
	ball_mesh.radius = 0.13
	ball_mesh.height = 0.26
	ball_node.mesh = ball_mesh
	ball_node.material_override = _material(Color("#f8fafc"), true)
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


func _slot_pos(side: String, row: int) -> Vector3:
	var sign := -1.0 if side == "player" else 1.0
	return Vector3(sign * float(ROW_X[ROW_KEYS[row]]), 0.06, 0.0)


func _material(color: Color, emissive := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if emissive:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 0.5
	return material


func _refresh() -> void:
	# 单位令牌：简化为球 + 头顶标签，随 board 同步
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
			token.material_override = _material(TYPE_COLORS[String(unit["type"])], true)
			label.visible = true
			label.position = _slot_pos(side, row) + Vector3(0.0, 0.78, 0.0)
			label.text = "%s·%s" % [String(unit["keyword"]), int(unit["actions"])]
			label.modulate = TYPE_COLORS[String(unit["type"])]
	if status_label != null:
		status_label.text = "回合 %d  击杀 %d  失守 %d  炸弹格 %d ｜ %s" % [
			exchanges, kills, drops, bomb_pos, last_word]


func _floater(world_pos: Vector3, text: String, color: Color) -> void:
	var label := Label3D.new()
	label.text = text
	label.font_size = 28
	label.pixel_size = 0.011
	label.outline_size = 10
	label.outline_modulate = Color("#0b1220")
	label.modulate = color
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = world_pos + Vector3(0.0, 1.0, 0.0)
	add_child(label)
	floaters.append({"node": label, "life": 1.0})


func _process(delta: float) -> void:
	if auto_tick:
		tick(delta)
	# 球平滑飞向当前回球侧对应落点
	var target_row := _depth_row(ball_depth)
	var sign := -1.0 if ball_side == "player" else 1.0
	var target_x := sign * float(ROW_X[ROW_KEYS[target_row]])
	ball_vis_x = move_toward(ball_vis_x, target_x, delta * 6.0)
	if ball_node != null:
		ball_node.position = Vector3(ball_vis_x, 0.45, 0.0)
	# 炸弹滑向离散格
	bomb_vis_x = move_toward(bomb_vis_x, float(bomb_pos), delta * 4.0)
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
