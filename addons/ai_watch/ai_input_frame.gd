# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIInputFrame
extends RefCounted
## 控制器在一個物理 tick 裡「實際用到」的輸入。錄製存這個、重播直接把這個交給控制器。
## 位元的順序由控制器自己的動作名單決定（AIInputLog.actions）。

var tick := 0
var move := Vector2.ZERO                       ## 移動（已經是 Input.get_vector 的結果）
var look_x := 0.0                              ## 這一格的視角轉動量（弧度，已乘靈敏度）。一定是 32 位元的精度：64 位元小數存成 JSON 再讀回來會差最後一位
var look_y := 0.0
var held := 0
var pressed := 0
var released := 0
var seq: Array = []                            ## 這一格按下／放開的先後順序：["attack", 1]、["attack", 0]、["ui", ...]


func clear(t: int) -> void:
	tick = t
	move = Vector2.ZERO
	look_x = 0.0
	look_y = 0.0
	held = 0
	pressed = 0
	released = 0
	seq = []


## 純資料：[tick, move_x, move_y, look_x, look_y, held, pressed, released, seq]
func to_row() -> Array:
	return [tick, move.x, move.y, look_x, look_y, held, pressed, released, seq]


func from_row(r: Array) -> void:
	tick = int(r[0])
	move = Vector2(float(r[1]), float(r[2]))
	var look := Vector2(float(r[3]), float(r[4]))       # 轉成 32 位元就和錄的時候一模一樣
	look_x = look.x
	look_y = look.y
	held = int(r[5])
	pressed = int(r[6])
	released = int(r[7])
	seq = (r[8] as Array).map(func(s: Array) -> Array:
		return s.map(func(v: Variant) -> Variant: return int(v) if v is float and v == floorf(v) else v))
