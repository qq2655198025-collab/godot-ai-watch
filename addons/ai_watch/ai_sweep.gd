# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AISweep
extends Node
## 回歸檢查：同一個情境換多組位置、方向、種子各跑一次，列出哪幾組失敗。
## 只測回報的那一個位置，常常會把沒修好的東西當成修好。
##
## 不寫程式的用法（每組重新載入場景、把一個節點搬過去、跑幾秒，看 AIWatch 有沒有記到違規）：
##   godot --headless --fixed-fps 60 --path . res://addons/ai_watch/ai_sweep.tscn -- scene=res://關卡.tscn move=Enemy at="-3,1,0;-3,1,4" yaw=0,90,180,270 seeds=1-3 seconds=5
##   ring=1.5        每個位置再加前後左右各一個，相距 1.5 公尺（2D：位置寫 at="x,y;x,y"，單位都是像素）
##   rules=V04_NO_PROGRESS,V01_OUT_OF_WORLD   只有這些規則算失敗；不寫就全部都算
##   out=user://sweep.json                    結果也寫成 JSON
##   結束碼：0 全部通過、1 有失敗、2 沒辦法判斷（參數錯、場景裡沒有探針、起點在牆裡）
##
## 自己的情境用法（要接遊戲自己的開局、判斷）：
##   var r := await AISweep.run(AISweep.combos(spots, [0, 90, 180, 270], [1, 2, 3]), my_check)
##   my_check(at: Vector3（2D 是 Vector2）, yaw_deg: float, seed_n: int) -> String：回傳空字串＝通過，否則寫看到什麼；SKIP 開頭＝這組不能判斷

const SKIP := "SKIP "


## 所有組合：[位置, 角度, 種子]
static func combos(places: Array, yaws: Array = [0.0], seeds: Array = [0], ring := 0.0) -> Array:
	var spots: Array = []
	for p: Variant in places:                      # Vector3 或 Vector2（2D，像素）
		spots.append(p)
		if ring > 0.0:
			for d: Variant in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP] if p is Vector2 else [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
				spots.append(p + d * ring)
	var out: Array = []
	for p: Variant in spots:
		for y in yaws:
			for s in seeds:
				out.append([p, float(y), int(s)])
	return out


## 一組一組跑。回傳 {"total", "passed", "failed": [{at, yaw, seed, why}], "skipped": [同上]}
static func run(cases: Array, check: Callable) -> Dictionary:
	var r := {"total": cases.size(), "passed": 0, "failed": [], "skipped": []}
	for c: Array in cases:
		var why := String(await check.call(c[0], c[1], c[2]))
		if why == "":
			r.passed += 1
			continue
		var skip := why.begins_with(SKIP)
		(r.skipped if skip else r.failed).append({"at": str(c[0]), "yaw": c[1], "seed": c[2], "why": why.trim_prefix(SKIP)})
	return r


## 給人看的結果
static func text(r: Dictionary) -> String:
	var o := PackedStringArray(["SWEEP total=%d passed=%d failed=%d skipped=%d" % [r.total, r.passed, r.failed.size(), r.skipped.size()]])
	for k: String in ["failed", "skipped"]:
		for f: Dictionary in r[k]:
			o.append("%s at=%s yaw=%d seed=%d  %s" % [k.to_upper().trim_suffix("ED").trim_suffix("P"), f.at, f.yaw, f.seed, f.why])
	return "\n".join(o)


# ---------------------------------------------------------------- 命令列

var _scene: PackedScene
var _move := ""
var _seconds := 5.0
var _rules := PackedStringArray()
var _w: Node


func _ready() -> void:
	var a := {}
	for s in OS.get_cmdline_user_args():
		if "=" in s:
			a[s.get_slice("=", 0)] = s.substr(s.find("=") + 1)
	_w = get_node_or_null(^"/root/AIWatch")
	_move = a.get("move", "")
	_seconds = float(a.get("seconds", "5"))
	_rules = String(a.get("rules", "")).split(",", false)
	var places: Array = []
	for p in String(a.get("at", "")).split(";", false):
		var v := p.split_floats(",")
		if v.size() == 3:
			places.append(Vector3(v[0], v[1], v[2]))
		elif v.size() == 2:
			places.append(Vector2(v[0], v[1]))
	var path := String(a.get("scene", ""))
	if _w == null or not _w.is_physics_processing():
		return _quit_bad("AIWatch 沒有啟用")
	if not ResourceLoader.exists(path) or _move == "" or places.is_empty():
		return _quit_bad("要有 scene=、move=、at=\"x,y,z;x,y,z\"（2D 是 \"x,y;x,y\"）")
	_scene = load(path)
	var r := await run(combos(places, _numbers(a.get("yaw", "0")), _numbers(a.get("seeds", "1")), float(a.get("ring", "0"))), _one)
	print(text(r))
	if a.has("out"):
		var f := FileAccess.open(a.out, FileAccess.WRITE)
		if f == null:
			return _quit_bad("寫不進 " + String(a.out))
		f.store_string(JSON.stringify(r, "\t"))
	get_tree().quit(1 if not r.failed.is_empty() else 2 if not r.skipped.is_empty() else 0)


func _quit_bad(why: String) -> void:
	printerr("SWEEP 不能跑：", why)
	get_tree().quit(2)


## "1-3,7" → [1, 2, 3, 7]
static func _numbers(s: String) -> Array:
	var out: Array = []
	for part in s.split(",", false):
		var cut := part.find("-", 1)
		if cut > 0:
			for n in range(int(part.left(cut)), int(part.substr(cut + 1)) + 1):
				out.append(n)
		else:
			out.append(float(part))
	return out


func _one(at: Variant, yaw: float, seed_n: int) -> String:
	seed(seed_n)
	var root := _scene.instantiate()
	var n := root.get_node_or_null(_move)
	if not (n is Node3D and at is Vector3 or n is Node2D and at is Vector2):
		root.free()
		return SKIP + "場景裡沒有節點 %s，或位置的數字個數和 2D／3D 對不上" % _move
	var mode := n.process_mode
	n.process_mode = Node.PROCESS_MODE_DISABLED    # 先停住：等場景的碰撞體進物理世界，看完起點再放它動
	add_child(root)
	n.set(&"global_position", at)
	n.set(&"rotation", deg_to_rad(yaw) if n is Node2D else Vector3(n.rotation.x, deg_to_rad(yaw), n.rotation.z))
	for i in 2:
		await get_tree().physics_frame
	var why := _start_problem(n)
	if why == "":
		n.process_mode = mode
		_w.reset()                                 # 從這裡開始記，搬動本身不算
		for i in int(_seconds * Engine.physics_ticks_per_second):
			await get_tree().physics_frame
		_w.flush()
		why = _seen()
	root.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	return why


## 這組能不能判斷：要有探針在記；起點不能在牆裡
func _start_problem(n: Node) -> String:
	if _w.probes().is_empty():
		return SKIP + "場景裡沒有 AIProbe，不能判斷"
	for p: AIProbe in _w.probes():
		if p.body == n:
			var a: Dictionary = _w.around(p)
			if a.get("inside", "") != "":
				return SKIP + "起點在 %s 裡面" % a.inside
	return ""


func _seen() -> String:
	var hits := PackedStringArray()
	for v: Dictionary in _w.anomalies:
		if _rules.is_empty() or v.rule in _rules:
			hits.append("%s %s @%d%s" % [v.rule, v.code, v.f, " → " + String(v.evidence) if v.evidence != "" else ""])
	return "; ".join(hits)
