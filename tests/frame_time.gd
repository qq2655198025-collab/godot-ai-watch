# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends Node3D
## 幀時間：20 個角色在有燈、有影子的場地裡繞圈走，量每一幀實際花多久。由 tools/frame_time.py 開、關 AIWatch 交錯跑。
##   godot --fixed-fps 60 --disable-vsync --path . res://tests/frame_time.tscn [-- --no-aiwatch]
## --fixed-fps 60 讓每一幀剛好一個物理格，開和關的模擬完全一樣（最後印出的 state 要相同）。

const N := 20
const WARM := 180
const FRAMES := 1800


class Walker extends CharacterBody3D:
	var ai_probe: AIProbe                      ## AIWatch 有開才會填；關掉時連標記都不做，等於沒裝
	var hp := 100.0
	var state := 0
	var tick := 0

	func _physics_process(_d: float) -> void:
		tick += 1
		state = tick / 60 % 5
		var want := Vector3(3, 0, 0).rotated(Vector3.UP, tick * 0.02 + get_index())
		if ai_probe:
			ai_probe.expect_motion(true, null, &"walk")
			ai_probe.mark_phase(AIProbe.Phase.DECISION_COMPLETED, want)
			ai_probe.mark_phase(AIProbe.Phase.MOTION_REQUESTED, want)
		velocity = want
		move_and_slide()
		if ai_probe:
			ai_probe.mark_phase(AIProbe.Phase.MOTION_COMPLETED, global_position)


func _ready() -> void:
	_box(Vector3(0, -0.5, 0), Vector3(60, 1, 60))
	for i in 60:
		_box(Vector3(i % 10 * 6 - 27, 1, i / 10 * 10 - 25), Vector3(1, 2, 1))
	for i in 6:
		var l := OmniLight3D.new()
		l.position = Vector3(i * 9 - 22, 4, 0)
		l.omni_range = 14.0
		l.shadow_enabled = true
		add_child(l)
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(Vector3(0, 22, 30), Vector3.ZERO)
	for i in N:
		var w := Walker.new()
		var s := CollisionShape3D.new()
		s.shape = CapsuleShape3D.new()
		w.add_child(s)
		var m := MeshInstance3D.new()
		m.mesh = CapsuleMesh.new()
		w.add_child(m)
		var p := AIProbe.new()
		p.name = "AIProbe"
		p.code = "#N%d" % i
		p.important = i < 3
		p.fields = PackedStringArray(["state", "hp"])
		p.state_limits = {4: 99.0}
		w.add_child(p)
		w.position = Vector3(i % 5 * 6 - 12, 1.05, i / 5 * 10 - 20)
		add_child(w)
		p.moves_by_itself = true
	AIWatch.contracts.bounds = [AABB(Vector3(-100, -10, -100), Vector3(200, 20, 200))]
	await measure(get_tree(), WARM, FRAMES)
	var sum := Vector3.ZERO
	for w in get_children():
		if w is Walker:
			sum += (w as Walker).global_position
	print("FRAMETIME_STATE %s probes=%d violations=%d" % [sum, AIWatch.probes().size(), AIWatch.anomalies.size()])
	get_tree().quit()


## 熱身 warm 幀，再量 frames 幀：從一次畫完到下一次畫完
static func measure(tree: SceneTree, warm: int, frames: int) -> void:
	for i in warm:
		await RenderingServer.frame_post_draw
	var us := PackedInt32Array()
	var last := Time.get_ticks_usec()
	for i in frames:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		us.append(now - last)
		last = now
	us.sort()
	var sum := 0
	for v in us:
		sum += v
	print("FRAMETIME frames=%d mean_us=%.1f p50_us=%d p99_us=%d vsync=%d" % [frames, float(sum) / frames, us[frames / 2], us[int(frames * 0.99)], DisplayServer.window_get_vsync_mode()])


func _box(at: Vector3, size: Vector3) -> void:
	var b := StaticBody3D.new()
	var s := CollisionShape3D.new()
	s.shape = BoxShape3D.new()
	(s.shape as BoxShape3D).size = size
	b.add_child(s)
	var m := MeshInstance3D.new()
	m.mesh = BoxMesh.new()
	(m.mesh as BoxMesh).size = size
	b.add_child(m)
	b.position = at
	add_child(b)
