# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

@tool
extends EditorPlugin
## 啟用外掛時登記 AIWatch 自動載入；停用時拿掉。

const AUTOLOAD := "AIWatch"
const PATH := "res://addons/ai_watch/ai_watch.gd"


func _enable_plugin() -> void:
	if not ProjectSettings.has_setting("autoload/" + AUTOLOAD):
		add_autoload_singleton(AUTOLOAD, PATH)


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD)


# ---------------------------------------------------------------- 檔案在編輯器外面被退回時重新載入

const RELOAD := "res://.godot/ai_reload.json"          ## 退回工具寫這個檔：{"scenes": ["res://…"]}


func _enter_tree() -> void:
	var t := Timer.new()
	t.wait_time = 1.0
	t.autostart = true
	t.timeout.connect(_reload_if_asked)
	add_child(t)


func _reload_if_asked() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	if not FileAccess.file_exists(RELOAD) or fs.is_scanning():
		return
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(RELOAD))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(RELOAD))
	fs.scan()
	if d is Dictionary:
		var open := EditorInterface.get_open_scenes()
		for s: String in (d as Dictionary).get("scenes", []):
			if s in open and FileAccess.file_exists(s):
				EditorInterface.reload_scene_from_path(s)   # 不重載的話，編輯器一存檔就把退回的結果蓋掉
	print("AIWatch：檔案被退回，已重新掃描")
