# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

@tool
class_name AIProbe
extends Node
## 掛在要觀察的物件底下（父節點就是被觀察的對象）。
## 只宣告「我是誰、要記哪些欄位」；取樣、緩衝、檢查都在 AIWatch 做。
## 正式版（非 debug build）自己移除。

## 短碼，例如 #P1 玩家、#B1 頭目、#E3 第三隻敵人。重複時 AIWatch 會自動加後綴並警告。
@export var code := ""
## 永久 ID：同一個東西在每次執行都一樣，拿來對照兩次執行。改節點名字不會變。
##   場景裡擺好的：編輯器自動產生一次，複製節點時發現重複會自動換新的。
##   執行時生成的：程式設定，用 AIWatch.spawn_id(生成器, 通道) 或有意義的名字（wave_03/slot_02）。
##   空的：AIWatch 用短碼代替。
@export var watch_id := ""
## 重要物件（主角、頭目）每個物理格記狀態欄位和畫面位置；一般物件每秒 normal_hz 次。位置和速度兩種都每格記
@export var important := false
## 平時定期記（每秒 state_hz 次）的父節點屬性
@export var fields: PackedStringArray = []
## 也要記的欄位（狀態機、血量、生死）。匯出時一變就多一筆
@export var instant_fields: PackedStringArray = []
## 欄位名 → 名稱表：把整數列舉（例如狀態機）記成名字
var enum_names: Dictionary = {}

## 「應該移動」的意圖，只由遊戲的高層規則設定（expect_motion），不從速度或移動旗標推。
enum Intent { UNKNOWN, EXPECTED, NOT_EXPECTED }
const INTENT_NAMES := ["UNKNOWN", "EXPECTED", "NOT_EXPECTED"]

## 一個物理 tick 裡遊戲走到哪一步。遊戲自己呼叫 mark_phase() 標；AIWatch 取樣的那一刻是 GAMEPLAY_TICK_END。
enum Phase { INPUT_CONSUMED, DECISION_COMPLETED, NAVIGATION_RESULT_CONSUMED, MOTION_REQUESTED, MOTION_COMPLETED, GAMEPLAY_TICK_END }

## 給契約檢查（AIContracts）用的宣告
var moves_by_itself := false      ## AI 角色：自己決定要走，走不動算異常。玩家控制的不設
var state_field := &"state"       ## 狀態機是哪個屬性
var state_limits := {}:           ## 狀態名 → 最多幾秒。只宣告一次性的狀態；待命、巡邏、等玩家不要寫
	set(v):
		state_limits = v
		limits.clear()
var extra_motion := Vector3.ZERO  ## 這一格除了速度以外該有的位移（根運動）
var jumped_tick := -1             ## 最近一次宣告瞬移是哪一格

var entity := 0                   ## AIWatch 給的編號（entity_table 的第幾個），0 是還沒登記
var slot := -1                    ## 環形緩衝的第幾欄，-1 是沒有位子（超過 max_slots）

## sample_sequence：每標一次階段、每取一筆樣、每記一個事件加 1（全部探針共用）
static var seq := 0
static var px_per_m := 64.0       ## AIWatchConfig.pixels_per_meter

var live := false                  ## 這一格取樣時在不在場（和 is_live() 同樣的條件，AIWatch 每格算一次）
var motion_excuse := -1            ## 遊戲說「現在本來就走不動」（V04 不算）：1 是、0 不是、-1 沒說（改問規則腳本的 contract_excuse）。每格都走的角色很多時設這個比較省
var last_pos := Vector3.INF
var last_vel := Vector3.ZERO
var drawn_at := Vector3.ZERO      ## 上一次畫出來的位置
var drawn := false
var first_sample := true

## 每格都要用的東西先記好（進場時填）
var body: Node                    ## 被觀察的對象：Node3D 或 Node2D，其他是 null
var node3d: Node3D                ## 同一個；不是 Node3D 就是 null
var flat := false                 ## 2D 物件。緩衝和規則裡的位置、速度一律是公尺：2D 的 (x, y) 像素放在 (x, 0, z)，輸出時才換回像素
var char_body: CharacterBody3D    ## 同一個；不是 CharacterBody3D 就是 null
var ring: AIRing
var track: RefCounted             ## AIContracts 記的檢查狀態
var _phase_at := 0                ## 正在累積的那一格，我的階段從緩衝的第幾個開始（AIWatch 每格更新）
var _phase_seq := PackedInt32Array([0, 0, 0, 0, 0, 0])   ## 有位子時就是 ring 的那兩個陣列（同一份，不是複製）；沒有位子時寫進自己這份，沒人讀
var _phase_value := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
var columns: Array[StringName] = []   ## 要從對象讀的欄位（不含 observe() 的），最多到緩衝的欄位數
var has_observed := false
var limits := {}                  ## AIContracts 用：狀態原值 → 上限秒數，查過一次就記住
var has_active := false
var has_alive := false

var _w: Node = null
var _n_fields := 0
var _intent := Intent.UNKNOWN
var _intent_at := -1.0e9          ## 最後一次回報的遊戲時間（AIWatch.game_time）
var _intent_since := -1.0e9       ## 這一段 EXPECTED 從什麼時候開始
var _intent_target: Node = null
var _intent_reason := &""
var _motion_reported := false     ## 這一段 EXPECTED 已經報過「沒動」
var _observed := {}               ## observe() 回報的值（只存純值）

var _field_names: Array[StringName] = []


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		_editor_watch_id()
		return
	if not OS.is_debug_build():
		return
	_field_names.clear()
	for f in fields:
		_field_names.append(StringName(f))
	for f in instant_fields:
		if not fields.has(f):
			_field_names.append(StringName(f))
	_n_fields = _field_names.size()
	for k: String in _observed:
		_field_names.append(StringName("obs." + k))
	node3d = target() as Node3D
	flat = target() is Node2D
	body = target() if flat else node3d
	char_body = target() as CharacterBody3D
	has_active = &"active" in target()
	has_alive = &"alive" in target()
	_w = get_tree().root.get_node_or_null(^"AIWatch")
	if _w and not _w.enabled:                      # 正式版或 --no-aiwatch
		_w = null
	if _w:
		ring = _w.ring
		columns = _field_names.slice(0, mini(_n_fields, ring.cols))
		has_observed = not _observed.is_empty()
		code = _w.register(self)
		if &"ai_probe" in target():
			target().set(&"ai_probe", self)       # 遊戲想標階段時直接用，不用每格找


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if not OS.is_debug_build():
		queue_free()


func _exit_tree() -> void:
	var w := _watch()
	if w:
		w.unregister(self)        # 緩衝在 AIWatch 裡，資料不會跟著消失
		if &"ai_probe" in target():
			target().set(&"ai_probe", null)
	_w = null
	ring = null
	track = null


# ---------------------------------------------------------------- 永久 ID（編輯器裡）

## 場景裡的探針第一次放進來時產生 ID；複製貼上會帶著同一個 ID，發現重複就換新的
func _editor_watch_id() -> void:
	var root := get_tree().edited_scene_root
	if root == null or (owner != null and owner != root):
		return                                     # 別的場景檔帶進來的，由那個場景自己管
	var fixed := AIProbe.unique_watch_id(watch_id, AIProbe.used_watch_ids(root, self))
	if fixed != watch_id:
		watch_id = fixed
		notify_property_list_changed()


## 這棵樹裡其他探針用掉的 ID
static func used_watch_ids(root: Node, except: AIProbe) -> PackedStringArray:
	var out := PackedStringArray()
	for n in root.find_children("*", "Node", true, false):
		if n is AIProbe and n != except and (n as AIProbe).watch_id != "":
			out.append((n as AIProbe).watch_id)
	return out


## 已經有、又沒人重複 → 原樣；空的或重複 → 產生新的
static func unique_watch_id(current: String, used: PackedStringArray) -> String:
	if current != "" and not used.has(current):
		return current
	var id := ""
	while id == "" or used.has(id):
		id = "scene/%08x%08x" % [randi(), randi()]
	return id


# ---------------------------------------------------------------- 階段

## 遊戲走到這一步了。value 是這一步的結果：要的速度、實際位置、導航給的方向、移動輸入。不配置記憶體。
## 每個角色每格叫四次，是觀測器最常跑的一段：只改自己的欄位，不碰別的物件（那樣慢兩倍多）。
func mark_phase(phase: Phase, value := Vector3.ZERO) -> void:
	var i := _phase_at + phase
	seq += 1
	_phase_seq[i] = seq
	_phase_value[i] = value


## 2D 遊戲用這個：value 是像素（速度就是像素／秒）
func mark_phase_2d(phase: Phase, value := Vector2.ZERO) -> void:
	mark_phase(phase, to_m(value))


static func to_m(v: Vector2) -> Vector3:
	return Vector3(v.x, 0.0, v.y) / px_per_m


static func to_px(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z) * px_per_m


## 內部的公尺值 → 給人和 AI 看的值：2D 是像素
func shown(v: Vector3) -> Variant:
	return to_px(v) if flat else v


## AIWatch 給位子（r 是 null：收回位子）
func place(r: AIRing, at_slot: int) -> void:
	slot = at_slot if r else -1
	if r:
		_phase_seq = r.phase_seq
		_phase_value = r.phase_value
		_phase_at = r.next_base + slot * AIRing.PHASES
	else:
		_phase_seq = PackedInt32Array([0, 0, 0, 0, 0, 0])
		_phase_value = PackedVector3Array()
		_phase_value.resize(AIRing.PHASES)
		_phase_at = 0


## 正在累積的那一格最後標到哪個階段；還沒標過是 -1
func last_phase() -> int:
	if slot < 0:
		return -1
	var best := -1
	var top := ring.row_seq[ring.next_tick % ring.cap]
	for k in AIRing.PHASES:
		if _phase_seq[_phase_at + k] > top:
			top = _phase_seq[_phase_at + k]
			best = k
	return best


## 遊戲宣告：這一格我是被直接搬過去的（傳送、重生、過場擺位、換場景），不是走過去的
func mark_discontinuity(reason: StringName) -> void:
	if _w:
		if jumped_tick < _w.frame:                 # 過場每格都搬：只記第一筆
			record_event(&"discontinuity", {"reason": reason})
			_w.note_placed(self, reason)
		jumped_tick = _w.frame + 1


## 把整數列舉換成名字（enum_names 有登記的話）
func named(field: StringName, v: Variant) -> Variant:
	return _pure(field, v)


func target() -> Node:
	return get_parent()


## 被觀察的對象現在算不算「在場」：還在樹裡、物理有在跑、active／alive 沒被關掉
func is_live() -> bool:
	var t := target()
	if t == null or not t.is_inside_tree() or not t.is_physics_processing():
		return false
	if has_active:
		var a: Variant = t.get(&"active")
		if a is bool and not a:
			return false
	if has_alive:
		var al: Variant = t.get(&"alive")
		if al is bool and not al:
			return false
	return true


## 讀出要記的欄位，只回傳純值（數字、字串、布林、向量）。另外附上意圖和 observe() 的值。
func read_state() -> Dictionary:
	var out := {}
	var t := target()
	if t == null:
		return out
	for k in _n_fields:
		var f := _field_names[k]
		out[String(f)] = _pure(f, t.get(f))
	out["intent"] = INTENT_NAMES[intent()]
	for k: String in _observed:
		out["obs." + k] = _observed[k]
	return out


## 要記的欄位名字，順序就是環形緩衝裡的欄位順序；observe() 的新名字接在後面
func column_names() -> Array[StringName]:
	return _field_names


func column_value(k: int, t: Node) -> Variant:
	if k < _n_fields:
		return t.get(_field_names[k])
	return _observed.get(String(_field_names[k]).substr(4))


# ---------------------------------------------------------------- 給遊戲用的三個 API

## 遊戲的高層規則說「這一刻它應不應該在移動」。要持續回報（每格或每次決策）：
## 超過 intent_ttl 秒沒回報就變 UNKNOWN，不會被當成卡住。
## goal（規格裡叫 target）：它要去的地方（追的對象等），只記進證據；reason：為什麼（例如 &"chase"）。
func expect_motion(expected: bool, goal: Node = null, reason: StringName = &"") -> void:
	var now: float = _w.game_time if _w else 0.0
	var want := Intent.EXPECTED if expected else Intent.NOT_EXPECTED
	if want == Intent.EXPECTED and intent() != Intent.EXPECTED:
		_intent_since = now
		_motion_reported = false
	_intent = want
	_intent_at = now
	_intent_target = goal
	_intent_reason = reason


## 回報一個遊戲自己的觀測值（例如 &"path_len"、&"door"）；會記進狀態時間軸，一變就記。
func observe(key: StringName, value: Variant) -> void:
	if not _observed.has(String(key)):
		_field_names.append(StringName("obs." + String(key)))
		has_observed = true
	_observed[String(key)] = AIProbe.pure(value)


## 當下回報一個事件（死亡、刪除前、受傷、切換狀態）。不等下一次取樣。
func record_event(event_name: StringName, data: Dictionary = {}) -> void:
	var w := _watch()
	if w:
		w.record_event(self, event_name, data)


## 舊名字，等同 record_event
func mark_event(event_name: StringName, data := {}) -> void:
	record_event(event_name, data)


## 目前的意圖；回報過期就是 UNKNOWN
func intent() -> Intent:
	if _intent == Intent.UNKNOWN:
		return Intent.UNKNOWN
	var w := _watch()
	var ttl: float = w.config.intent_ttl if w and w.config else 0.5
	var now: float = w.game_time if w else 0.0
	if now - _intent_at > ttl:
		return Intent.UNKNOWN
	return _intent


## 證據用：意圖的細節
func intent_info() -> Dictionary:
	var g := ""
	if is_instance_valid(_intent_target):
		g = AIProbe.stable_id(_intent_target)
		var gp: Variant = _intent_target.get(&"global_position")
		if gp is Vector3:
			g += " @ (%.2f, %.2f, %.2f)" % [gp.x, gp.y, gp.z]
		elif gp is Vector2:
			g += " @ (%.1f, %.1f)" % [gp.x, gp.y]
	return {"intent": INTENT_NAMES[intent()], "reason": String(_intent_reason), "goal": g,
		"since": _intent_since, "reported_at": _intent_at}


func clear_intent() -> void:
	_intent = Intent.UNKNOWN
	_intent_at = -1.0e9
	_intent_since = -1.0e9
	_intent_target = null
	_intent_reason = &""
	_motion_reported = false


func _pure(field: StringName, v: Variant) -> Variant:
	if typeof(v) == TYPE_INT and enum_names.has(String(field)):
		var names: PackedStringArray = enum_names[String(field)]
		if v >= 0 and v < names.size():
			return names[v]
	return AIProbe.pure(v)


## 跨執行穩定的 ID：有探針用短碼；有取名字的用名字；自動取名的（@Class@123，每次執行會變）用類別和位置
static func stable_id(n: Node) -> String:
	var p := n.get_node_or_null(^"AIProbe") as AIProbe
	if p:
		return p.code
	if not String(n.name).begins_with("@"):
		return String(n.name)
	if n is Node3D and n.is_inside_tree():
		var at := (n as Node3D).global_position
		return "%s@(%.2f, %.2f, %.2f)" % [kind(n), at.x, at.y, at.z]
	if n is Node2D and n.is_inside_tree():
		var at := (n as Node2D).global_position
		return "%s@(%.1f, %.1f)" % [kind(n), at.x, at.y]
	return kind(n)


## 腳本的 class_name，沒有就用引擎類別
static func kind(n: Node) -> String:
	var s := n.get_script() as Script
	if s and s.get_global_name() != &"":
		return String(s.get_global_name())
	return n.get_class()


## 把任何值轉成純值，避免緩衝裡存到節點或陣列的參考
static func pure(v: Variant) -> Variant:
	match typeof(v):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR2I, TYPE_VECTOR3I, TYPE_COLOR:
			return v
		TYPE_STRING_NAME:
			return String(v)
		TYPE_OBJECT:
			if v == null or not is_instance_valid(v):
				return ""
			if v is Node:
				return AIProbe.stable_id(v as Node)
			return (v as Object).get_class()
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
				TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, \
				TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY:
			return "Array(%d)" % v.size()
		TYPE_DICTIONARY:
			return "Dict(%d)" % (v as Dictionary).size()
	return str(v)


func _watch() -> Node:
	return _w
