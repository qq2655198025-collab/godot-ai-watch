# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIRing
extends RefCounted
## 最近 cap 個物理 tick 的環形緩衝：全部預先配好，每格寫入不配置記憶體。
## 一列是一個 tick（tick % cap），一欄是一個 slot（同時在場的物件，最多 slots 個）。
## 有效性：cell_tick 等於那一列的 tick 才算這一格真的有寫；entity 記是誰寫的，slot 給別人重用也分得出來。

const PHASES := 6
const ST_STATE := 1                            ## 這一格有記狀態欄位
const ST_VISUAL := 2                           ## 有畫面位置
const ST_INTENT := 4                           ## 意圖從第幾位元開始（值 × 4）

var cap := 0
var slots := 0
var cols := 0

var row_tick := PackedInt32Array()
var row_time := PackedFloat64Array()
var row_render := PackedInt32Array()

var cell_tick := PackedInt32Array()
var cell_seq := PackedInt32Array()
var entity := PackedInt32Array()
var positions := PackedVector3Array()          ## 模擬位置（global_position）
var velocities := PackedVector3Array()
var visuals := PackedVector3Array()            ## 上一次畫出來的位置（插值後）
var flags := PackedInt32Array()
var states: Array = []                         ## 每個 cell 有 cols 個欄位，直接放原值（只有純值，不放節點或陣列的參考）

var row_seq := PackedInt32Array()              ## 這一列開始累積時 seq 到幾號：階段的 seq 比它大才是這一格標的（不是上一圈留下的）
var phase_seq := PackedInt32Array()            ## 每個 cell 有 PHASES 個階段
var phase_value := PackedVector3Array()

## 正在累積的那一格（遊戲標階段時直接寫，不用問 AIWatch）。流水號是 AIProbe.seq
var next_tick := 1
var next_base := 0


## AIWatch 取樣開始時呼叫：之後標的階段算下一格
func advance(tick: int) -> void:
	next_tick = tick + 1
	next_base = next_tick % cap * slots * PHASES
	row_seq[next_tick % cap] = AIProbe.seq


func _init(n_cap := 0, n_slots := 0, n_cols := 0) -> void:
	cap = n_cap
	slots = n_slots
	cols = n_cols
	var cells := cap * slots
	row_tick.resize(cap)
	row_time.resize(cap)
	row_render.resize(cap)
	row_seq.resize(cap)
	cell_tick.resize(cells)
	cell_seq.resize(cells)
	entity.resize(cells)
	positions.resize(cells)
	velocities.resize(cells)
	visuals.resize(cells)
	flags.resize(cells)
	states.resize(cells * cols)
	phase_seq.resize(cells * PHASES)
	phase_value.resize(cells * PHASES)
	clear()


func clear() -> void:
	row_tick.fill(-1)
	cell_tick.fill(-1)
	phase_seq.fill(0)


## 寫檔前複製一份：之後遊戲繼續寫，也動不到正在匯出的資料
func freeze() -> AIRing:
	var r := AIRing.new()
	for k: StringName in [&"cap", &"slots", &"cols"]:
		r.set(k, get(k))
	for k: StringName in [&"row_tick", &"row_time", &"row_render", &"row_seq", &"cell_tick", &"cell_seq", &"entity", &"positions",
			&"velocities", &"visuals", &"flags", &"states", &"phase_seq", &"phase_value"]:
		r.set(k, get(k).duplicate())
	return r


## 從舊到新，某個物件有記錄的 cell 索引（since_tick 之後）
func cells_of(ent: int, slot: int, since_tick: int, now_tick: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if slot < 0 or cap == 0:
		return out
	for t in range(maxi(maxi(1, since_tick), now_tick - cap + 1), now_tick + 1):
		var c := (t % cap) * slots + slot
		if cell_tick[c] == t and entity[c] == ent:
			out.append(c)
	return out
