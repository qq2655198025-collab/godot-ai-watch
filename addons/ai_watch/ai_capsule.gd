# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AICapsule
extends Node
## 失敗封存包、逐格軌跡（AIWatch 的子節點；正式版不會動）。
##
## 啟動參數（放在 Godot 參數的 -- 後面，不加 --）：
##   capsule=資料夾  target=規則名   輸入和初始狀態只錄在記憶體；目標規則第一次觸發、再過幾格才寫檔。
##                                  沒觸發就什麼都不寫。資料夾必須還不存在：只新建，不覆蓋、不改名。
##                                  target=any：任何 ERROR、CRITICAL 的違規（WARNING 以下要指名才收）。
##                                  留失敗前 480 格、後 119 格（AIWatchConfig.capsule_window，每條規則可以不同）。
##   target_code=短碼                只認這個物件的違規
##   trace=檔案                     每格每個探針的位置（模擬位置和畫面位置）和世界摘要，結束時寫成 JSONL。
##
## 寫的順序：每個資料檔 → 全部讀回來核對筆數、大小、SHA-256 → checksums.json → manifest.json → 最後 COMPLETE。
## 讀的人只收有 COMPLETE、而且整串核對得過的（verify_package）；中途斷掉的半套包永遠不算數。
## 這裡只記事實，不寫原因推測。行程在寫檔之前就當掉的話，記憶體裡的紀錄會不見。

const SCHEMA := "0.2"
const COMPLETE := "COMPLETE"

var dir := ""
var target := ""
var target_code := ""                          ## 只認這個物件（空的＝任何物件）
var max_bytes := 8 * 1024 * 1024               ## 封存包大小上限；超過就只留出事物件的軌跡，還超過就不寫
var trace_path := ""

var _watch: Node
var _initial := {}
var _hit := {}                                 ## 目標違規
var _done := false
var _trace := PackedStringArray()
var _traced := {}                              ## 軌跡裡已經寫過短碼的永久 ID


func _ready() -> void:
	_watch = get_parent()
	process_mode = Node.PROCESS_MODE_PAUSABLE
	process_physics_priority = _watch.process_physics_priority + 1     # AIWatch 取完樣之後
	for a in OS.get_cmdline_user_args():
		if a.begins_with("capsule="):
			dir = a.trim_prefix("capsule=")
		elif a.begins_with("target="):
			target = a.trim_prefix("target=")
		elif a.begins_with("target_code="):
			target_code = a.trim_prefix("target_code=")
		elif a.begins_with("capsule_mb="):
			max_bytes = int(float(a.trim_prefix("capsule_mb=")) * 1024 * 1024)
		elif a.begins_with("trace="):
			trace_path = a.trim_prefix("trace=")
	if dir != "":
		_watch.replay.keep_inputs = true
		_watch.anomaly.connect(_on_anomaly)
	set_physics_process(dir != "" or trace_path != "")


func on_start() -> void:
	_initial = {}
	_hit = {}
	_done = false
	_trace.clear()
	_traced.clear()


func _on_anomaly(v: Dictionary) -> void:
	var wanted: bool = v.severity in ["ERROR", "CRITICAL"] if target in ["", "any"] else String(v.rule) == target
	if _hit.is_empty() and not _done and wanted and (target_code == "" or v.code == target_code):
		_hit = v


func _physics_process(_delta: float) -> void:
	if not _watch.replay.started:
		return
	if trace_path != "":
		_trace_tick()
	if dir == "":
		return
	if _initial.is_empty():
		_initial = _watch.initial_state()
	if not _hit.is_empty() and not _done and _watch.frame - int(_hit.physics_tick) >= _watch.capsule_window(_hit.rule).y:
		_write()


func _trace_tick() -> void:
	var sim := {}
	var vis := {}
	var codes := {}                                # 第一次出現的物件：永久 ID → 短碼
	for p: AIProbe in _watch.probes():
		if not is_instance_valid(p):
			continue
		if not _traced.has(p.entity):
			_traced[p.entity] = true
			codes[_watch.persistent_id(p)] = p.code
		if p.flat and p.body.is_inside_tree():
			var at2 := (p.body as Node2D).global_position
			var v2: Variant = p.body.get(&"velocity")
			sim[_watch.persistent_id(p)] = [at2.x, at2.y] + ([v2.x, v2.y] if v2 is Vector2 else [])
			continue
		var t := p.target() as Node3D
		if t == null or not t.is_inside_tree():
			continue
		var id: String = _watch.persistent_id(p)
		var at := t.global_position
		var v: Variant = t.get(&"velocity")
		sim[id] = [at.x, at.y, at.z] + ([v.x, v.y, v.z] if v is Vector3 else [])
		if p.important:
			vis[id] = [p.drawn_at.x, p.drawn_at.y, p.drawn_at.z]
	var row := {"tick": _watch.frame, "phase": "GAMEPLAY_TICK_END", "render_frame": Engine.get_process_frames(),
		"digest": hex64(_watch.digests[-1]), "simulation": sim, "visual": vis}
	if not codes.is_empty():
		row["codes"] = codes
	_trace.append(JSON.stringify(row, "", false, true))


static func hex64(v: int) -> String:
	return "%08x%08x" % [(v >> 32) & 0xffffffff, v & 0xffffffff]


## 程式結束前（AIWatch.flush 呼叫）：事後還沒收滿的也寫出來，manifest 會記實際收了幾格
func flush() -> void:
	if not _hit.is_empty() and not _done:
		_write()
	if trace_path != "" and not _trace.is_empty():
		var f := FileAccess.open(trace_path, FileAccess.WRITE)
		if f:
			f.store_string("\n".join(_trace) + "\n")
			f.close()


func _write() -> void:
	_done = true
	var t0 := Time.get_ticks_usec()
	var rp: AIReplay = _watch.replay
	var inputs := PackedStringArray()
	for r: Array in rp.consumed.rows():
		inputs.append(JSON.stringify(r, "", false, true))
	var ht := int(_hit.physics_tick)
	var win: Vector2i = _watch.capsule_window(_hit.rule)
	var ev: Dictionary = _watch.export_records("", ht - win.x)
	var trimmed := false
	var texts := _texts(rp, inputs, ev)
	if _size(texts) > max_bytes:
		trimmed = true
		ev = _watch.export_records(String(_hit.code), ht - win.x)
		texts = _texts(rp, inputs, ev)
	var info := {"severity": _hit.severity, "pre_ticks_wanted": win.x, "post_ticks_wanted": win.y,
		"violation": _hit.id, "rule": _hit.rule, "code": _hit.code, "persistent_id": _watch.persistent_id_of(_hit.code),
		"physics_tick": ht, "post_ticks": _watch.frame - ht, "ticks": _watch.frame, "seed": rp.seed_v,
		"digest_at_failure": hex64(_watch.digests[ht - 1]) if ht <= _watch.digests.size() else "",
		"inputs_sha256": String(texts["inputs.jsonl"]).sha256_text(), "bytes": _size(texts), "trimmed": trimmed, "error": ""}
	var inj := rp.mode == "inject"
	if inj:
		info["injected"] = {"capsule": rp.path, "error": rp.load_error}
	if rp.consumed.truncated:
		info.error = "inputs_truncated"            # 輸入沒錄全，不能拿來重播
	elif rp.consumed.size() != _watch.frame or rp.consumed.missing > 0 or rp.consumed.duplicate > 0:
		info.error = "inputs_incomplete"
	elif int(info.bytes) > max_bytes:
		info.error = "too_large"
	else:
		var sm := AISummary.build(dir.get_file(), _watch._jsonable(_hit), info, ev, _environment(rp),
			[1, rp.consumed.last_tick()])
		texts["summary.json"] = JSON.stringify(sm, "\t", false, true)
		texts["summary.md"] = AISummary.to_md(sm)
		info.error = write_package(dir, texts, info)
	info["write_ms"] = (Time.get_ticks_usec() - t0) / 1000.0
	print("CAPSULE ", JSON.stringify(info))


func _texts(rp: AIReplay, inputs: PackedStringArray, ev: Dictionary) -> Dictionary:
	return {
		"environment.json": JSON.stringify(_environment(rp), "\t", false, true),
		"initial_state.json": JSON.stringify({"seed": rp.seed_v, "start": rp.start_info, "world": _initial}, "\t", false, true),
		"entities.json": JSON.stringify(ev.entities, "\t", false, true),
		"inputs.jsonl": _lines(inputs),
		"observations.jsonl": _lines(ev.observations),
		"events.jsonl": _lines(ev.events),
		"violations.json": JSON.stringify(ev.violations, "\t", false, true),
		"world_digest.json": JSON.stringify(ev.digest, "\t"),
		"run.json": JSON.stringify(ev.run, "\t", false, true),
	}


static func _lines(a: PackedStringArray) -> String:
	return "\n".join(a) + ("\n" if not a.is_empty() else "")


func _size(texts: Dictionary) -> int:
	var n := 0
	for k: String in texts:
		n += String(texts[k]).to_utf8_buffer().size()
	return n


func _environment(rp: AIReplay) -> Dictionary:
	var env := {
		"engine": Engine.get_version_info().get("string", ""), "os": OS.get_name(), "os_version": OS.get_version(),
		"cpu": OS.get_processor_name(), "display": DisplayServer.get_name(),
		"args": Array(OS.get_cmdline_args()), "user_args": Array(OS.get_cmdline_user_args()),
		"input_actions": rp.consumed.actions.map(func(a: Variant) -> String: return String(a)),
		"input_columns": ["tick", "move_x", "move_y", "look_x", "look_y", "held", "pressed", "released", "seq"],
		"use_accumulated_input": Input.use_accumulated_input, "max_fps": Engine.max_fps,
		"physics_hz": Engine.physics_ticks_per_second,
		"project": ProjectSettings.get_setting("application/config/name", ""),
		"version": ProjectSettings.get_setting("application/config/version", ""),
		"settings": {},
	}
	for k: String in ["physics/3d/physics_engine", "physics/common/physics_interpolation", "physics/3d/run_on_separate_thread",
			"physics/common/physics_jitter_fix", "physics/common/max_physics_steps_per_frame",
			"navigation/avoidance/thread_model/avoidance_use_multiple_threads", "navigation/pathfinding/max_threads",
			"threading/worker_pool/max_threads", "input_devices/buffering/agile_event_flushing"]:
		env.settings[k] = ProjectSettings.get_setting(k)
	return env


# ---------------------------------------------------------------- 封存包的寫和讀（不依賴遊戲，單獨可測）

## 寫一份新的封存包；成功回傳空字串。
## stop：測試用，走到這個階段就丟下不管（kill = true 時直接殺掉行程），模擬當機、斷電。
##   "mkdir"、"half:檔名"、"file:檔名"、"verified"、"half:checksums.json"……最後是 "half:COMPLETE"
static func write_package(at: String, texts: Dictionary, info: Dictionary, stop := "", kill := false) -> String:
	if DirAccess.dir_exists_absolute(at) or FileAccess.file_exists(at):
		return "exists"                            # 只新建，不動舊的
	if DirAccess.make_dir_recursive_absolute(at) != OK:
		return "cannot_mkdir"
	if _stop(stop, "mkdir", kill):
		return "stopped"
	var sums := {}
	for n: String in texts:
		var why := _put(at, n, texts[n], stop, kill)
		if why != "":
			return why
		sums[n] = {"bytes": String(texts[n]).to_utf8_buffer().size(), "sha256": String(texts[n]).sha256_text()}
		if n.ends_with(".jsonl"):
			sums[n]["lines"] = String(texts[n]).count("\n")
	for n: String in sums:
		var bad := _check_file(at, n, sums[n])
		if bad != "":
			return bad
	if _stop(stop, "verified", kill):
		return "stopped"
	var ctext := JSON.stringify(sums, "\t")
	var manifest := {"schema_version": SCHEMA, "id": at.get_file(), "created": Time.get_datetime_string_from_system(),
		"failure": info, "files": sums.keys(), "total_bytes": _total(sums), "checksums_sha256": ctext.sha256_text()}
	var mtext := JSON.stringify(manifest, "\t", false, true)
	for pair: Array in [["checksums.json", ctext], ["manifest.json", mtext], [COMPLETE, mtext.sha256_text() + "\n"]]:
		var why := _put(at, pair[0], pair[1], stop, kill)
		if why != "":
			return why
	return verify_package(at)


static func _total(sums: Dictionary) -> int:
	var n := 0
	for k: String in sums:
		n += int(sums[k].bytes)
	return n


static func _put(at: String, n: String, text: String, stop: String, kill: bool) -> String:
	var f := FileAccess.open(at.path_join(n), FileAccess.WRITE)
	if f == null:
		return "cannot_write " + n
	if stop == "half:" + n:
		f.store_string(text.left(text.length() / 2))
		f.flush()
		_stop(stop, stop, kill)
		return "stopped"
	f.store_string(text)
	var err := f.get_error()
	f.close()
	if err != OK:
		return "cannot_write " + n
	return "stopped" if _stop(stop, "file:" + n, kill) else ""


static func _stop(stop: String, here: String, kill: bool) -> bool:
	if stop != here:
		return false
	if kill:
		OS.kill(OS.get_process_id())
	return true


static func _check_file(at: String, n: String, want: Dictionary) -> String:
	if not FileAccess.file_exists(at.path_join(n)):
		return "缺 " + n
	var b := FileAccess.get_file_as_bytes(at.path_join(n))
	if b.size() != int(want.bytes):
		return "%s 大小不對" % n
	if FileAccess.get_sha256(at.path_join(n)) != String(want.sha256):
		return "%s 內容不對" % n
	if want.has("lines") and b.count(10) != int(want.lines):
		return "%s 筆數不對" % n
	return ""


## 完整、沒被改過就回傳空字串，否則回傳哪裡不對
static func verify_package(at: String) -> String:
	for n: String in [COMPLETE, "manifest.json", "checksums.json"]:
		if not FileAccess.file_exists(at.path_join(n)):
			return "沒有 " + n
	if FileAccess.get_file_as_string(at.path_join(COMPLETE)).strip_edges() != FileAccess.get_sha256(at.path_join("manifest.json")):
		return "manifest.json 和 COMPLETE 對不上"
	var m: Variant = JSON.parse_string(FileAccess.get_file_as_string(at.path_join("manifest.json")))
	if not (m is Dictionary) or String(m.get("schema_version", "")) != SCHEMA:
		return "manifest.json 格式不對"
	if FileAccess.get_sha256(at.path_join("checksums.json")) != String(m.checksums_sha256):
		return "checksums.json 和 manifest 對不上"
	var sums: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(at.path_join("checksums.json")))
	for n: String in sums:
		var bad := _check_file(at, n, sums[n])
		if bad != "":
			return bad
	return ""
