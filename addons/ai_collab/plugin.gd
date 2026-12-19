# 未測試的草稿。
# 啟用外掛時把 AIWatch 加成自動載入腳本，停用時移除。
@tool
extends EditorPlugin

const AUTOLOAD_NAME := "AIWatch"
const AUTOLOAD_PATH := "res://addons/ai_collab/ai_watch.gd"


func _enter_tree() -> void:
	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)


func _exit_tree() -> void:
	remove_autoload_singleton(AUTOLOAD_NAME)
