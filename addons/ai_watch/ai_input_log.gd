# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIInputLog
extends RefCounted
## InputFrame 的紀錄。兩種用法：
##   環形（證據用）：只留最近 cap 格。
##   完整（錄製、封存、重播用）：從第 1 格開始全留，到上限就標 truncated 停止，不會偷偷蓋掉舊的。

const BYTES_PER_TICK := 64                     ## 一格大約佔多少（估記憶體預算用）

var actions: Array = []                        ## held／pressed／released 每一位元的動作名
var ring := false
var cap := 0
var count := 0                                 ## 寫過幾格
var truncated := false
var missing := 0                               ## tick 跳號（漏掉）幾格
var duplicate := 0                             ## tick 沒前進（重複）幾格

var _last := 0
var _tick := PackedInt32Array()
var _move := PackedVector2Array()
var _look := PackedFloat64Array()
var _held := PackedInt64Array()
var _pressed := PackedInt64Array()
var _released := PackedInt64Array()
var _seq := {}                                 ## 第幾筆 → 順序（大多數格沒有，所以另存）


func _init(max_ticks: int, is_ring: bool) -> void:
	cap = maxi(max_ticks, 1)
	ring = is_ring
	if ring:
		_resize(cap)


func _resize(n: int) -> void:
	_tick.resize(n)
	_move.resize(n)
	_look.resize(n * 2)
	_held.resize(n)
	_pressed.resize(n)
	_released.resize(n)


func clear() -> void:
	count = 0
	truncated = false
	missing = 0
	duplicate = 0
	_last = 0
	_seq.clear()
	if not ring:
		_resize(0)


func push(f: AIInputFrame) -> void:
	if f.tick <= _last:
		duplicate += 1
	elif f.tick > _last + 1:
		missing += f.tick - _last - 1
	_last = f.tick
	var i := count
	if ring:
		i = count % cap
		_seq.erase(i)
	else:
		if count >= cap:
			truncated = true
			return
		if count >= _tick.size():
			_resize(mini(cap, maxi(1024, count * 2)))      # 一次多要一些，不是每格配置
	_tick[i] = f.tick
	_move[i] = f.move
	_look[i * 2] = f.look_x
	_look[i * 2 + 1] = f.look_y
	_held[i] = f.held
	_pressed[i] = f.pressed
	_released[i] = f.released
	if not f.seq.is_empty():
		_seq[i] = f.seq.duplicate(true)
	count += 1


func size() -> int:
	return mini(count, cap)


func last_tick() -> int:
	return _last


func _index(k: int) -> int:
	return (count - size() + k) % cap


## 第 k 舊的一筆（0 最舊）
func read(k: int, into: AIInputFrame) -> void:
	var i := _index(k)
	into.tick = _tick[i]
	into.move = _move[i]
	into.look_x = _look[i * 2]
	into.look_y = _look[i * 2 + 1]
	into.held = _held[i]
	into.pressed = _pressed[i]
	into.released = _released[i]
	into.seq = _seq.get(i, [])


func rows() -> Array:
	var out: Array = []
	var f := AIInputFrame.new()
	for k in size():
		read(k, f)
		out.append(f.to_row())
	return out


func load_rows(list: Array) -> void:
	clear()
	var f := AIInputFrame.new()
	for r: Array in list:
		f.from_row(r)
		push(f)


## 逐格比兩份紀錄，回傳不同的格數和第一個不同的 tick（長度不同的部分也算不同）
static func compare(a: AIInputLog, b: AIInputLog) -> Dictionary:
	var fa := AIInputFrame.new()
	var fb := AIInputFrame.new()
	var diff := absi(a.size() - b.size())
	var first := -1
	for k in mini(a.size(), b.size()):
		a.read(k, fa)
		b.read(k, fb)
		if fa.to_row() != fb.to_row():
			diff += 1
			if first < 0:
				first = fa.tick
	return {"ticks": a.size(), "other_ticks": b.size(), "different": diff, "first_different_tick": first}


## 按著的動作名字
func names(bits: int) -> Array:
	var out: Array = []
	for k in actions.size():
		if bits & (1 << k):
			out.append(String(actions[k]))
	return out
