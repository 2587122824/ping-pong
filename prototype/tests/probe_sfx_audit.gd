extends SceneTree

# 合成音效 sanity 探针：各音效流非空、样本全部有限、峰值电平正常（不全为静音 / 不削波）。

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene = load("res://formation_battle_v03.tscn")
	var battle: Variant = scene.instantiate()
	battle.ui_enabled = false
	root.add_child(battle)
	await process_frame

	for kind in ["deploy", "hit", "reflect", "combo", "explode", "tick", "win"]:
		var stream: AudioStreamWAV = battle._sfx_stream(kind)
		var data: PackedByteArray = stream.data
		var count := data.size() / 2
		assert(count > 0, "%s empty stream" % kind)
		var finite := true
		var peak := 0.0
		var dc := 0.0
		for i in range(count):
			var lo: int = data[i * 2]
			var hi: int = data[i * 2 + 1]
			var v: int = lo | (hi << 8)
			if v >= 32768:
				v -= 65536
			var fv := float(v) / 32767.0
			if not is_finite(fv):
				finite = false
			peak = maxf(peak, absf(fv))
			dc += fv
		dc /= float(count)
		assert(finite, "%s has non-finite sample" % kind)
		assert(peak > 0.01, "%s near silent: peak=%.3f" % [kind, peak])
		assert(peak <= 1.0, "%s clipped: peak=%.3f" % [kind, peak])
		print("%s: samples=%d peak=%.3f dc=%.4f" % [kind, count, peak, dc])

	print("sfx audit ok")
	battle.queue_free()
	quit()
