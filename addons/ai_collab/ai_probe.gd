# 未測試的草稿（Godot 4.7.2，GDScript）。
# AIProbe 掛在要觀察的物件底下，只宣告要記什麼，不自己跑每格的邏輯。
# 實際取樣由自動載入的 AIWatch 統一做。
class_name AIProbe
extends Node

## 截圖和文字報告共用的短碼。撞名時 AIWatch 會自動加流水號。
@export var tag: String = "#E1"
## 父物件上的物理欄位，重點物件每格記。
@export var physics_fields: Array[StringName] = [&"global_position", &"velocity"]
## 遊戲狀態，用相對路徑加屬性，例如 ^"..:hp" 或 ^"../StateMachine:current_state"。
@export var state_paths: Array[NodePath] = []
## 玩家、首領這類重點物件設 true，物理欄位每格記；其他物件跟著狀態取樣頻率。
@export var key_object: bool = false

var _field_paths: Array[NodePath] = []


func _enter_tree() -> void:
	if not OS.is_debug_build():
		return
	_field_paths.clear()
	for f in physics_fields:
		_field_paths.append(NodePath(String(f)))
	AIWatch.register(self)


func _ready() -> void:
	if not OS.is_debug_build():
		queue_free()  # 正式版自動移除


func _exit_tree() -> void:
	if OS.is_debug_build():
		AIWatch.unregister(self)  # 緩衝在 AIWatch 裡，資料不會跟著消失


## 受傷、切換狀態時呼叫，立刻補記一筆。
func mark_event(event_name: StringName) -> void:
	if OS.is_debug_build():
		AIWatch.record_event(self, event_name)


## 把目前的值寫進 AIWatch 預先配好的字典，不新建字典。
func sample_into(rec: Dictionary, include_state: bool) -> void:
	var target := get_parent()
	rec["tag"] = tag
	for i in _field_paths.size():
		rec[physics_fields[i]] = _plain(target.get_indexed(_field_paths[i]))
	if include_state:
		for p in state_paths:
			var node := get_node_or_null(NodePath(p.get_concatenated_names()))
			var key := String(p)
			if node == null:
				rec[key] = null
			else:
				rec[key] = _plain(node.get_indexed(NodePath(p.get_concatenated_subnames())))


## 只存純值，避免存到節點、陣列或字典的參考。
static func _plain(v: Variant) -> Variant:
	match typeof(v):
		TYPE_OBJECT:
			if v is Node:
				return String(v.name)
			return str(v)
		TYPE_ARRAY, TYPE_DICTIONARY:
			return str(v)
		_:
			return v
