# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends Node
## AIWatch：AI 觀測器的集中收集器（自動載入，名字 AIWatch）。
## - 所有遊戲邏輯跑完之後才集中取樣（process_physics_priority 設得很大；被觀測的節點優先度比它高會警告）。
## - 記憶體裡預先配好的環形緩衝（ai_ring.gd），約 10 秒；位置、速度每格記，狀態欄位重要物件每格、一般物件每秒
##   normal_hz 次；只存純值；物件被刪掉資料也還在。
## - 每格另外存一個 8 位元組的世界摘要，從開始留到結束（找「從哪一格開始不一樣」）。
## - 平時不寫檔；規則觸發（report）後再收最多 2 秒才寫證據檔（格式 v0.3，見 build_evidence）；
##   AI 要求（save_evidence）時立刻寫。
## - 正式版（非 debug build）整個停掉。
##
## 常用：
##   AIWatch.query("#B1", 2.0)        最近 2 秒（遊戲時間）的紀錄
##   AIWatch.save_evidence("卡牆")    把緩衝寫成證據檔，回傳路徑
##   AIWatch.anomaly.connect(func(e): print(e.msg))
##   AIWatch.reset()                   每個測試開始時：格數歸零、清緩衝

signal anomaly(event: Dictionary)
signal evidence_saved(path: String)

const CONFIG_SETTING := "ai_watch/config"
const DEFAULT_CONFIG := "res://ai_watch_config.tres"
const PRIORITY_LAST := 1 << 30
const MAX_ENTITIES := 4096             ## entity_table 最多留幾筆
const MAX_ANOMALIES := 256
const EVENT_CAP := 128
const LOOK_PER_TICK := 8                      ## 一格最多看幾個物件的周圍
const SCHEMA_VERSION := "0.3"                 ## 0.3 只加欄位：run.scope、violations.around、tracks 的 first_seen／last_placed
const DIGEST_ALGO := "md5-64/v1: i64 tick, i64 hash(persistent_id 排序), 依 persistent_id 排序的 (位置 f32x3, 速度 f32x3)；取 MD5 前 8 位元組"
const MOTION_EVERY := 6                ## 每幾格檢查一次「應該在動卻沒動」
## 事件發生時遊戲走到哪一步：這六個，加上 TICK_BEGIN（這一格還沒標任何階段）、FRAME_PROCESS（在畫面更新裡，不在物理 tick 裡）
const RULE_MOTION := &"EXPECTED_MOTION_NOT_OBSERVED"


var config: AIWatchConfig
var frame := 0                         ## 自己的格數，reset() 歸零（Godot 內建的物理格數不會歸零）
var game_time := 0.0                   ## 物理 delta 累加（跟著 Engine.time_scale）
var anomalies: Array[Dictionary] = []  ## 這次 reset 之後所有觸發過的異常
var evidence_written: Array[String] = []
var enabled := true
var order_warnings: Array[String] = [] ## 取樣順序有問題的節點（優先度比 AIWatch 高，會在它之前取樣）
var replay: AIReplay                   ## 錄製、重播、逐格、暫停（ai_replay.gd）
var capsule: AICapsule                 ## 失敗封存包、逐格軌跡（ai_capsule.gd）

var _rules: Object = null:
	set(v):
		_rules = v
		_excuse = Callable(v, &"contract_excuse") if v and v.has_method(&"contract_excuse") else Callable()
var _extra_rules: Dictionary = {}      ## 名字 → Callable(watch, delta)：執行期加的規則（add_rule）
var _probes: Array[AIProbe] = []
var ring: AIRing
var entity_table: Array[Dictionary] = []   ## 登記過的每個物件：編號、slot、永久 ID、短碼、欄位名、從哪格到哪格
var identity_conflicts: Array[String] = [] ## 永久 ID 重複（兩個活著的物件搶同一個）
var slots_exhausted := 0                   ## 因為沒有位子而沒被記錄的物件數
var digests := PackedInt64Array()          ## 第 k 個是第 k+1 格的世界摘要
var input_log: AIInputLog                  ## 最近 _cap 格控制器用到的輸入（證據用）
var _by_code: Dictionary = {}              ## code → entity 編號（最近一個用這個短碼的）
var _slot_owner := PackedInt32Array()      ## slot → entity 編號，0 是空的
var _slot_free := PackedInt32Array()       ## slot 從哪一格起可以再用
var _spawn_n: Dictionary = {}              ## "生成器/通道" → 序號
var _plain: Array[bool] = []               ## 型別 → 可不可以原樣放進緩衝（不行的先轉成純值）
var _dbuf := PackedVector3Array()
var _ids_hash := 0
var _ids_dirty := true
var _ctx := HashingContext.new()
var _poll: AIInputSource.Live              ## 遊戲沒有交 InputFrame 時，自己讀 InputMap（只給證據看）
var _fed := false                          ## 遊戲有交 InputFrame
var _cap := 300
var _events: Array = []
var _e_head := 0
var _e_count := 0
var _cooldown: Dictionary = {}         ## "規則|短碼" → 下次可以寫證據的遊戲時間
var _actions: Array[StringName] = []
var _event_seq := 0
var _viol_seq := 0
var _pending: Array = []               ## 等事後收集完才寫的證據 {reason, code, due, trigger}
var _jobs: Array[Dictionary] = []      ## 背景正在寫的證據：{task, snap, path, trigger}
## 證據在背景整理和寫檔，玩的時候才不會頓一下。沒有畫面的自動測試不怕頓、要當下就有檔案，所以直接寫完
var background_write := DisplayServer.get_name() != "headless"
var _wrote := false                    ## 快照用：這份寫成功了沒
var _normal_every := 4
var _look: Array = []                  ## 這一格取樣之後要看一次周圍的：[探針, 要填的 Dictionary]
var _skip: Array[RID] = []
var _engine_tick := -1                 ## 上次取樣時引擎的物理格數（判斷這一格取樣過了沒）


var contracts := AIContracts.new()
var _excuse := Callable()                  ## 遊戲說「這條現在不算」的理由：規則腳本的 contract_excuse(探針, 規則)；沒有這個函式就是空的


## 在 _enter_tree 就準備好：開場場景裡的探針也在 _enter_tree 登記，比這裡的 _ready 早
func _enter_tree() -> void:
	if ring:
		return
	if not OS.is_debug_build() or OS.get_cmdline_user_args().has("--no-aiwatch"):
		enabled = false
		return
	process_physics_priority = PRIORITY_LAST
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_load_config()
	var tps := Engine.physics_ticks_per_second
	_cap = maxi(int(config.buffer_seconds * tps), 30) + 30
	for v: Vector2i in [config.capsule_window] + config.capsule_windows.values():
		_cap = maxi(_cap, v.x + 1 + v.y + 1)       # 封存包要的前後範圍一定留得住
	contracts.setup(config.contracts)
	_normal_every = maxi(1, roundi(tps / maxf(config.normal_hz, 0.1)))
	_events.resize(EVENT_CAP)
	_plain.resize(TYPE_MAX)
	for ty: int in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR2I, TYPE_VECTOR3I, TYPE_COLOR]:
		_plain[ty] = true
	ring = AIRing.new(_cap, maxi(config.max_slots, 1), maxi(config.max_fields, 1))
	_slot_owner.resize(ring.slots)
	_slot_free.resize(ring.slots)
	_dbuf.resize(ring.slots * 2)
	input_log = AIInputLog.new(_cap, true)
	_pick_actions()
	_poll = AIInputSource.Live.new(_actions)
	replay = AIReplay.new()
	replay.name = "Replay"
	add_child(replay)
	capsule = AICapsule.new()
	capsule.name = "Capsule"
	add_child(capsule)


func _ready() -> void:
	if not enabled:                                # 要在這裡關：_enter_tree 裡關掉，Godot 進 _ready 前又會打開
		set_physics_process(false)
		set_process(false)
		set_process_input(false)
		return
	_ready_rules()


func _ready_rules() -> void:
	if config.rules_script != "" and ResourceLoader.exists(config.rules_script):
		var s: GDScript = load(config.rules_script)
		_rules = s.new()
		if _rules.has_method(&"setup"):
			_rules.call(&"setup", self)


func _load_config() -> void:
	var path := String(ProjectSettings.get_setting(CONFIG_SETTING, DEFAULT_CONFIG))
	if ResourceLoader.exists(path):
		config = load(path) as AIWatchConfig
	if config == null:
		config = AIWatchConfig.new()
	AIProbe.px_per_m = config.pixels_per_meter


func _pick_actions() -> void:
	_actions.clear()
	var list: Array = Array(config.watched_actions) if not config.watched_actions.is_empty() else InputMap.get_actions()
	for a in list:
		var n := StringName(a)
		if String(n).begins_with("ui_") or not InputMap.has_action(n):
			continue
		_actions.append(n)
		if _actions.size() >= 31:
			break


# ---------------------------------------------------------------- 登記

## AIProbe 進場時呼叫，回傳實際用的短碼（重複時加後綴並警告）
func register(p: AIProbe) -> String:
	if not enabled:
		return p.code
	var c := p.code if p.code != "" else "#" + String(p.target().name)
	var live_codes := {}
	for q in _probes:
		if is_instance_valid(q) and q != p:
			live_codes[q.code] = true
	if live_codes.has(c):
		var base := c
		var i := 2
		while live_codes.has("%s_%d" % [base, i]):
			i += 1
		c = "%s_%d" % [base, i]
		push_warning("AIWatch: 短碼 %s 重複，改用 %s" % [base, c])
	if not _probes.has(p):
		p.code = c
		_open_entity(p, c)
		_probes.append(p)
		_probes.sort_custom(func(a: AIProbe, b: AIProbe) -> bool: return _pid(a) < _pid(b))
		_ids_dirty = true
	_check_order(p, c)
	return c


## 動態生成的東西的永久 ID：生成器/通道/第幾個（各自數，不用全域序號）。換場景時由遊戲呼叫 reset_spawn_ids()。
## 有意義的名字（例如 &"slot_02"）優先：生成器/通道/名字。
func spawn_id(spawner: StringName, channel: StringName, semantic: StringName = &"") -> String:
	var key := "%s/%s" % [spawner, channel]
	if semantic != &"":
		return "%s/%s" % [key, semantic]
	var n := int(_spawn_n.get(key, 0)) + 1
	_spawn_n[key] = n
	return "%s/%04d" % [key, n]


func reset_spawn_ids() -> void:
	_spawn_n.clear()


func _pid(p: AIProbe) -> String:
	return String(entity_table[p.entity - 1].persistent_id) if p.entity > 0 else p.code


func _open_entity(p: AIProbe, c: String) -> void:
	var pid := p.watch_id if p.watch_id != "" else "code/" + c
	var used := {}
	for q in _probes:
		if is_instance_valid(q) and q.entity > 0:
			used[_pid(q)] = true
	if used.has(pid):
		identity_conflicts.append("%s（%s）第 %d 格" % [pid, c, frame])
		push_warning("AIWatch: 永久 ID 重複 %s（%s）" % [pid, c])
		var n := 2
		while used.has("%s~%d" % [pid, n]):
			n += 1
		pid = "%s~%d" % [pid, n]
	if entity_table.size() >= MAX_ENTITIES:
		p.entity = 0
		p.place(null, -1)
		slots_exhausted += 1
		return
	p.entity = entity_table.size() + 1
	var s := _take_slot(p.entity)
	p.place(ring if s >= 0 else null, s)
	entity_table.append({"entity": p.entity, "slot": p.slot, "persistent_id": pid, "code": c,
		"label": AIProbe.kind(p.target()), "important": p.important, "fields": p.column_names(),
		"enums": p.enum_names, "start_tick": frame, "end_tick": -1, "cleared": false, "first_seen": {}, "last_placed": {}})
	if p.flat:
		entity_table[-1]["dims"] = 2               # 只有 2D 物件有這個欄位：位置是 [x, y] 像素
	_by_code[c] = p.entity


func _take_slot(ent: int) -> int:
	var late := -1
	for k in ring.slots:
		if _slot_owner[k] == 0:
			if _slot_free[k] <= frame:
				_slot_owner[k] = ent
				return k
			late = k
	if late < 0:                                   # 都有人用：讓已經死掉、還留在場上的讓位
		for q in _probes:
			if is_instance_valid(q) and q.slot >= 0 and not q.is_live():
				late = q.slot
				_release_slot(q)
				break
	if late < 0:
		slots_exhausted += 1
		push_warning("AIWatch: 超過 %d 個物件，這個不記（max_slots）" % ring.slots)
		return -1
	_slot_owner[late] = ent
	return late


func _release_slot(p: AIProbe) -> void:
	if p.slot >= 0 and _slot_owner[p.slot] == p.entity:
		_slot_owner[p.slot] = 0
		_slot_free[p.slot] = frame + 2             # 這一格的資料還在，下一格才給別人
	p.place(null, -1)


## 被觀測的節點如果比 AIWatch 晚跑物理（優先度數字 >= 它），取樣會拿到上一格的值：只警告，不改遊戲的優先度
func _check_order(p: AIProbe, c: String) -> void:
	var t := p.target()
	if t == null or t.process_physics_priority < process_physics_priority:
		return
	var msg := "%s（%s）的 process_physics_priority %d >= AIWatch 的 %d，取樣會晚一格" % [c, t.name, t.process_physics_priority, process_physics_priority]
	if not order_warnings.has(msg):
		order_warnings.append(msg)
		push_warning("AIWatch: " + msg)


func unregister(p: AIProbe) -> void:
	if enabled and _probes.has(p):
		var t := p.target()
		var at: Variant = t.get(&"global_position") if t and t.is_inside_tree() else null
		record_event(p, &"exit_tree", {"pos": at} if at != null else {})   # 刪除前當下記一筆
	_probes.erase(p)
	_ids_dirty = true
	if p.entity > 0:
		entity_table[p.entity - 1].end_tick = frame
	_release_slot(p)


func probe(code: String) -> AIProbe:
	for p in _probes:
		if is_instance_valid(p) and p.code == code:
			return p
	return null


func probes() -> Array[AIProbe]:
	return _probes


## 遊戲真正開始的那一刻（開新局、讀檔）由遊戲呼叫：觀測器歸零，錄製／重播從這一格算起、固定種子
func mark_start(how: StringName, data := {}) -> void:
	if not enabled:
		return
	reset()
	if replay:
		replay.on_start(how, data)
	if capsule:
		capsule.on_start()


## 每個測試開始時呼叫：格數歸零、清空緩衝和異常（已登記的探針保留）
func reset() -> void:
	frame = 0
	game_time = 0.0
	anomalies.clear()
	evidence_written.clear()
	_cooldown.clear()
	_e_head = 0
	_e_count = 0
	_event_seq = 0
	_viol_seq = 0
	_pending.clear()
	_look.clear()
	AIProbe.seq = 0
	digests.resize(0)
	_engine_tick = -1
	ring.clear()
	ring.advance(0)
	input_log.clear()
	slots_exhausted = 0
	identity_conflicts.clear()
	# 已經離場的物件從名冊拿掉，還在的重新編號
	_slot_owner.fill(0)
	_slot_free.fill(0)
	entity_table.clear()
	_by_code.clear()
	var alive: Array[AIProbe] = []
	for p in _probes:
		if is_instance_valid(p):
			alive.append(p)
	_probes.clear()
	for p in alive:
		p.entity = 0
		p.last_pos = Vector3.INF
		p.first_sample = true
		_open_entity(p, p.code)
		_probes.append(p)
	_ids_dirty = true
	contracts.reset()
	for p in _probes:
		if is_instance_valid(p):
			p.jumped_tick = -1
			p.clear_intent()
	if _rules and _rules.has_method(&"reset"):
		_rules.call(&"reset")


# ---------------------------------------------------------------- 取樣

func _input(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		var r := (e as InputEventMouseMotion).relative
		_poll.feed_look(r.x, r.y)


## 控制器每個物理 tick 把用掉的 InputFrame 交過來（證據、錄製、封存都用這一份）
func record_input(f: AIInputFrame, actions: Array) -> void:
	if not enabled:
		return
	_fed = true
	input_log.actions = actions
	input_log.push(f)
	replay.record(f, actions)


## 上一次畫出來的位置：只給重要物件（插值後的位置只有畫畫面時才有意義）
func _process(_delta: float) -> void:
	for p in _probes:
		if is_instance_valid(p) and p.important and p.slot >= 0:
			var t := p.target() as Node3D
			if t and t.is_inside_tree():
				p.drawn_at = t.get_global_transform_interpolated().origin
				p.drawn = true


func _physics_process(delta: float) -> void:
	frame += 1
	ring.advance(frame)
	game_time += delta
	_engine_tick = Engine.get_physics_frames()
	if input_log.last_tick() != frame:             # 遊戲沒有交輸入
		var f := _poll.next(frame)
		if _fed:
			f.clear(frame)                         # 控制器這一格沒跑（換場景、載入中）：補一筆空的，格數才連續
		else:
			input_log.actions = _actions
		input_log.push(f)
		f.clear(frame)
		replay.record(f, [])
	var row := frame % _cap
	ring.row_tick[row] = frame
	ring.row_time[row] = game_time
	ring.row_render[row] = Engine.get_process_frames()
	if _ids_dirty:
		_ids_dirty = false
		_ids_hash = hash(_probes.map(func(q: AIProbe) -> String: return _pid(q)))
		_dbuf.resize(_probes.size() * 2)
	var n := _sample_all(row, delta)
	if digests.size() < config.input_max_ticks:
		digests.append(_digest(n))
	if _rules and _rules.has_method(&"tick"):
		_rules.call(&"tick", self, delta)
	contracts.tick(self, delta, _excuse)
	for rn: StringName in _extra_rules.keys():
		var cb: Callable = _extra_rules[rn]
		if cb.is_valid():
			cb.call(self, delta)
		else:
			_extra_rules.erase(rn)
	if not _look.is_empty():
		_look_around()
	if frame % 60 == 0:
		for p in _probes:
			if is_instance_valid(p):
				_check_order(p, p.code)
	if not _pending.is_empty():
		_write_due(false)
	if not _jobs.is_empty():
		_finish_jobs(false)


## 這一格的世界摘要（DIGEST_ALGO）。欄位、順序、編碼改了就要改版本。
func _digest(n: int) -> int:
	var head := PackedInt64Array([frame, _ids_hash])
	_ctx.start(HashingContext.HASH_MD5)
	_ctx.update(head.to_byte_array())
	if n > 0:
		_ctx.update(_dbuf.to_byte_array() if n == _dbuf.size() else _dbuf.slice(0, n).to_byte_array())
	return _ctx.finish().decode_s64(0)


## 這一格有沒有標過這個階段、標的值（沒標過是 0）。規則在取樣之後呼叫，所以是 frame 這一格
func phase_seen(p: AIProbe, phase: int) -> bool:
	return p.slot >= 0 and ring.phase_seq[(frame % _cap * ring.slots + p.slot) * AIRing.PHASES + phase] > ring.row_seq[frame % _cap]


func phase_value(p: AIProbe, phase: int) -> Vector3:
	return ring.phase_value[(frame % _cap * ring.slots + p.slot) * AIRing.PHASES + phase] if phase_seen(p, phase) else Vector3.ZERO


## 封存包要留失敗前後幾格
func capsule_window(rule: String) -> Vector2i:
	return config.capsule_windows.get(rule, config.capsule_window)


## 每個物件取一筆樣，寫進環形緩衝；回傳摘要用的 _dbuf 填了幾格（位置、速度各一）。
## 這裡每格每個物件都跑：陣列先拿到區域變數（同一份，不會複製），能不呼叫函式就不呼叫。
func _sample_all(row: int, delta: float) -> int:
	var r := ring
	var cell_tick := r.cell_tick
	var cell_seq := r.cell_seq
	var ents := r.entity
	var positions := r.positions
	var velocities := r.velocities
	var flags := r.flags
	var states := r.states
	var cols := r.cols
	var plain := _plain
	var sum := Vector3.ZERO
	var buf := _dbuf
	var base := row * r.slots
	var f := frame
	var every := _normal_every
	var seq := AIProbe.seq
	var phases := r.next_base
	var n := 0
	for p in _probes:
		var s := p.slot
		if s >= 0:
			p._phase_at = phases + s * AIRing.PHASES
		var t := p.body
		p.live = t != null and t.is_physics_processing() and not (p.has_active and t.get(&"active") == false) and not (p.has_alive and t.get(&"alive") == false)
		if t == null:                              # 名單裡的一定還在場景樹上：探針離場當下就登出（AIProbe._exit_tree）
			continue
		var at: Vector3
		var v: Vector3
		if p.flat:
			at = AIProbe.to_m((t as Node2D).global_position)
			v = _velocity_2d(p, t as Node2D, at, delta)
		else:
			at = p.node3d.global_position
			var body := p.char_body
			v = body.velocity if body else _velocity(p, p.node3d, at, delta)
		p.last_pos = at
		p.last_vel = v
		buf[n] = at
		buf[n + 1] = v
		n += 2
		sum += at + v
		if s < 0:
			continue
		seq += 1
		var c := base + s
		var want := p._intent
		var fl := 0 if want == AIProbe.Intent.UNKNOWN else int(p.intent()) * AIRing.ST_INTENT
		cell_tick[c] = f
		cell_seq[c] = seq
		ents[c] = p.entity
		positions[c] = at
		velocities[c] = v
		if p.drawn:
			p.drawn = false
			r.visuals[c] = p.drawn_at
			fl |= AIRing.ST_VISUAL
		if p.important or (f + s) % every == 0 or p.first_sample:
			if p.first_sample:
				_look.append([p, entity_table[p.entity - 1].first_seen])
			p.first_sample = false
			fl |= AIRing.ST_STATE
			var k := c * cols
			for key in p.columns:
				var x: Variant = t.get(key)
				states[k] = x if plain[typeof(x)] else AIProbe.pure(x)
				k += 1
			if p.has_observed:
				_read_observed(p, c * cols)
		flags[c] = fl
		if want == AIProbe.Intent.EXPECTED and (f + s) % MOTION_EVERY == 0:
			AIProbe.seq = seq
			_check_motion(p)
	AIProbe.seq = seq
	if not sum.is_finite():                            # 有人的數值壞掉（NaN／無限大會一路傳到總和）：這時才逐個找
		for p in _probes:
			if p.body and not (p.last_pos + p.last_vel).is_finite():
				report(p.code, &"nan", "位置或速度壞掉（NaN／無限大）", {"pos": p.shown(p.last_pos), "vel": p.shown(p.last_vel)})
	return n


## 不是 CharacterBody3D 的速度：剛體問引擎，其他用位置差算
func _velocity(p: AIProbe, t: Node3D, at: Vector3, delta: float) -> Vector3:
	if t is RigidBody3D:
		return (t as RigidBody3D).linear_velocity
	if p.last_pos != Vector3.INF and delta > 0.0:
		return (at - p.last_pos) / delta
	return Vector3.ZERO


func _velocity_2d(p: AIProbe, t: Node2D, at: Vector3, delta: float) -> Vector3:
	if t is CharacterBody2D:
		return AIProbe.to_m((t as CharacterBody2D).velocity)
	if t is RigidBody2D:
		return AIProbe.to_m((t as RigidBody2D).linear_velocity)
	return (at - p.last_pos) / delta if p.last_pos != Vector3.INF and delta > 0.0 else Vector3.ZERO


## observe() 回報的值接在一般欄位後面
func _read_observed(p: AIProbe, base: int) -> void:
	for k in range(p.columns.size(), mini(p.column_names().size(), ring.cols)):
		ring.states[base + k] = p.column_value(k, null)


## 「應該在動卻沒動」：意圖是 EXPECTED（遊戲的高層規則說的），寬限期過後，
## 最近 motion_window 秒的水平活動範圍（外框對角線）小於 motion_min_displacement。
## 同時算累積路程：路程也很小是「停住」，路程大是「原地抖」。只看水平。
func _check_motion(p: AIProbe) -> void:
	if p.intent() != AIProbe.Intent.EXPECTED:
		return
	var start := p._intent_since + config.motion_grace
	if game_time - start < config.motion_window:
		return
	var since := game_time - config.motion_window
	var lo := Vector2.INF
	var hi := -Vector2.INF
	var path := 0.0
	var prev := Vector2.INF
	var n := 0
	var every := 1 if p.important else _normal_every      # 一般物件隔幾格看一次就夠
	var tk := maxi(1, frame - _cap + 1)
	var lag := int(config.motion_window / maxf(get_physics_process_delta_time(), 0.0001)) + 2
	tk = maxi(tk, frame - lag)
	while tk <= frame:
		var row := tk % _cap
		var c := row * ring.slots + p.slot
		tk += every
		if ring.cell_tick[c] != tk - every or ring.entity[c] != p.entity or ring.row_time[row] < since:
			continue
		var w := ring.positions[c]
		var q := Vector2(w.x, w.z)
		lo = lo.min(q)
		hi = hi.max(q)
		if prev != Vector2.INF:
			path += prev.distance_to(q)
		prev = q
		n += 1
	if n < 2:
		return
	var extent := lo.distance_to(hi)
	if extent >= config.motion_min_displacement:
		p._motion_reported = false      # 又動起來了，下次卡住可以再報
		return
	if p._motion_reported:
		return
	p._motion_reported = true
	var info := p.intent_info()
	var kind := "停住" if path < config.motion_min_displacement * 2.0 else "原地抖"
	if p.flat:
		var px := AIProbe.px_per_m
		report(p.code, RULE_MOTION,
			"應該在動卻沒動（%s）：%.1f 秒內活動範圍 %.1f 像素、路程 %.1f 像素；意圖來源 %s，目標 %s" % [kind, config.motion_window, extent * px, path * px, info.reason, info.goal],
			{"expected": "活動範圍 >= %.1f 像素" % (config.motion_min_displacement * px), "extent_px": extent * px,
				"path_px": path * px, "pattern": kind, "window": config.motion_window,
				"reason": info.reason, "goal": info.goal, "intent_since": info.since})
		return
	report(p.code, RULE_MOTION,
		"應該在動卻沒動（%s）：%.1f 秒內水平範圍 %.2f 公尺、路程 %.2f 公尺；意圖來源 %s，目標 %s" % [kind, config.motion_window, extent, path, info.reason, info.goal],
		{"expected": "水平範圍 >= %.2f 公尺" % config.motion_min_displacement, "extent": extent,
			"path": path, "pattern": kind, "window": config.motion_window,
			"reason": info.reason, "goal": info.goal, "intent_since": info.since})


# ---------------------------------------------------------------- 周圍有什麼

## 物件被直接搬到新位置（AIProbe.mark_discontinuity 呼叫）：取樣後看一次周圍，只留最近一次
func note_placed(p: AIProbe, reason: StringName) -> void:
	if p.entity > 0:
		var d := {"reason": String(reason)}
		entity_table[p.entity - 1].last_placed = d
		_look.append([p, d])


## 只在三種時候看：第一次記錄到、被直接搬動、要寫證據的違規。平常每格不做。只查詢，不改物理。
func _look_around() -> void:
	var now := _look.slice(0, LOOK_PER_TICK)       # 一次出場很多個就分幾格看，不要卡住一格；結果裡的 f 是實際看的那一格
	_look = _look.slice(LOOK_PER_TICK)
	_skip = _watched_bodies()
	for it: Array in now:
		if is_instance_valid(it[0]):
			(it[1] as Dictionary).merge(around(it[0]), true)
	_skip = []


## 被觀測的物件自己：看周圍的時候不算
func _watched_bodies() -> Array[RID]:
	var out: Array[RID] = []
	for o in _probes:
		if o.body is CollisionObject3D or o.body is CollisionObject2D:
			out.append(o.body.call(&"get_rid"))
	return out


## 這一刻物件在哪、六個方向多遠有碰撞體、和重要物件之間隔著什麼。只有事實：
##   near_m：方向 → [公尺, 碰到誰]；surround_range 內沒碰到是 null。軸是世界座標
##   inside：看出去的那一點就在誰裡面（沒有就是空字串）
##   others：最近的幾個重要物件：{"code", "pos", "distance_m", "between"}，between 是中間第一個碰撞體，沒有就是空字串
## 2D 物件是 near_px、distance_px，方向是 +x -x +y（往下）-y（往上），從物件原點看出去
func around(p: AIProbe) -> Dictionary:
	if p.flat:
		return _around_2d(p)
	var t := p.node3d
	if t == null or not t.is_inside_tree():
		return {}
	var out := {"f": frame, "pos": _vec(t.global_position), "inside": "", "near_m": {}, "others": []}
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = config.surround_mask
	q.hit_from_inside = true
	q.exclude = _skip if not _skip.is_empty() else _watched_bodies()
	var space := t.get_world_3d().direct_space_state
	var up := Vector3.UP * config.surround_height
	q.from = t.global_position + up
	for d: Array in [["+x", Vector3.RIGHT], ["-x", Vector3.LEFT], ["+z", Vector3.BACK], ["-z", Vector3.FORWARD], ["up", Vector3.UP], ["down", Vector3.DOWN]]:
		q.to = q.from + d[1] * (config.surround_range + config.surround_height)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			out.near_m[d[0]] = null
			continue
		if (hit.normal as Vector3) == Vector3.ZERO:      # 起點就在裡面
			out.inside = AIProbe.stable_id(hit.collider)
		var m := q.from.distance_to(hit.position)
		if d[0] == "down":                               # 上、下從物件原點算
			m -= config.surround_height
		elif d[0] == "up":
			m += config.surround_height
		out.near_m[d[0]] = [snappedf(m, 0.01), AIProbe.stable_id(hit.collider)]
	var others: Array = []
	for o in _probes:
		if o != p and o.important and o.node3d and o.node3d.is_inside_tree() and o.node3d.get_world_3d() == t.get_world_3d():
			others.append(o)
	others.sort_custom(func(a: AIProbe, b: AIProbe) -> bool:
		return a.node3d.global_position.distance_squared_to(t.global_position) < b.node3d.global_position.distance_squared_to(t.global_position))
	for o: AIProbe in others.slice(0, 3):
		var at := o.node3d.global_position
		q.to = at + up
		var hit := space.intersect_ray(q)
		out.others.append({"code": o.code, "pos": _vec(at), "distance_m": snappedf(at.distance_to(t.global_position), 0.01),
			"between": "" if hit.is_empty() else AIProbe.stable_id(hit.collider)})
	return out


func _around_2d(p: AIProbe) -> Dictionary:
	var t := p.body as Node2D
	if t == null or not t.is_inside_tree():
		return {}
	var here := t.global_position
	var out := {"f": frame, "pos": [here.x, here.y], "inside": "", "near_px": {}, "others": []}
	var q := PhysicsRayQueryParameters2D.new()
	q.collision_mask = config.surround_mask
	q.hit_from_inside = true
	var others: Array = []
	for o in _probes:
		if o != p and o.important and o.flat and o.body.is_inside_tree() and (o.body as Node2D).get_world_2d() == t.get_world_2d():
			others.append(o)
	q.exclude = _skip if not _skip.is_empty() else _watched_bodies()
	q.from = here
	var space := t.get_world_2d().direct_space_state
	for d: Array in [["+x", Vector2.RIGHT], ["-x", Vector2.LEFT], ["+y", Vector2.DOWN], ["-y", Vector2.UP]]:
		q.to = here + d[1] * config.surround_range * config.pixels_per_meter
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			out.near_px[d[0]] = null
			continue
		if (hit.normal as Vector2) == Vector2.ZERO:
			out.inside = AIProbe.stable_id(hit.collider)
		out.near_px[d[0]] = [snappedf(here.distance_to(hit.position), 0.1), AIProbe.stable_id(hit.collider)]
	others.sort_custom(func(a: AIProbe, b: AIProbe) -> bool:
		return (a.body as Node2D).global_position.distance_squared_to(here) < (b.body as Node2D).global_position.distance_squared_to(here))
	for o: AIProbe in others.slice(0, 3):
		var at := (o.body as Node2D).global_position
		q.to = at
		var hit := space.intersect_ray(q)
		out.others.append({"code": o.code, "pos": [at.x, at.y], "distance_px": snappedf(at.distance_to(here), 0.1),
			"between": "" if hit.is_empty() else AIProbe.stable_id(hit.collider)})
	return out


# ---------------------------------------------------------------- 事件與異常

## 這一刻的時間戳。遊戲邏輯比 AIWatch 先跑，所以取樣前發生的事件算在「正要取樣的這一格」，
## 不然會比同一格的位置早一格。f 和 physics_tick 相同（都從 mark_start 起算），f 是舊名字。
## phase：遊戲這時走到哪一步（who 最後標的階段）；sample_sequence：同一格裡的先後。
func _stamp(who: AIProbe = null) -> Dictionary:
	var n := frame
	var t := game_time
	var phase := "FRAME_PROCESS"
	AIProbe.seq += 1
	if Engine.is_in_physics_frame():
		phase = "GAMEPLAY_TICK_END"
		if Engine.get_physics_frames() != _engine_tick:
			n += 1
			t += get_physics_process_delta_time()
			phase = "TICK_BEGIN"
			var k := who.last_phase() if who else -1
			if k >= 0:
				phase = AIProbe.Phase.keys()[k]
	return {"f": n, "t": t, "physics_tick": n, "render_frame": Engine.get_process_frames(), "phase": phase, "sample_sequence": AIProbe.seq}


func record_event(p: AIProbe, event_name: StringName, data := {}) -> void:
	if not enabled:
		return
	var e := _stamp(p)
	e.merge({"code": p.code, "event": String(event_name), "data": _pure_dict(data), "state": p.read_state()})
	_push_event(e)


func _push_event(e: Dictionary) -> void:
	_event_seq += 1
	e["id"] = "e%d" % _event_seq
	_events[_e_head] = e
	_e_head = (_e_head + 1) % EVENT_CAP
	_e_count = mini(_e_count + 1, EVENT_CAP)


## 規則發現異常時呼叫：記成一筆違規、發 anomaly 訊號；冷卻時間過了就排一份證據檔，
## 再收 post_capture_seconds 秒（之後的畫面也進證據）才寫。
## data 裡的 "expected"、"actual" 會放進違規紀錄的預期值、實際值；其餘當實際值的細節。
func report(code: String, rule: StringName, msg: String, data := {}) -> Dictionary:
	_viol_seq += 1
	var pd := _pure_dict(data)
	var actual: Variant = pd.get("actual", null)
	if actual == null:
		actual = pd.duplicate()
		actual.erase("expected")
		actual.erase("severity")
	var refs: Array = []
	for ev in recent_events(2.0):
		if ev.get("code", "") == code and ev.has("event"):
			refs.append(ev.id)
	var stamp := _stamp(probe(code))
	var e := stamp.duplicate()
	e.merge({
		"id": "v%d" % _viol_seq, "code": code, "rule": String(rule),
		"severity": pd.get("severity", config.severities.get(String(rule), "WARNING")),
		"msg": "第 %d 格 %s %s" % [stamp.f, code, msg], "data": pd,
		"expected": pd.get("expected", ""), "actual": actual, "event_ids": refs, "evidence": "", "around": {},
	})
	if anomalies.size() < MAX_ANOMALIES:
		anomalies.append(e)
	stamp.merge({"code": code, "rule": e.rule, "violation": e.id, "msg": e.msg})
	_push_event(stamp)
	push_warning("AIWatch: " + e.msg)
	anomaly.emit(e)
	var key := "%s|%s" % [rule, code]
	if game_time >= float(_cooldown.get(key, -1.0)) and evidence_written.size() + _pending.size() < config.max_evidence_per_run:
		_cooldown[key] = game_time + config.evidence_cooldown
		var who := probe(code)
		if who:
			_look.push_front([who, e.around])      # 違規的先看
		_pending.append({"reason": String(rule), "code": code, "due": game_time + config.post_capture_seconds, "trigger": e})
	return e


## 把排著的證據檔寫出來。all = true：不等事後收集（程式要結束時）
func _write_due(all: bool) -> void:
	var k := 0
	while k < _pending.size():
		var pe: Dictionary = _pending[k]
		if all or game_time >= float(pe.due):
			_pending.remove_at(k)
			if background_write and not all:
				_start_job(String(pe.reason), String(pe.code), pe.trigger)
			else:
				(pe.trigger as Dictionary)["evidence"] = _write_evidence(String(pe.reason), String(pe.code), pe.trigger)
		else:
			k += 1


## 程式結束前呼叫（關視窗會自己呼叫；用 get_tree().quit() 結束的要自己呼叫）：還在事後收集的證據立刻寫出
func flush() -> void:
	while not _look.is_empty():
		_look_around()
	if enabled:
		_finish_jobs(true)
		_write_due(true)
		capsule.flush()


func _exit_tree() -> void:
	_finish_jobs(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		flush()


# ---------------------------------------------------------------- 查詢與證據

## 某個物件最近 seconds 秒（遊戲時間）的紀錄。seconds <= 0 表示整個緩衝。
## ---- 給 AI 的查詢（參數、回傳都是純資料，之後包成 MCP 工具）----

## 執行期加一條規則：cb(watch, delta) 每個物理格在所有取樣之後呼叫，發現問題就 watch.report(...)。
## 同名的會取代。規則名稱只描述觀察到的事實（例如 EXPECTED_MOTION_NOT_OBSERVED），不寫原因。
func add_rule(rule_name: StringName, cb: Callable) -> void:
	_extra_rules[rule_name] = cb


func remove_rule(rule_name: StringName) -> void:
	_extra_rules.erase(rule_name)


func rule_names() -> Array:
	var out: Array = _extra_rules.keys().map(func(k: StringName) -> String: return String(k))
	if _rules:
		out.append("script:" + String(config.rules_script))
	return out


## 某物件在某一格（或之前最近一次取樣）的位置、速度和狀態欄位；緩衝裡沒有就回傳 {}
func state_at(code: String, at_frame: int) -> Dictionary:
	var ent := _entity_of(code)
	if ent.is_empty():
		return {}
	var cells := ring.cells_of(ent.entity, ent.slot, 0, mini(at_frame, frame))
	if cells.is_empty() or at_frame <= frame - _cap:
		return {}
	var c := cells[-1]
	var st := {}
	for d: Dictionary in _states_of(ring, ent, cells):
		st = d
	var row := c / ring.slots
	return {"code": code, "f": ring.row_tick[row], "t": ring.row_time[row], "pos": _vec(ring.positions[c], ent.has("dims")),
		"vel": _vec(ring.velocities[c], ent.has("dims")), "state": st}


func _entity_of(code: String) -> Dictionary:
	var e: int = _by_code.get(code, 0)
	return entity_table[e - 1] if e > 0 else {}


## 一個 cell 的狀態欄位還原成名字和值
func _decode(r: AIRing, ent: Dictionary, c: int) -> Dictionary:
	var out := {}
	var names: Array = ent.fields
	var enums: Dictionary = ent.enums
	for k in mini(names.size(), r.cols):
		var v: Variant = r.states[c * r.cols + k]
		if v is StringName:
			v = String(v)
		var nm := String(names[k])
		if v is int and enums.has(nm) and v >= 0 and v < enums[nm].size():
			v = enums[nm][v]
		out[nm] = v
	out["intent"] = AIProbe.INTENT_NAMES[(r.flags[c] / AIRing.ST_INTENT) & 3]
	return out


## 狀態時間軸：欄位一變就一筆，沒變也至少每 1/state_hz 秒一筆
func _states_of(r: AIRing, ent: Dictionary, cells: PackedInt32Array) -> Array:
	var out: Array = []
	var last := {}
	var last_t := -1.0e9
	var gap := 1.0 / maxf(config.state_hz, 0.1) - 0.0001
	for c in cells:
		if not r.flags[c] & AIRing.ST_STATE:
			continue
		var row := c / r.slots
		var d := _decode(r, ent, c)
		if d == last and r.row_time[row] - last_t < gap:
			continue
		last = d
		last_t = r.row_time[row]
		var s: Dictionary = _jsonable(d)
		s.merge({"f": r.row_tick[row], "t": last_t, "phase": "GAMEPLAY_TICK_END", "sample_sequence": r.cell_seq[c]})
		out.append(s)
	return out


## 一個 cell 裡標過的階段 → {階段名: {"seq", "value"}}
func _phases_at(r: AIRing, c: int, flat := false) -> Dictionary:
	var out := {}
	var began := r.row_seq[c / r.slots]
	for k in AIRing.PHASES:
		var i := c * AIRing.PHASES + k
		if r.phase_seq[i] > began:
			out[AIProbe.Phase.keys()[k]] = {"seq": r.phase_seq[i], "value": _vec(r.phase_value[i], flat)}
	return out


## 某段格數內和某物件有關的事件（code 空字串＝全部；包含違規）
func events_between(code: String, from_frame: int, to_frame: int) -> Array:
	var out: Array = []
	for e in recent_events(0.0):
		var f := int(e.get("f", 0))
		if f >= from_frame and f <= to_frame and (code == "" or e.get("code", "") == code):
			out.append(e)
	return out


## 這次 reset 之後的違規（可用規則名、物件短碼過濾）
func violations(rule := "", code := "") -> Array:
	var out: Array = []
	for v in anomalies:
		if (rule == "" or v.rule == rule) and (code == "" or v.code == code):
			out.append(_jsonable(v))
	return out


func query(code: String, seconds := 2.0) -> Dictionary:
	return _query(ring, code, seconds)


func _query(r: AIRing, code: String, seconds: float) -> Dictionary:
	var ent := _entity_of(code)
	if ent.is_empty():
		return {}
	var flat: bool = ent.has("dims")
	var since := game_time - seconds if seconds > 0.0 else -1.0e9
	var cells := PackedInt32Array()
	for c in r.cells_of(ent.entity, ent.slot, 0, frame):
		if r.row_time[c / r.slots] >= since:
			cells.append(c)
	var fr: Array = []
	var rf: Array = []
	var sq: Array = []
	var ps: Array = []
	var vs: Array = []
	var vis: Array = []
	var ph: Array = []
	for c in cells:
		var row := c / r.slots
		fr.append(r.row_tick[row])
		rf.append(r.row_render[row])
		sq.append(r.cell_seq[c])
		ps.append(_vec(r.positions[c], flat))
		vs.append(_vec(r.velocities[c], flat))
		vis.append(_vec(r.visuals[c]) if r.flags[c] & AIRing.ST_VISUAL else null)
		ph.append(_phases_at(r, c, flat))
	var st := _states_of(r, ent, cells)
	var ev: Array = []
	for e in recent_events(seconds):
		if e.get("code", "") == code:
			ev.append(e)
			if e.has("state"):                     # 事件當下的狀態也放進時間軸
				var s: Dictionary = (e.state as Dictionary).duplicate()
				s.merge({"f": e.f, "t": e.t, "phase": e.phase, "sample_sequence": e.sample_sequence, "event": e.event})
				st.append(s)
	st.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.sample_sequence < b.sample_sequence)
	var out := {
		"code": code, "persistent_id": ent.persistent_id, "entity": ent.entity, "label": ent.label, "ended_frame": ent.end_tick,
		"first_seen": ent.first_seen, "last_placed": ent.last_placed,   # 第一次記錄到、最近一次被直接搬動時的周圍（不受緩衝長度限制）
		"phase": "GAMEPLAY_TICK_END", "position_source": "simulation",   # pos 每一筆都是這個階段的模擬位置
		"frames": fr, "physics_tick": fr, "render_frame": rf, "sample_sequence": sq, "pos": ps, "vel": vs,
		"visual_pos": vis,                         # 這一格之前最後一次畫出來的位置；null＝沒有新的畫面或不是重要物件
		"phases": ph, "states": st, "events": ev,
	}
	if flat:
		out["dims"] = 2                            # pos、vel、phases 是 [x, y]，單位像素（y 往下）
	return out


func recent_events(seconds := 0.0) -> Array:
	var since := game_time - seconds if seconds > 0.0 else -1.0e9
	var out: Array = []
	for k in _e_count:
		var e: Dictionary = _events[(_e_head - _e_count + k + EVENT_CAP) % EVENT_CAP]
		if float(e.get("t", 0.0)) >= since:
			out.append(_jsonable(e))
	return out


## 輸入時間軸：每格控制器用到的動作、移動、視角轉動（沒有輸入的格不列）
func input_timeline() -> Dictionary:
	var rows: Array = []
	var f := AIInputFrame.new()
	for k in input_log.size():
		input_log.read(k, f)
		if f.held == 0 and f.look_x == 0.0 and f.look_y == 0.0 and f.seq.is_empty() and f.move == Vector2.ZERO:
			continue
		rows.append({"f": f.tick, "held": input_log.names(f.held), "move": [f.move.x, f.move.y], "look": [f.look_x, f.look_y], "seq": f.seq})
	return {"phase": "INPUT_CONSUMED", "actions": input_log.actions.map(func(a: Variant) -> String: return String(a)), "rows": rows}


## AI 要求時：把整個緩衝立刻寫成一份證據檔，回傳檔案路徑；寫不了回傳 ""
func save_evidence(reason: String, focus_code := "") -> String:
	if not enabled:
		return ""
	return _write_evidence(reason, focus_code, {})


## 證據格式 v0.3：
##   schema_version、run、observations、events、violations 是原始證據，寫入後不再改；
##   hypotheses、resolution、verification 留空，給 AI 之後用 tools/evidence.py 填（它會檢查原始區沒被動過）。
func build_evidence(reason: String, focus_code: String, trigger: Dictionary, focus_only := false) -> Dictionary:
	var doc := _evidence_head(reason, focus_code, trigger)
	doc.observations.tracks = _evidence_tracks(ring.freeze(), focus_code, int(trigger.get("f", frame)), float(trigger.get("t", game_time)), focus_only)
	return doc


## 除了軌跡以外的部分：要讀遊戲現況，只能在主執行緒做
func _evidence_head(reason: String, focus_code: String, trigger: Dictionary) -> Dictionary:
	var events: Array = []
	for e in recent_events(0.0):
		if e.has("event"):
			events.append(e)
	var violations: Array = []
	var oldest_f := frame - _cap
	for v in anomalies:
		if int(v.f) >= oldest_f:
			var vd: Dictionary = _jsonable(v)
			vd.erase("evidence")
			violations.append(vd)
	return {
		"schema_version": SCHEMA_VERSION,
		"run": build_run(trigger, reason, focus_code),
		"observations": {
			"context": _jsonable(_rules.call(&"context")) if _rules and _rules.has_method(&"context") else {},
			"input": input_timeline(), "tracks": {},
		},
		"events": events,
		"violations": violations,
		"hypotheses": [],
		"resolution": null,
		"verification": [],
	}


## 出事的物件給整個緩衝；其他物件只給附近、最近幾秒，檔案才不會太大
func _evidence_tracks(fz: AIRing, focus_code: String, trig_f: int, trig_t: float, focus_only: bool) -> Dictionary:
	var tracks := {}
	var center := Vector3.INF
	var fe := _entity_of(focus_code)
	if not fe.is_empty():                              # 用出事那一刻的位置找附近的人：寫檔時它可能已經掉遠了
		var fc := _cell_near(fz, fe, trig_f)
		if fc >= 0:
			center = fz.positions[fc]
	var back := config.evidence_other_seconds + maxf(game_time - trig_t, 0.0)
	for c: String in _by_code:
		if c == focus_code or focus_code == "":
			tracks[c] = _track_doc(fz, c, 0.0, c == focus_code)
			continue
		if focus_only:
			continue
		var en := _entity_of(c)
		var cell := _cell_near(fz, en, trig_f)
		if cell < 0 or not en.important and center != Vector3.INF and fz.positions[cell].distance_to(center) > config.evidence_radius:
			continue
		tracks[c] = _track_doc(fz, c, back, false)
	return tracks


## 某物件在那一格（或之前最近、都沒有就之後最早）的 cell；緩衝裡沒有就 -1
func _cell_near(r: AIRing, ent: Dictionary, tick: int) -> int:
	var cells := r.cells_of(ent.entity, ent.slot, 0, tick)
	if not cells.is_empty():
		return cells[-1]
	cells = r.cells_of(ent.entity, ent.slot, tick, frame)
	return cells[0] if not cells.is_empty() else -1


func persistent_id(p: AIProbe) -> String:
	return _pid(p)


func persistent_id_of(code: String) -> String:
	return String(_entity_of(code).get("persistent_id", code))


## 封存包用：整個緩衝攤平成一行一筆（only_code 不空就只留那個物件）。緩衝先複製再匯出。
##   observations：{"tick","seq","phase","entity",...}；GAMEPLAY_TICK_END 帶 sim／vel／visual／state，其他階段帶 value
func export_records(only_code := "", from := 0) -> Dictionary:
	var fz := ring.freeze()
	var obs: Array = []
	var ents: Array = []
	for e in entity_table:
		var d := e.duplicate()
		d.erase("cleared")
		d.fields = Array(e.fields).map(func(x: Variant) -> String: return String(x))
		d.enums = _jsonable(_enum_arrays(e.enums))
		ents.append(d)
		if only_code != "" and e.code != only_code:
			continue
		var cells := fz.cells_of(e.entity, e.slot, from, frame)
		var st := {}
		for s: Dictionary in _states_of(fz, e, cells):
			st[int(s.f)] = s
		for c in cells:
			var tk := fz.row_tick[c / fz.slots]
			var ph := _phases_at(fz, c, e.has("dims"))
			for k: String in ph:
				obs.append({"tick": tk, "seq": ph[k].seq, "phase": k, "entity": e.entity, "value": ph[k].value})
			var o := {"tick": tk, "seq": fz.cell_seq[c], "phase": "GAMEPLAY_TICK_END", "entity": e.entity,
				"t": fz.row_time[c / fz.slots], "render_frame": fz.row_render[c / fz.slots],
				"sim": _vec(fz.positions[c], e.has("dims")), "vel": _vec(fz.velocities[c], e.has("dims")),
				"visual": _vec(fz.visuals[c]) if fz.flags[c] & AIRing.ST_VISUAL else null}
			if st.has(tk):
				var s: Dictionary = st[tk]
				for k: String in ["f", "t", "phase", "sample_sequence"]:
					s.erase(k)
				o["state"] = s
			obs.append(o)
	obs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.seq < b.seq)
	var to_line := func(d: Dictionary) -> String: return JSON.stringify(d, "", false, true)
	var ev: Array = []
	for e in recent_events(0.0):
		if e.has("event"):
			ev.append(e)
	var doc := build_run({}, "capsule", only_code)
	return {
		"window": [maxi(maxi(1, from), frame - _cap + 1), frame],
		"event_ticks": [int(ev[0].f), int(ev[-1].f)] if not ev.is_empty() else null,
		"entities": {"identity_conflicts": Array(identity_conflicts), "slots_exhausted": slots_exhausted, "entities": ents},
		"observations": PackedStringArray(obs.map(to_line)), "events": PackedStringArray(ev.map(to_line)),
		"violations": anomalies.map(func(v: Dictionary) -> Dictionary: return _jsonable(v)),
		"digest": {"algorithm": DIGEST_ALGO, "first_tick": 1, "count": digests.size(),
			"truncated": digests.size() < frame, "hex": Array(digests).map(AICapsule.hex64)},
		"run": {"run": doc, "context": _jsonable(_rules.call(&"context")) if _rules and _rules.has_method(&"context") else {}},
	}


func _enum_arrays(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in d:
		out[k] = Array(d[k])
	return out


func build_run(trigger: Dictionary, reason: String, focus_code: String) -> Dictionary:
	var args := OS.get_cmdline_user_args()
	var scenario := ""
	for a in args:
		if a.begins_with("--"):
			scenario = a.trim_prefix("--")
			break
	var trig := {}
	if not trigger.is_empty():
		trig = {"violation": trigger.id, "rule": trigger.rule, "code": trigger.code, "f": trigger.f, "t": trigger.t,
			"post_capture_frames": frame - int(trigger.f)}
	return {
		"reason": reason, "focus": focus_code, "scenario": scenario, "args": Array(args),
		"seed": replay.seed_v if replay and replay.seed_v >= 0 else null,
		"physics_hz": Engine.physics_ticks_per_second, "fixed_fps": OS.get_cmdline_args().has("--fixed-fps"),
		"state": "captured" if not trigger.is_empty() else "manual",
		"trigger": trig, "frame": frame, "game_time": game_time, "scope": _scope(trigger),
		"buffer_frames": _cap, "normal_every": _normal_every,
		"created": Time.get_datetime_string_from_system(),
		"project": ProjectSettings.get_setting("application/config/name", ""),
		"version": ProjectSettings.get_setting("application/config/version", ""),
		"engine": Engine.get_version_info().get("string", ""),
		"order_warnings": Array(order_warnings),
		"slots_exhausted": slots_exhausted, "identity_conflicts": Array(identity_conflicts),
	}


## 這份紀錄涵蓋多少：一次執行、同一條規則在這次執行裡還在哪些地方出現過
func _scope(trigger: Dictionary) -> Dictionary:
	var same: Array = []
	var total := 0
	for v in anomalies:
		if not trigger.is_empty() and v.rule == trigger.rule:
			total += 1
			if same.size() < 8:
				same.append({"id": v.id, "code": v.code, "f": v.f, "pos": _jsonable(v.around.get("pos"))})
	return {"runs": 1, "same_rule_total": total, "same_rule_first": same,
		"not_covered": "只有這一次執行、這些位置。其他位置、方向、種子沒有記錄，不知道會不會發生"}


## 開始時的世界（規則腳本有 initial_state() 就用它的；封存包用）
func initial_state() -> Dictionary:
	var out := _stamp()
	var objs := {}
	for p in _probes:
		if is_instance_valid(p):
			var t := p.body
			if t and t.is_inside_tree():
				objs[p.code] = {"pos": _jsonable(t.get(&"global_position")), "state": _jsonable(p.read_state())}
	out["objects"] = objs
	if _rules and _rules.has_method(&"initial_state"):
		out["game"] = _jsonable(_rules.call(&"initial_state"))
	return out


func _write_evidence(reason: String, focus_code: String, trigger: Dictionary) -> String:
	var path := _evidence_path(reason, focus_code, trigger)
	if path == "" or not _store(path, build_evidence(reason, focus_code, trigger)):
		return ""
	evidence_written.append(path)
	evidence_saved.emit(path)
	return path


## 證據檔名；資料夾建不起來就回傳 ""
func _evidence_path(reason: String, focus_code: String, trigger: Dictionary) -> String:
	var dir := ProjectSettings.globalize_path(config.evidence_dir)
	if DirAccess.make_dir_recursive_absolute(dir) != OK and not DirAccess.dir_exists_absolute(dir):
		return ""
	var safe := reason.validate_filename().replace(" ", "_")
	if focus_code != "":
		safe += "_" + focus_code.trim_prefix("#").validate_filename()
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	var at_f := int(trigger.f) if not trigger.is_empty() else frame
	var path := "%s/%s_f%d_%s.json" % [dir, stamp, at_f, safe]
	var n := 2
	while FileAccess.file_exists(path) or _jobs.any(func(j: Dictionary) -> bool: return j.path == path):
		path = path.trim_suffix(".json").trim_suffix("_%d" % (n - 1)) + "_%d.json" % n
		n += 1
	return path


func _store(path: String, doc: Dictionary) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(doc, "\t", false, true))   # 全精度
	f.close()
	return true


# ---------------------------------------------------------------- 背景寫證據

## 主執行緒只複製這一刻的紀錄，整理軌跡、轉文字、寫檔交給背景。內容和 _write_evidence 一樣。
func _start_job(reason: String, focus_code: String, trigger: Dictionary) -> void:
	var path := _evidence_path(reason, focus_code, trigger)
	if path == "":
		return
	var snap := _snapshot()
	var task := WorkerThreadPool.add_task(snap._job.bind(path, _evidence_head(reason, focus_code, trigger), focus_code,
		int(trigger.get("f", frame)), float(trigger.get("t", game_time))), false, "AIWatch evidence")
	_jobs.append({"task": task, "snap": snap, "path": path, "trigger": trigger})


## 只給背景讀的一份複本：不進場景樹，查詢用的函式照用。之後主執行緒怎麼改都影響不到它。
func _snapshot() -> Node:
	var o: Node = (get_script() as GDScript).new()
	o.ring = ring.freeze()
	o.config = config
	o.frame = frame
	o.game_time = game_time
	o._cap = _cap
	o._by_code = _by_code.duplicate()
	o.entity_table = entity_table.duplicate()
	for e: int in _by_code.values():
		o.entity_table[e - 1] = entity_table[e - 1].duplicate(true)
	var ev := recent_events(0.0)
	o._e_count = ev.size()
	o._e_head = ev.size() % EVENT_CAP
	ev.resize(EVENT_CAP)
	o._events = ev
	return o


## 在背景跑（self 是快照）
func _job(path: String, doc: Dictionary, focus_code: String, trig_f: int, trig_t: float) -> void:
	doc.observations.tracks = _evidence_tracks(ring, focus_code, trig_f, trig_t, false)
	_wrote = _store(path, doc)


## 收背景寫完的；all：等全部寫完
func _finish_jobs(all: bool) -> void:
	var k := 0
	while k < _jobs.size():
		var j := _jobs[k]
		if not all and not WorkerThreadPool.is_task_completed(j.task):
			k += 1
			continue
		WorkerThreadPool.wait_for_task_completion(j.task)
		_jobs.remove_at(k)
		var ok: bool = j.snap._wrote
		(j.snap as Node).free()
		if ok:
			(j.trigger as Dictionary)["evidence"] = j.path
			evidence_written.append(j.path)
			evidence_saved.emit(j.path)


## 證據用的軌跡：和 query 一樣，但不重複放事件（事件在頂層 events）
func _track_doc(r: AIRing, code: String, seconds: float, phases: bool) -> Dictionary:
	var q := _query(r, code, seconds)
	q.erase("events")
	if not phases:
		q.erase("phases")
	return q


# ---------------------------------------------------------------- 純值

func _pure_dict(d: Dictionary) -> Dictionary:
	var out := {}
	for k in d:
		out[str(k)] = AIProbe.pure(d[k])
	return out


func _vec(v: Vector3, flat := false) -> Array:
	if flat:
		return [v.x * AIProbe.px_per_m, v.z * AIProbe.px_per_m]
	return [v.x, v.y, v.z]      # 原始資料不四捨五入，要好看在摘要裡做


func _jsonable(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			return v if is_finite(v) else str(v)
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return _vec(Vector3(v))
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [v.x, v.y]
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[str(k)] = _jsonable(v[k])
			return out
		TYPE_ARRAY:
			return (v as Array).map(_jsonable)
		TYPE_STRING_NAME:
			return String(v)
		TYPE_OBJECT:
			return AIProbe.pure(v)
	return v
