# 未測試的草稿（Godot 4.7.2，GDScript）。
# AIWatch：自動載入腳本，集中收集所有 AIProbe 的資料。
# - 處理順序排最後，在所有遊戲邏輯之後取樣
# - 緩衝放在這裡，物件被刪掉資料也還在
# - 緩衝預先配好、覆寫不新建
# - 平時只存在記憶體，出事或被要求時才寫成證據包
extends Node

signal anomaly(event: Dictionary)

const BUFFER_SECONDS := 5.0
const STATE_HZ := 15
const EVIDENCE_DIR := "user://ai_evidence"

var frame: int = 0  # 自己的格數，每個測試開始時歸零

var _capacity: int = 300
var _state_every: int = 4
var _probes: Dictionary = {}   # tag -> AIProbe
var _buffers: Dictionary = {}  # tag -> Array[Dictionary]，固定長度的環形緩衝
var _heads: Dictionary = {}    # tag -> 下一個要寫的位置
var _events: Array[Dictionary] = []
var _inputs: Array[Dictionary] = []  # 每格的輸入紀錄，和緩衝一起就是重播檔


func _ready() -> void:
	process_physics_priority = 1000
	var tps := Engine.physics_ticks_per_second
	_capacity = int(BUFFER_SECONDS * tps)
	_state_every = maxi(1, tps / STATE_HZ)


## 每個測試開始時呼叫。
func reset() -> void:
	frame = 0
	_events.clear()
	_inputs.clear()
	for tag in _buffers:
		_heads[tag] = 0
		for rec in _buffers[tag]:
			rec.clear()


func register(probe: AIProbe) -> void:
	var base := probe.tag
	var tag := base
	var n := 2
	while _probes.has(tag):
		tag = "%s_%d" % [base, n]
		n += 1
	if tag != base:
		push_warning("AIWatch: 短碼 %s 重複，改成 %s" % [base, tag])
		probe.tag = tag
	_probes[tag] = probe
	if not _buffers.has(tag):
		var buf: Array[Dictionary] = []
		buf.resize(_capacity)
		for i in _capacity:
			buf[i] = {}
		_buffers[tag] = buf
		_heads[tag] = 0


func unregister(probe: AIProbe) -> void:
	_probes.erase(probe.tag)  # 緩衝保留


## 由玩家控制器每個物理格呼叫一次，記下這格的輸入。
## 例如 {"move": Vector2(0, -1), "look": Vector2i(12, -4), "actions": ["attack"]}
func record_input(input: Dictionary) -> void:
	var rec := input.duplicate()
	rec["frame"] = frame
	_inputs.append(rec)
	if _inputs.size() > _capacity:
		_inputs.pop_front()


func record_event(probe: AIProbe, event_name: StringName) -> void:
	_events.append({"frame": frame, "tag": probe.tag, "event": String(event_name)})
	_sample(probe.tag, probe, true)


func _physics_process(_delta: float) -> void:
	frame += 1
	var state_tick := frame % _state_every == 0
	for tag in _probes:
		var p: AIProbe = _probes[tag]
		if not is_instance_valid(p):
			continue
		if p.key_object or state_tick:
			_sample(tag, p, state_tick)
	_check_invariants()


func _sample(tag: String, p: AIProbe, include_state: bool) -> void:
	var buf: Array[Dictionary] = _buffers[tag]
	var rec: Dictionary = buf[_heads[tag]]
	rec["frame"] = frame
	p.sample_into(rec, include_state)
	_heads[tag] = (_heads[tag] + 1) % _capacity


## 通用檢查的例子：位置出現 NaN 或無限大。
## 遊戲專用的條件（追擊發呆、卡樓梯、攻擊穿牆）由各遊戲另外加。
func _check_invariants() -> void:
	for tag in _probes:
		var p: AIProbe = _probes[tag]
		if not is_instance_valid(p):
			continue
		var target := p.get_parent()
		if target is Node3D:
			var pos: Vector3 = target.global_position
			if not pos.is_finite():
				_raise({"frame": frame, "tag": tag, "code": "NUMBER_BROKEN", "detail": "位置不是有限數值"})


func _raise(event: Dictionary) -> void:
	anomaly.emit(event)
	save_evidence(String(event.get("code", "anomaly")))


## 回傳某個物件最近幾秒的紀錄，由舊到新。給 MCP 查詢工具用。
func query(tag: String, seconds: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _buffers.has(tag):
		return out
	var count := mini(_capacity, int(seconds * Engine.physics_ticks_per_second))
	var buf: Array[Dictionary] = _buffers[tag]
	var start: int = (_heads[tag] - count + _capacity) % _capacity
	for i in count:
		var rec: Dictionary = buf[(start + i) % _capacity]
		if not rec.is_empty():
			out.append(rec.duplicate())
	return out


## 把緩衝、事件和輸入寫成證據包（也就是重播檔的原料）。
func save_evidence(reason: String) -> String:
	DirAccess.make_dir_recursive_absolute(EVIDENCE_DIR)
	var path := "%s/%d_%s.json" % [EVIDENCE_DIR, Time.get_unix_time_from_system(), reason.validate_filename()]
	var data := {
		"reason": reason,
		"frame": frame,
		"events": _events,
		"inputs": _inputs,
		"probes": {},
	}
	for tag in _buffers:
		data["probes"][tag] = query(tag, BUFFER_SECONDS)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("AIWatch: 寫不出證據包 %s" % path)
		return ""
	f.store_string(JSON.stringify(data, "  "))
	return path
