# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends Node
## 開銷量測：AIWatch 每個 tick 花多久（微秒）。看「階段＋取樣＋契約」那一行；其他是對照和拆開量。
## Godot --headless --path . res://tests/overhead.tscn -- n=50

const TICKS := 3000


class Body extends CharacterBody3D:
	var ai_probe: AIProbe
	var hp := 100.0
	var state := 1
	var alive := true
	var mode := &"hunt"


func _ready() -> void:
	var n := 50
	for a in OS.get_cmdline_user_args():
		if a.begins_with("n="):
			n = int(a.trim_prefix("n="))
	AIWatch.set_physics_process(false)
	AIWatch._rules = null
	AIWatch.reset()
	var bodies: Array[Body] = []
	for i in n:
		var b := Body.new()
		var p := AIProbe.new()
		p.name = "AIProbe"
		p.code = "#N%d" % i
		p.watch_id = "bench/%03d" % i
		p.important = i < 3
		p.fields = PackedStringArray(["state", "mode", "hp", "alive"])
		b.add_child(p)
		add_child(b)
		b.set_physics_process(true)            # 沒開的話會被當成不在場，四條契約都跳過，量到的是空轉
		b.velocity = Vector3(3, 0, 0)
		bodies.append(b)
	await get_tree().physics_frame
	var move := func(t: int) -> void:
		for b in bodies:
			b.position.x += 0.05                   # 每秒 3 公尺
			b.state = t % 5
	_run("關閉", n, move, func(_t: int) -> void: pass)
	_run("只讀", n, move, func(_t: int) -> void:
		for b in bodies:
			var _p := b.global_position
			var _v := b.velocity
			var _a: Variant = b.get(&"state")
			var _b: Variant = b.get(&"mode")
			var _c: Variant = b.get(&"hp")
			var _e: Variant = b.get(&"alive"))
	_run("PackedArray", n, move, func(_t: int) -> void: AIWatch._physics_process(1.0 / 60.0))
	_run("階段標記×4", n, move, func(_t: int) -> void:
		for b in bodies:
			for k in 4:
				b.ai_probe.mark_phase(k, Vector3.ONE))
	# 遊戲裡的樣子：每個角色標 4 次階段、自己會走、有狀態上限，再加上取樣和四條契約
	for b in bodies:
		b.ai_probe.moves_by_itself = true
		b.ai_probe.state_limits = {4: 99.0}
	AIWatch.contracts.bounds = [AABB(Vector3(-10000, -10, -10000), Vector3(20000, 20, 20000))]
	_run("階段＋取樣＋契約", n, move, func(_t: int) -> void:
		for b in bodies:
			for k in 4:
				b.ai_probe.mark_phase(k + 1, Vector3(3, 0, 0))
		AIWatch._physics_process(1.0 / 60.0))
	# 拆開量：標記先做好（不算時間），再各量一塊
	var mark := func(t: int) -> void:
		move.call(t)
		for b in bodies:
			for k in 4:
				b.ai_probe.mark_phase(k + 1, Vector3(3, 0, 0))
	AIWatch.contracts.enabled = false
	_run("拆：取樣", n, mark, func(_t: int) -> void: AIWatch._physics_process(1.0 / 60.0))
	AIWatch.contracts.enabled = true
	var step := func(t: int) -> void:
		mark.call(t)
		AIWatch.contracts.enabled = false
		AIWatch._physics_process(1.0 / 60.0)
		AIWatch.contracts.enabled = true
	_run("拆：契約", n, step, func(_t: int) -> void: AIWatch.contracts.tick(AIWatch, 1.0 / 60.0, AIWatch._excuse))
	for r: Dictionary in AIWatch.contracts.stats().values():
		if r.ok + r.bad + r.excused == 0:
			push_error("OVERHEAD 契約沒有真的檢查到東西，數字不能用")
	_run("Dictionary+JSON", n, move, func(_t: int) -> void:
		var d := {}
		for b in bodies:
			var q := b.global_position
			d[b.ai_probe.code] = {"pos": [q.x, q.y, q.z], "vel": [b.velocity.x, b.velocity.y, b.velocity.z],
				"state": b.state, "mode": b.mode, "hp": b.hp, "alive": b.alive}
		JSON.stringify(d))
	var t0 := Time.get_ticks_usec()
	var ex: Dictionary = AIWatch.export_records()
	var t1 := Time.get_ticks_usec()
	var dir := ProjectSettings.globalize_path("user://perf_%d" % t0)
	var why := AICapsule.write_package(dir, {"observations.jsonl": "\n".join(ex.observations) + "\n", "world_digest.json": JSON.stringify(ex.digest)}, {})
	var t2 := Time.get_ticks_usec()
	print("OVERHEAD 封存 n=%d 匯出 %.0f ms、寫檔加核對 %.0f ms %s" % [n, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, why])
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)
	get_tree().quit()


func _run(label: String, n: int, move: Callable, body: Callable) -> void:
	AIWatch.reset()                            # 每組重新開始：上一組沒取樣時走掉的距離不能算成瞬移
	var us := PackedInt32Array()
	for t in TICKS:
		move.call(t)
		var t0 := Time.get_ticks_usec()
		body.call(t)
		us.append(Time.get_ticks_usec() - t0)
	us.sort()
	var sum := 0
	for v in us:
		sum += v
	print("OVERHEAD n=%d %-16s 平均 %.1f  P95 %d  P99 %d  最大 %d 微秒" % [n, label, float(sum) / TICKS, us[int(TICKS * 0.95)], us[int(TICKS * 0.99)], us[-1]])
