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
