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
