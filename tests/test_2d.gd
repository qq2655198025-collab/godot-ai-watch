# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

extends Node
## 2D 支援和換位置檢查的測試：godot --headless --fixed-fps 60 --path . res://tests/test_2d.tscn（結束碼 0＝全過）

class Mover extends CharacterBody2D:
	func _physics_process(d: float) -> void:
		position += velocity * d


var _w: Node
var _bad := 0


func _ready() -> void:
	_w = get_node(^"/root/AIWatch")
	var wall := StaticBody2D.new()
	wall.name = "Partition"
	var cs := CollisionShape2D.new()
	cs.shape = RectangleShape2D.new()
	(cs.shape as RectangleShape2D).size = Vector2(20, 400)
	wall.add_child(cs)
	wall.position = Vector2(500, 0)
	add_child(wall)
	var hero := _mover("#H1", Vector2(400, 0), true)
	var a := _mover("#A1", Vector2(601.25, 3.5), false)
	await _frames(10)
	var q: Dictionary = _w.query("#A1", 1.0)
	_ok("位置是像素、兩個數字、沒有誤差", q.pos[-1] == [601.25, 3.5] and q.dims == 2, q.pos[-1])
	_ok("第一次看到時記下和主角之間的牆", q.first_seen.others[0].between == "Partition" and is_equal_approx(q.first_seen.others[0].distance_px, 201.3), q.first_seen)
	_ok("四個方向，-x 碰到牆", q.first_seen.near_px.size() == 4 and absf(q.first_seen.near_px["-x"][0] - 91.25) < 0.11, q.first_seen.near_px)
	hero.velocity = Vector2(60, 0)
	await _frames(30)
	_ok("正常走動不算異常", _w.anomalies.is_empty(), _w.anomalies)
	a.position += Vector2(0, 200)
	(a.get_node(^"AIProbe") as AIProbe).mark_discontinuity(&"teleport")
	await _frames(10)
	_ok("宣告過的瞬移不報", _w.anomalies.is_empty(), _w.anomalies)
	a.position += Vector2(0, 200)
	await _frames(3)
	_ok("沒宣告的瞬移要報，單位是像素", _w.anomalies.size() == 1 and _w.anomalies[0].rule == "V03_UNEXPECTED_JUMP" and absf(_w.anomalies[0].actual.moved_px - 200.0) < 0.01, _w.anomalies)
	_w.reset()
	_w.contracts.bounds_2d = [Rect2(0, -1000, 2000, 2000)] as Array[Rect2]
	await _frames(20)
	_ok("範圍內不報出界", _w.anomalies.is_empty(), _w.anomalies)
	a.velocity = Vector2(0, 3000)
	await _frames(20)
	_ok("出界要報", _w.anomalies.any(func(v: Dictionary) -> bool: return v.rule == "V01_OUT_OF_WORLD" and v.code == "#A1"), _w.anomalies)
	var r := AISweep.combos([Vector2(1, 2), Vector3(1, 2, 3)], [0, 90], [1, 2, 3], 5.0)
	_ok("組合數：2 個位置各加 4 個 × 2 個角度 × 3 個種子", r.size() == 60, r.size())
	var res := await AISweep.run(AISweep.combos([Vector2(0, 0), Vector2(1, 0), Vector2(2, 0)]), func(at: Vector2, _y: float, _s: int) -> String: return ["", "壞了", AISweep.SKIP + "在牆裡"][int(at.x)])
	_ok("通過、失敗、不能判斷分開算", res.passed == 1 and res.failed.size() == 1 and res.skipped.size() == 1, res)
	print("TEST_2D fail=%d" % _bad)
	get_tree().quit(mini(_bad, 1))


func _mover(code: String, at: Vector2, important: bool) -> Mover:
	var m := Mover.new()
	m.position = at
	var p := AIProbe.new()
	p.name = "AIProbe"
	p.code = code
	p.important = important
	m.add_child(p)
	add_child(m)
	return m


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _ok(what: String, good: bool, got: Variant) -> void:
	print("%s  %s%s" % ["PASS" if good else "FAIL", what, "" if good else "   " + str(got)])
	_bad += 0 if good else 1
