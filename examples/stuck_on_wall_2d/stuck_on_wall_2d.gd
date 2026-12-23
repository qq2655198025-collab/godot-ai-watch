# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends Node2D
## Smallest 2D example: the enemy wants to reach the goal, but a wall is in the way.
## Godot reports no error. AIWatch notices and writes evidence files after about 5 seconds.
## 最小 2D 範例：敵人想走到目標，中間有牆。Godot 不會報錯；AIWatch 會發現，約 5 秒後寫出證據檔。


func _ready() -> void:
	var watch := get_node_or_null(^"/root/AIWatch")
	if watch == null:
		push_error("AIWatch is missing. Enable the plugin: Project > Project Settings > Plugins > Godot AI Watch.")
		return
	watch.evidence_saved.connect(_on_evidence_saved)
	watch.mark_start(&"example")


func _on_evidence_saved(path: String) -> void:
	print("Evidence saved: ", path)
	$Label.text = "Evidence saved:\n" + path
