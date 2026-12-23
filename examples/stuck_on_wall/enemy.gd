# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends CharacterBody3D
## Walks straight to the goal and does not know about walls. That is the bug this example records.
## 直直走向目標，不知道有牆。這就是範例要記錄的 bug。

@export var goal: Node3D

@onready var probe: AIProbe = $AIProbe


func _ready() -> void:
	probe.moves_by_itself = true   # this body decides to move by itself, so "no progress" is a problem


func _physics_process(_delta: float) -> void:
	var to_goal := goal.global_position - global_position
	to_goal.y = 0.0
	var arrived := to_goal.length() < 0.5
	var wanted := Vector3.ZERO if arrived else to_goal.normalized() * 3.0
	# Tell the probe what the game wants, not what the body is doing.
	# 告訴探針「遊戲想要什麼」，不是「身體正在做什麼」。
	# Release builds remove the probe, so check it first. / 正式版會移除探針，所以先檢查。
	if is_instance_valid(probe):
		probe.expect_motion(not arrived, goal, &"chase")
		probe.mark_phase(AIProbe.Phase.DECISION_COMPLETED, wanted)
	velocity = wanted
	move_and_slide()
