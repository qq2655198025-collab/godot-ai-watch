# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIReplay
extends Node
## 錄製、重播、逐格、暫停（AIWatch 開著時才有；正式版不會動）。
##
## 啟動參數（放在 Godot 參數的 -- 後面；不要加 --，避免被遊戲當成測試模式）：
##   seed=N        固定亂數種子（開始那一刻 seed(N)）。遊戲那邊看到 seed= 會改用固定時鐘。
##   rec / rec=路徑  錄製：從開始那一刻起，記下控制器每一格實際用到的輸入（InputFrame），結束時寫成 JSON。
##   play=路徑     重播：照檔案一格一格把 InputFrame 直接交給控制器。不模擬鍵盤滑鼠，也不看真實的鍵盤滑鼠。
##   inject=封存包  情境腳本照跑，但控制器的輸入改用失敗封存包裡的（封存包要完整才收）。
##   stop=N        重播到第 N 格停住（除錯暫停），發 stopped 訊號。
## 「開始那一刻」由遊戲呼叫 AIWatch.mark_start() 決定（例如開新遊戲、讀檔）。
## 要完全重現，Godot 要加 --fixed-fps 60。
##
## 視窗裡：F8 暫停／繼續，F9 暫停時走一格。程式裡：pause()、resume()、step(n)。

signal finished(frame: int, digest: String)   ## 重播到檔案的最後一格
signal stopped(frame: int, digest: String)    ## 到了 stop=N 那一格

const VERSION := 2                             ## 1 是事件格式（Input.parse_input_event），已經不能用
const TRACK_EVERY := 30                        ## 每這麼多格記一次重要物件在哪，重播時看從哪一格開始走樣
const TRACK_TOL_CM := 5                        ## 差這麼多公分以內算一樣
const SAVE_EVERY := 1800                       ## 錄製中每這麼多格先存一次（當掉也留得下）

var mode := ""                                 ## ""、"rec"、"play"、"inject"
var seed_v := -1
var path := ""
var stop_at := -1
var frame := 0                                 ## 開始後第幾格（暫停中不算），和 AIWatch.frame 一樣
var started := false
var start_info := {}                           ## 重播檔記的開始方式 {how, data}
var expected_digest := ""                      ## 錄製結束時的狀態摘要（重播到最後一格應該一樣）
var end_frame := -1
var load_error := ""
var debug_paused := false
var keep_inputs := false                       ## 只錄在記憶體（失敗封存包用，ai_capsule.gd）
var consumed: AIInputLog                       ## 這次執行控制器實際用掉的輸入（錄製、封存、重播時才有）
var source_log: AIInputLog                     ## 重播檔裡的輸入

var extra := {}                                ## 遊戲自己要記進錄製檔的東西（例如當時的手感數值）；重播時是檔案裡的那份
var diverged := {}                             ## 重播時第一個走樣的：{frame, code, cm, recorded, now}

var _track := {}                               ## 格數 → {短碼: [公分...]}（只有 important 的）
var _next_us := 0
var _recorded_sha := ""                        ## 錄製當下算的輸入雜湊（不是從檔案讀回來再算的）
var _step := 0
var _was_paused := false
var _deterministic := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = (1 << 30) + 2          # AIWatch、AICapsule 都記完這一格，才數格、暫停
	for a in OS.get_cmdline_user_args():
		if a.begins_with("seed="):
			seed_v = int(a.trim_prefix("seed="))
			_deterministic = true
		elif a == "rec" or a.begins_with("rec="):
			mode = "rec"
			path = a.trim_prefix("rec=") if a.begins_with("rec=") else ""
		elif a.begins_with("play="):
			mode = "play"
			path = a.trim_prefix("play=")
		elif a.begins_with("inject="):
			mode = "inject"
			path = a.trim_prefix("inject=")
		elif a.begins_with("stop="):
			stop_at = int(a.trim_prefix("stop="))
	if mode == "rec" and path == "":
		path = "user://ai_replays/rec_%s.json" % Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	if mode == "rec" and seed_v < 0:
		seed_v = randi() % 1000000
	var cfg: AIWatchConfig = get_parent().config
	var most := mini(cfg.input_max_ticks, int(cfg.input_max_mb * 1024 * 1024 / AIInputLog.BYTES_PER_TICK))
	consumed = AIInputLog.new(most, false)
	if mode == "play":
		_load(path)
	elif mode == "inject":
		_load_capsule(path)
	if seed_v >= 0:
		seed(seed_v)          # 載入場景時就會用亂數（計時器、相位），只在開局那一刻才設種子太晚


## 控制器該用重播的輸入嗎？要就給一個來源，不用就回傳 null（用自己的 Live）
func make_source() -> AIInputSource:
	if (mode == "play" or mode == "inject") and load_error == "" and source_log:
		return AIInputSource.Replay.new(source_log)
	return null


## AIWatch.record_input 呼叫：這一格控制器用掉的
func record(f: AIInputFrame, actions: Array) -> void:
	if started and (mode != "" or keep_inputs):
		if not actions.is_empty():
			consumed.actions = actions
		consumed.push(f)


## 遊戲開始的那一刻（AIWatch.mark_start 呼叫）：格數歸零、固定種子
func on_start(how: StringName, data: Dictionary) -> void:
	frame = 0
	consumed.clear()
	if mode != "play":
		_track.clear()
	extra.erase("changed_while_recording")
	started = true
	if seed_v >= 0:
		seed(seed_v)
	if mode != "play":
		start_info = {"how": String(how), "data": data}
		_save()


# ---------------------------------------------------------------- 錄製

func _input(e: InputEvent) -> void:
	if e is InputEventKey and (e as InputEventKey).pressed and not (e as InputEventKey).echo:
		var k := (e as InputEventKey).physical_keycode
		if k == KEY_F8:
			if debug_paused:
				resume()
			else:
				pause()
			get_viewport().set_input_as_handled()
			return
		if k == KEY_F9 and debug_paused:
			step(1)
			get_viewport().set_input_as_handled()
			return


# ---------------------------------------------------------------- 每格

func _physics_process(_delta: float) -> void:
	if not started or get_tree().paused:              # 暫停中（遊戲的選單、除錯暫停）不算格數
		return
	if debug_paused:
		if _step <= 0:
			return
		_step -= 1
		if _step == 0:
			get_tree().paused = true
	frame += 1
	if mode != "" and frame % TRACK_EVERY == 0:
		_check_track()
	if mode == "rec" and frame % SAVE_EVERY == 0:
		_save()
	if mode != "play":
		return
	if stop_at >= 0 and frame == stop_at:
		pause()
		stopped.emit(frame, state_digest())
	if end_frame >= 0 and frame == end_frame:
		var d := state_digest()
		print("REPLAY_END frame=%d digest=%s expected=%s" % [frame, d, expected_digest])
		var r := AIInputLog.compare(source_log, consumed)
		r.merge({"missing": consumed.missing, "duplicate": consumed.duplicate, "same_as_recorded": inputs_sha() == _recorded_sha})
		print("REPLAY_INPUT ", JSON.stringify(r))
		print("REPLAY_STATE ", " ".join(state_parts()))
		finished.emit(frame, d)


## --fixed-fps 60 每畫一個畫面就走一格，只靠垂直同步擋著：螢幕是 144 Hz 時遊戲會快 2.4 倍。
## 給人玩、給人看的時候自己等到 1/60 秒
func _process(_delta: float) -> void:
	if not (mode == "rec" or mode == "play") or DisplayServer.get_name() == "headless" or not OS.get_cmdline_args().has("--fixed-fps"):
		return
	var now := Time.get_ticks_usec()
	if _next_us > now:
		OS.delay_usec(_next_us - now)
	_next_us = maxi(_next_us, now - 50000) + 16667


## 錄的時候記下重要物件在哪；重播時比，只報第一個走樣的
func _check_track() -> void:
	var at := {}
	for p: AIProbe in get_parent().probes():
		if p.important and p.body and p.body.is_inside_tree():
			var g: Variant = p.body.get(&"global_position")
			at[p.code] = [roundi(g.x * 100.0), roundi(g.y * 100.0), roundi(g.z * 100.0)] if g is Vector3 else [roundi(g.x), roundi(g.y)]
	if mode != "play":
		_track[str(frame)] = at
		return
	if not diverged.is_empty():
		return
	var was: Dictionary = _track.get(str(frame), {})
	for c: String in was:
		if not at.has(c):
			continue
		var d := 0.0
		for i in (at[c] as Array).size():
			d += (float(at[c][i]) - float(was[c][i])) ** 2
		if sqrt(d) > TRACK_TOL_CM:
			diverged = {"frame": frame, "code": c, "cm": roundi(sqrt(d)), "recorded": was[c], "now": at[c]}
			print("REPLAY_DIVERGE ", JSON.stringify(diverged))
			return


# ---------------------------------------------------------------- 暫停、逐格

func pause() -> void:
	if debug_paused:
		return
	_was_paused = get_tree().paused
	debug_paused = true
	_step = 0
	get_tree().paused = true


func resume() -> void:
	if not debug_paused:
		return
	debug_paused = false
	_step = 0
	get_tree().paused = _was_paused


## 暫停中往前走 n 格（物理格）
func step(n := 1) -> void:
	if not debug_paused or n <= 0:
		return
	_step = n
	get_tree().paused = false


# ---------------------------------------------------------------- 存讀

## 狀態摘要：所有探針的位置（公分）＋格數。兩次重播一樣 → 摘要一樣。
func state_digest() -> String:
	return "%08x" % ("|".join(state_parts()).hash() & 0xffffffff)


## 摘要的明細：["格數", "短碼:x,y,z"...]（對不上時拿來比是哪一個先跑掉）
func state_parts() -> PackedStringArray:
	var parts: PackedStringArray = [str(frame)]
	var watch := get_parent()
	if watch and watch.has_method(&"probes"):
		for p: Variant in watch.call(&"probes"):
			if not is_instance_valid(p):
				continue
			var flat := (p as Node).call(&"target") as Node2D
			if flat and flat.is_inside_tree():
				var px := (flat.global_position * 100.0).round()
				parts.append("%s:%d,%d" % [p.get(&"code"), px.x, px.y])
				continue
			var t := (p as Node).call(&"target") as Node3D
			if t and t.is_inside_tree():
				var at := (t.global_position * 100.0).round()
				parts.append("%s:%d,%d,%d" % [p.get(&"code"), at.x, at.y, at.z])
	parts.sort()
	return parts


## 控制器用掉的全部輸入的雜湊（兩次執行的輸入一不一樣，比這個就知道）
func inputs_sha() -> String:
	return JSON.stringify(consumed.rows(), "", false, true).sha256_text()


## 錄製中：馬上把目前錄到的寫出去（測試結束前呼叫，最後一格的狀態摘要會一起寫進去）
func save() -> void:
	_save()


func _save() -> void:
	if mode != "rec" or not started:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var win := get_window()
	var d := {
		"version": VERSION, "seed": seed_v, "deterministic": _deterministic,
		"start": start_info, "end_frame": frame, "digest": state_digest(), "state": Array(state_parts()),
		"window": [win.size.x, win.size.y] if win else [0, 0],
		"accumulated_input": Input.use_accumulated_input,
		"actions": consumed.actions.map(func(a: Variant) -> String: return String(a)),
		"extra": extra, "track": _track,
		"ticks": consumed.size(), "truncated": consumed.truncated, "inputs_sha256": inputs_sha(),
		"inputs": consumed.rows(),             # [tick, 移動x, 移動y, 轉x, 轉y, 按著, 按下, 放開, 順序]
	}
	# 先組好內容再開檔（開檔會清空舊檔）
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("AIReplay: 寫不了 %s" % path)
		return
	f.store_string(JSON.stringify(d, "", false, true))
	f.close()


func _load(p: String) -> void:
	if not FileAccess.file_exists(p):
		load_error = "找不到重播檔 %s" % p
		push_warning("AIReplay: " + load_error)
		return
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (d is Dictionary) or int((d as Dictionary).get("version", 0)) != VERSION:
		load_error = "重播檔格式不對 %s" % p
		push_warning("AIReplay: " + load_error)
		return
	var dd := d as Dictionary
	seed_v = int(dd.seed)
	start_info = dd.start
	end_frame = int(dd.end_frame)
	expected_digest = String(dd.get("digest", ""))
	extra = dd.get("extra", {})
	_track = dd.get("track", {})
	source_log = _log_from(dd.actions, dd.inputs)
	_recorded_sha = String(dd.get("inputs_sha256", ""))
	if bool(dd.get("truncated", false)):
		load_error = "輸入紀錄超過上限、後面沒錄到，不能重播"
	elif source_log.size() != int(dd.ticks) or source_log.missing > 0 or source_log.duplicate > 0:
		load_error = "輸入紀錄不完整（%d 格，應該 %d 格）" % [source_log.size(), int(dd.ticks)]
	if load_error != "":
		push_warning("AIReplay: " + load_error)
		return
	if not bool(dd.get("deterministic", false)):
		push_warning("AIReplay: 這份錄製沒有用固定時鐘（錄的時候沒給 seed=），重播可能對不上")


func _log_from(actions: Array, rows: Array) -> AIInputLog:
	var l := AIInputLog.new(maxi(rows.size(), 1), false)
	l.actions = actions
	l.load_rows(rows)
	return l


func _load_capsule(dir: String) -> void:
	load_error = AICapsule.verify_package(dir)
	if load_error != "":
		print("REPLAY_INVALID ", load_error)
		push_warning("AIReplay: 不收這個封存包：" + load_error)
		return
	var rows: Array = []
	for ln in FileAccess.get_file_as_string(dir.path_join("inputs.jsonl")).split("\n", false):
		rows.append(JSON.parse_string(ln))
	var ent: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("environment.json")))
	source_log = _log_from(ent.input_actions, rows)
	var init: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("initial_state.json")))
	if seed_v < 0:
		seed_v = int(init.seed)


func _notification(what: int) -> void:
	# 關視窗時存（結束時節點已經在拆，不在那時候存）
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save()
