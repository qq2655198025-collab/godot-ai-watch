# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIContracts
extends RefCounted
## 四條通用契約：只判斷「有沒有違反宣告過的事」，不推原因。AIWatch 每個物理格在取樣之後呼叫 tick()。
##   V01_OUT_OF_WORLD   連續幾格超出關卡提供的合法範圍（bounds；沒提供就是 unknown）
##   V03_UNEXPECTED_JUMP 一格的位移遠大於速度該有的量，而且沒有宣告過瞬移（AIProbe.mark_discontinuity）
##   V04_NO_PROGRESS    自己要求移動（mark_phase DECISION_COMPLETED 的速度）卻一直沒有前進，也沒宣告合法阻擋
##   V07_STATE_TIMEOUT  狀態待超過自己宣告的上限（AIProbe.state_limits）；沒宣告的狀態不檢查
## 共用：grace（出場、瞬移後幾格不算）、ticks（連續幾格才算）、cooldown（報過後幾格內不再報）、
##   recovery（連續正常幾格才算恢復，恢復前同一件事只報一次）。證據不足回 UNKNOWN，不當成正常也不當成異常。
## 門檻改 AIWatchConfig.contracts（規則名 → 要蓋掉的欄位）。

enum R { OK, BAD, EXCUSED, UNKNOWN }

const V01 := &"V01_OUT_OF_WORLD"
const V03 := &"V03_UNEXPECTED_JUMP"
const V04 := &"V04_NO_PROGRESS"
const V07 := &"V07_STATE_TIMEOUT"
const RULES: Array[StringName] = [V01, V03, V04, V07]
const DEFAULTS := {
	V01: {"on": true, "severity": "CRITICAL", "grace": 5, "ticks": 3, "cooldown": 600, "recovery": 60},
	V03: {"on": true, "severity": "ERROR", "grace": 2, "ticks": 1, "cooldown": 60, "recovery": 1, "min_m": 0.1, "times": 5.0},
	V04: {"on": true, "severity": "ERROR", "grace": 30, "ticks": 120, "cooldown": 600, "recovery": 30, "min_speed": 0.3, "min_m": 0.1},
	V07: {"on": true, "severity": "ERROR", "grace": 0, "ticks": 1, "cooldown": 60, "recovery": 1},
}


## 一個物件的檢查狀態
class Track:
	var fresh := true
	var prev := Vector3.ZERO
	var prev_v := Vector3.ZERO
	var calm_from := 0                 ## 從這一格起才檢查（出場、瞬移）
	var anchor := Vector3.ZERO         ## V04：上次有前進的地方
	var state: Variant = null          ## V07：現在的狀態（還沒換成名字的原值）
	var state_t := 0.0
	var state_max := INF
	var epoch := 0                     ## 是哪一次 reset() 之後的
	var stuck := 0                     ## V04 連續幾格沒前進（就是 bad[2]，獨立出來比較快）
	var dirty := 0                     ## 第 i 位元：規則 i 正在違反，或報過還沒恢復（要走 _step）
	var bad := [0, 0, 0, 0]
	var good := [0, 0, 0, 0]
	var fired := [false, false, false, false]
	var next := [0, 0, 0, 0]


var enabled := true
var bounds: Array[AABB] = []           ## 合法範圍，由關卡提供
## 2D 關卡用這個設合法範圍（像素）
var bounds_2d: Array[Rect2] = []:
	set(v):
		bounds_2d = v
		bounds.clear()
		for r in v:
			bounds.append(AABB(AIProbe.to_m(r.position) + Vector3.DOWN, AIProbe.to_m(r.size) + Vector3.UP * 2.0))
var cfg := {}
var fires := {}                        ## 規則 → 報了幾次

var _n := PackedInt64Array()           ## 規則 i、結果 r 的格數：_n[i * 4 + r]
var _epoch := 1
var _on: Array[bool] = [true, true, true, true]


func setup(over: Dictionary) -> void:
	for r in RULES:
		cfg[r] = (DEFAULTS[r] as Dictionary).duplicate()
		cfg[r].merge(over.get(String(r), {}), true)
	for i in 4:
		_on[i] = bool(cfg[RULES[i]].on)
	reset()


func reset() -> void:
	_epoch += 1
	_n.resize(16)
	_n.fill(0)
	for r in RULES:
		fires[r] = 0


func forget(p: AIProbe) -> void:
	p.track = null


## w：AIWatch。excuse(p, 規則) 由遊戲的規則腳本提供：有合理理由不算就回傳理由，沒有就回傳空字串。
## 每格每個物件都跑，所以沒事時只比數字、加計數；有違反（或還沒恢復）才進 _step，要報的那一刻才建說明。
func tick(w: Node, delta: float, excuse: Callable) -> void:
	if not enabled:
		return
	var frame: int = w.frame
	var ring: AIRing = w.ring
	var ph_seq := ring.phase_seq
	var began := ring.row_seq[frame % ring.cap]
	var ph_value := ring.phase_value
	var ph_base := frame % ring.cap * ring.slots * AIRing.PHASES + AIProbe.Phase.DECISION_COMPLETED
	var n := _n
	var on0 := _on[0]
	var on1 := _on[1]
	var on2 := _on[2]
	var on3 := _on[3]
	var boxes := bounds.size()
	var box := bounds[0] if boxes > 0 else AABB()
	var g0 := int(cfg[V01].grace)
	var g1 := int(cfg[V03].grace)
	var g2 := int(cfg[V04].grace)
	var jump_m := float(cfg[V03].min_m)
	var jump2 := jump_m * jump_m
	var speed2 := float(cfg[V04].min_speed) ** 2
	var quiet := int(cfg[V04].ticks) - 1           # 連續幾格以內還不用報
	var asks := excuse.is_valid()
	var step2 := float(cfg[V04].min_m) ** 2
	for p: AIProbe in w.probes():
		var body := p.body
		# 不在場：再出場時重新算。條件和 AIProbe.is_live() 一樣，寫開來省一次呼叫
		if body == null or not body.is_physics_processing() or (p.has_active and body.get(&"active") == false) \
				or (p.has_alive and body.get(&"alive") == false) or not body.is_inside_tree():
			p.track = null
			continue
		var k := p.track as Track
		if k == null or k.epoch != _epoch:
			k = Track.new()
			k.epoch = _epoch
			p.track = k
		var at := p.last_pos                       # 這一格剛取的樣
		if k.fresh or p.jumped_tick >= frame:      # 剛出場，或這一格宣告過瞬移
			k.calm_from = frame + 1
			k.anchor = at
		var calm := frame - k.calm_from
		var dirty := k.dirty
		if on0:
			var r := R.UNKNOWN if boxes == 0 else R.EXCUSED if calm < g0 else R.OK if box.has_point(at) or (boxes > 1 and _inside(at)) else R.BAD
			if r == R.BAD or dirty & 1:
				_step(w, p, k, 0, excuse, r)
			else:
				n[r] += 1
		if on1:
			if k.fresh or calm < g1:
				if dirty & 2:
					_step(w, p, k, 1, excuse, R.EXCUSED)
				else:
					n[4 + R.EXCUSED] += 1
			else:
				var d := at - k.prev
				var small := d.x * d.x + d.z * d.z <= jump2 and absf(d.y) <= jump_m
				if small and not dirty & 2:
					n[4] += 1
				else:
					_step(w, p, k, 1, excuse, R.OK if small or _jump_ok(w, p, k, delta) else R.BAD)
		if on2 and p.moves_by_itself:              # 玩家推著牆走很正常，只看 AI 角色
			var c := ph_base + p.slot * AIRing.PHASES
			var r := R.OK
			if p.slot < 0 or ph_seq[c] <= began:
				r = R.UNKNOWN
			else:
				var ask := ph_value[c]
				if ask.x * ask.x + ask.z * ask.z <= speed2 or calm < g2:
					r = R.EXCUSED
				else:
					var a := k.anchor
					if (at.x - a.x) * (at.x - a.x) + (at.z - a.z) * (at.z - a.z) < step2:
						r = R.BAD
			if r != R.BAD:
				k.anchor = at
			# 走路時每前進 min_m 才換一次 anchor，中間幾格都是 BAD：很常見，還不到要報就在這裡數完，結果和 _step 一樣
			if r == R.BAD:
				if k.stuck < quiet and not k.fired[2] and (not asks or String(excuse.call(p, V04)) == ""):
					k.stuck += 1
					n[9] += 1
				else:
					k.bad[2] = k.stuck
					_step(w, p, k, 2, excuse, r)
					k.stuck = k.bad[2]
			else:
				k.stuck = 0
				if dirty & 4:
					_step(w, p, k, 2, excuse, r)
				else:
					n[8 + r] += 1
		if on3 and not p.state_limits.is_empty():
			var s: Variant = body.get(p.state_field)
			if k.fresh or s != k.state:
				k.state = s
				k.state_t = 0.0
				var most: Variant = p.limits.get(s)
				if most == null:
					most = float(p.state_limits.get(p.named(p.state_field, s), INF))
					p.limits[s] = most
				k.state_max = most
			k.state_t += delta
			if k.state_t > k.state_max or dirty & 8:
				_step(w, p, k, 3, excuse, R.BAD if k.state_t > k.state_max else R.OK)
			else:
				n[12] += 1
		k.prev = at
		k.prev_v = p.last_vel
		k.fresh = false


func _inside(at: Vector3) -> bool:
	for b in bounds:
		if b.has_point(at):
			return true
	return false


## 水平、垂直分開比；該有的位移用「要求的速度、移動前後的速度」裡最大的（含擊退、衝刺），加上宣告的根運動
func _jump_ok(w: Node, p: AIProbe, k: Track, delta: float) -> bool:
	var m := _jump_max(w, p, k, delta)
	var d := p.last_pos - k.prev
	return Vector2(d.x, d.z).length() <= m.x and absf(d.y) <= m.y


## 這一格最多該位移多少：(水平, 垂直)
func _jump_max(w: Node, p: AIProbe, k: Track, delta: float) -> Vector2:
	var c: Dictionary = cfg[V03]
	var v := p.last_vel
	var ask: Vector3 = w.phase_value(p, AIProbe.Phase.MOTION_REQUESTED)
	var sh := maxf(maxf(Vector2(v.x, v.z).length(), Vector2(k.prev_v.x, k.prev_v.z).length()), Vector2(ask.x, ask.z).length())
	var sy := maxf(maxf(absf(v.y), absf(k.prev_v.y)), absf(ask.y))
	var want_h := sh * delta + Vector2(p.extra_motion.x, p.extra_motion.z).length()
	var want_y := sy * delta + absf(p.extra_motion.y)
	var snap := p.char_body.floor_snap_length if p.char_body else 0.0      # 上下台階會貼地
	return Vector2(maxf(float(c.min_m), want_h * float(c.times)), maxf(float(c.min_m), want_y * float(c.times)) + snap)


## 要報的時候才建的說明
func _detail(w: Node, p: AIProbe, k: Track, i: int) -> Dictionary:
	var c: Dictionary = cfg[RULES[i]]
	var at := p.last_pos
	match i:
		0:
			return {"pos": p.shown(at), "expected": "在關卡提供的合法範圍內"}
		1:
			var m := _jump_max(w, p, k, w.get_physics_process_delta_time())
			var d := at - k.prev
			if p.flat:
				return {"expected": "一格移動 <= %.1f 像素" % (m.x * AIProbe.px_per_m),
					"moved_px": Vector2(d.x, d.z).length() * AIProbe.px_per_m, "from": p.shown(k.prev), "to": p.shown(at)}
			return {"expected": "水平 <= %.3f 公尺、垂直 <= %.3f 公尺" % [m.x, m.y],
				"horizontal_m": Vector2(d.x, d.z).length(), "vertical_m": absf(d.y), "from": k.prev, "to": at}
		2:
			var ask: Vector3 = w.phase_value(p, AIProbe.Phase.DECISION_COMPLETED)
			if p.flat:
				return {"expected": "%d 格內前進 >= %.1f 像素" % [int(c.ticks), float(c.min_m) * AIProbe.px_per_m],
					"moved_px": AIProbe.to_px(at - k.anchor).length(), "asked_speed_pxps": AIProbe.to_px(ask).length(), "pos": p.shown(at)}
			return {"expected": "%d 格內前進 >= %.2f 公尺" % [int(c.ticks), float(c.min_m)],
				"moved_m": Vector2(at.x - k.anchor.x, at.z - k.anchor.z).length(), "asked_speed_mps": Vector2(ask.x, ask.z).length(), "pos": at}
	var s: Variant = p.named(p.state_field, k.state)
	return {"expected": "%s <= %.1f 秒" % [s, k.state_max], "state": s, "seconds": k.state_t, "pos": p.shown(at)}


func _step(w: Node, p: AIProbe, k: Track, i: int, excuse: Callable, r: int) -> void:
	var rule := RULES[i]
	var c: Dictionary = cfg[rule]
	if r == R.BAD and excuse.is_valid() and String(excuse.call(p, rule)) != "":
		r = R.EXCUSED
		if i == 2:
			k.anchor = p.last_pos
	_n[i * 4 + r] += 1
	if r != R.BAD:
		k.bad[i] = 0
		if r == R.OK:
			k.good[i] += 1
			if k.good[i] >= int(c.recovery):
				k.fired[i] = false
		if not k.fired[i]:
			k.dirty &= ~(1 << i)
		return
	k.dirty |= 1 << i
	k.good[i] = 0
	k.bad[i] += 1
	if k.bad[i] < int(c.ticks) or k.fired[i] or w.frame < k.next[i]:
		return
	k.fired[i] = true
	k.next[i] = w.frame + int(c.cooldown)
	fires[rule] += 1
	var data := _detail(w, p, k, i)
	data["bad_ticks"] = k.bad[i]
	data["severity"] = c.severity
	w.report(p.code, rule, "違反 %s：預期 %s" % [rule, data.expected], data)


## 給測試、報告看的統計
func stats() -> Dictionary:
	var out := {}
	for i in RULES.size():
		var r := RULES[i]
		out[String(r)] = {"fired": fires[r], "ok": _n[i * 4], "bad": _n[i * 4 + 1], "excused": _n[i * 4 + 2], "unknown": _n[i * 4 + 3]}
	return out
