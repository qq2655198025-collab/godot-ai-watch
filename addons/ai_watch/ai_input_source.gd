# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIInputSource
extends RefCounted
## 控制器的輸入來源。控制器每個物理 tick 呼叫一次 next()，只用回傳的 InputFrame，不自己讀鍵盤滑鼠。
##   Live   平常玩：事件先收進來，下一個 tick 一次交出去。
##   Replay 重播：照紀錄交出去，完全不看真實的鍵盤滑鼠。

var frame := AIInputFrame.new()


func next(tick: int) -> AIInputFrame:
	frame.clear(tick)
	return frame


## 已經收到、還沒被 tick 用掉的視角轉動（畫面先轉，手感才不會慢一格）
func pending_look() -> Vector2:
	return Vector2.ZERO


class Live extends AIInputSource:
	var actions: Array[StringName] = []
	var move_actions: Array[StringName] = []       ## 左、右、前、後；空的就不記移動
	var _lx := 0.0
	var _ly := 0.0
	var _seq: Array = []

	func _init(acts: Array[StringName], move4: Array[StringName] = []) -> void:
		actions = acts
		move_actions = move4

	## 按下或放開。回傳這個事件對到哪個動作（沒有就是空的）
	func feed_action(e: InputEvent) -> StringName:
		for a in actions:
			if e.is_action_pressed(a):
				_seq.append([String(a), 1])
				return a
			if e.is_action_released(a):
				_seq.append([String(a), 0])
				return a
		return &""

	func feed_look(x: float, y: float) -> void:
		_lx += x
		_ly += y

	func feed_op(op: Array) -> void:
		_seq.append(op)

	func pending_look() -> Vector2:
		return Vector2(_lx, _ly)

	func next(tick: int) -> AIInputFrame:
		frame.clear(tick)
		if move_actions.size() == 4:
			frame.move = Input.get_vector(move_actions[0], move_actions[1], move_actions[2], move_actions[3])
		if Input.is_anything_pressed():            # 什麼都沒按就不用一個一個問
			for k in actions.size():
				if Input.is_action_pressed(actions[k]):
					frame.held |= 1 << k
		var look := Vector2(_lx, _ly)              # 32 位元，見 AIInputFrame.look_x
		frame.look_x = look.x
		frame.look_y = look.y
		_lx = 0.0
		_ly = 0.0
		if not _seq.is_empty():
			for s: Array in _seq:
				var k := actions.find(StringName(s[0]))
				if k >= 0 and int(s[1]) == 1:
					frame.pressed |= 1 << k
				elif k >= 0:
					frame.released |= 1 << k
			frame.seq = _seq
			_seq = []
		return frame


class Replay extends AIInputSource:
	var log_in: AIInputLog
	var past_end := 0                              ## 紀錄用完之後又被要了幾格（給空的輸入）

	func _init(l: AIInputLog) -> void:
		log_in = l

	func next(tick: int) -> AIInputFrame:
		if tick >= 1 and tick <= log_in.size():
			log_in.read(tick - 1, frame)           # 完整紀錄從第 1 格開始、一格一筆
		else:
			frame.clear(tick)
			if tick > 0:
				past_end += 1
		return frame
