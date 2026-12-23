# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AISummary
extends RefCounted
## 封存包的 summary.json（固定格式，給 AI 先看的一頁）和由它產生的 summary.md。
## 只寫量到的事實，不寫根因。最多 3 層；數字的單位寫在欄位名；不知道就寫 null，不寫 0。
## 欄位順序固定：identity、failure、reproduction、timeline、key_metrics、divergence、evidence_refs、coverage、integrity。
## 重播驗證的結果另存 derived/verification_NNN.json，不回頭改這份。

const TIMELINE_MAX := 14
const LAST_LINE := "Diagnosis: Not established."


## v：目標違規；info：manifest 的 failure；ev：AIWatch.export_records()；env：environment.json；inputs：[第一格, 最後一格]
static func build(id: String, v: Dictionary, info: Dictionary, ev: Dictionary, env: Dictionary, inputs: Array) -> Dictionary:
	var hit := int(info.physics_tick)
	var ent := {}
	for e: Dictionary in ev.entities.entities:
		if e.code == info.code:
			ent = e
	var rows: Array = []                           # 出事物件每格一筆
	for ln: String in ev.observations:
		if ln.contains("\"GAMEPLAY_TICK_END\""):
			var o: Dictionary = JSON.parse_string(ln)
			if int(o.entity) == int(ent.get("entity", -1)):
				rows.append(o)
	var first: int = ev.window[0]
	var last: int = ev.window[1]
	var run: Dictionary = ev.run.run
	var d := {}
	d["identity"] = {"capsule_id": id, "schema_version": AICapsule.SCHEMA, "project": run.project, "version": run.version, "engine": run.engine,
		"scenario": run.scenario, "args": " ".join(PackedStringArray(run.args)), "seed": run.seed, "physics_hz": run.physics_hz, "created": run.created}
	var at := _row(rows, hit)
	d["failure"] = {"rule": info.rule, "severity": info.severity, "code": info.code, "persistent_id": info.persistent_id,
		"kind": ent.get("label"), "tick": hit, "time_s": _r(v.get("t")), "expected": str(v.get("expected", "")), "actual": _short(v.get("actual")),
		"position_m": _rv(at.get("sim")), "velocity_mps": _rv(at.get("vel")), "state": _short(_state_before(rows, hit)),
		"around": _around(v.get("around")), "first_seen": _around(ent.get("first_seen"))}
	d["reproduction"] = {"status": "unknown", "runs": null, "reproduced": null, "results": "derived/verification_*.json",
		"command": "godot --headless --fixed-fps 60 --path . -- inject=<封存包資料夾> seed=%s（遊戲要接上 mark_start 和 AIReplay.make_source）" % run.seed}
	d["timeline"] = _timeline(rows, ev, info, hit)
	d["key_metrics"] = _metrics(rows, hit)
	d["divergence"] = {"status": "unknown", "first_different_tick": null, "max_position_error_m": null, "results": "derived/verification_*.json"}
	var refs: Array = [_ref("violation", "violations.json", hit, hit, true), _ref("trajectory", "observations.jsonl", first, last, not rows.is_empty())]
	for eid: String in v.get("event_ids", []):
		for ln: String in ev.events:
			var e: Dictionary = JSON.parse_string(ln)
			if e.id == eid:
				refs.append(_ref("event " + eid, "events.jsonl", int(e.f), int(e.f), int(e.f) >= first))
	if refs.size() > 8:
		refs = refs.slice(0, 8)
	d["evidence_refs"] = refs
	d["coverage"] = {"inputs_ticks": inputs, "world_digest_ticks": [1, ev.digest.count], "observations_ticks": [first, last],
		"wanted_ticks": [maxi(1, hit - int(info.pre_ticks_wanted)), hit + int(info.post_ticks_wanted)],
		"events_ticks": ev.event_ticks, "state_fields_every_ticks": 1 if ent.get("important", false) else run.normal_every,
		"entities_in_observations": info.code if info.trimmed else "all",
		"not_recorded": ["動畫和骨架", "導航路徑點", "碰撞接觸點", "其他物件的畫面位置", "音效", "觀測範圍之前的位置（只有世界摘要）"]}
	d["integrity"] = {"inputs_complete": info.error == "", "inputs_sha256": info.inputs_sha256, "world_digest_at_failure": info.digest_at_failure,
		"digest_algorithm": ev.digest.algorithm, "trimmed": info.trimmed, "identity_conflicts": ev.entities.identity_conflicts.size(),
		"objects_not_recorded": ev.entities.slots_exhausted, "sampling_order_warnings": run.order_warnings.size(),
		"interpolation": env.settings.get("physics/common/physics_interpolation"), "checksums": "checksums.json"}
	return d


static func _ref(what: String, file: String, from: int, to: int, there: bool) -> Dictionary:
	return {"what": what, "file": file, "from_tick": from, "to_tick": to, "available": there, "needs_recapture": not there}


static func _row(rows: Array, tick: int) -> Dictionary:
	for o: Dictionary in rows:
		if int(o.tick) == tick:
			return o
	return {}


static func _state_before(rows: Array, tick: int) -> Variant:
	var s: Variant = null
	for o: Dictionary in rows:
		if int(o.tick) > tick:
			break
		s = o.get("state", s)
	return s


## 出事物件的狀態變化、事件、所有違規，照先後；太多就留離失敗最近的
static func _timeline(rows: Array, ev: Dictionary, info: Dictionary, hit: int) -> Array:
	var out: Array = []
	var prev := {}
	for o: Dictionary in rows:
		if not o.has("state"):
			continue
		var diff := PackedStringArray()
		for k: String in o.state:
			if prev.has(k) and prev[k] != o.state[k] and (o.state[k] is String or o.state[k] is bool):
				diff.append("%s %s→%s" % [k, prev[k], o.state[k]])
		prev = o.state
		if not diff.is_empty():
			out.append({"tick": int(o.tick), "code": info.code, "what": "state", "detail": ", ".join(diff)})
	for ln: String in ev.events:
		var e: Dictionary = JSON.parse_string(ln)
		if e.code == info.code and int(e.f) >= int(ev.window[0]):
			out.append({"tick": int(e.f), "code": e.code, "what": String(e.event), "detail": _short(e.get("data"))})
	for v: Dictionary in ev.violations:
		if int(v.f) >= int(ev.window[0]):
			out.append({"tick": int(v.f), "code": v.code, "what": "violation " + String(v.rule), "detail": str(v.expected)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return absi(a.tick - hit) < absi(b.tick - hit) or (absi(a.tick - hit) == absi(b.tick - hit) and a.what < b.what))
	out = out.slice(0, TIMELINE_MAX)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.tick < b.tick or (a.tick == b.tick and a.what < b.what))
	return out


static func _metrics(rows: Array, hit: int) -> Dictionary:
	var m := {"speed_at_failure_mps": null, "max_speed_before_mps": null, "max_step_before_m": null, "max_step_tick": null,
		"path_before_m": null, "displacement_before_m": null, "lowest_y_m": null, "observed_ticks_before": null, "observed_ticks_after": null}
	if rows.is_empty():
		return m
	var top := 0.0
	var step := 0.0
	var step_at: Variant = null
	var path := 0.0
	var low := INF
	var before := 0
	var prev: Variant = null
	var a := Vector3.ZERO
	var z := Vector3.ZERO
	for o: Dictionary in rows:
		var flat: bool = o.sim.size() == 2                # 2D：單位是像素
		var p := Vector3(o.sim[0], o.sim[1], 0.0 if flat else o.sim[2])
		if flat:
			m["unit"] = "px"
		else:
			low = minf(low, p.y)
		if int(o.tick) > hit:
			continue
		if before == 0:
			a = p
		before += 1
		z = p
		var sp := Vector3(o.vel[0], o.vel[1], 0.0 if flat else o.vel[2]).length()
		top = maxf(top, sp)
		if int(o.tick) == hit:
			m.speed_at_failure_mps = _r(sp)
		if prev != null:
			var s := p.distance_to(prev)
			path += s
			if s > step:
				step = s
				step_at = int(o.tick)
		prev = p
	m.lowest_y_m = _r(low) if low != INF else null
	m.observed_ticks_before = maxi(before - 1, 0)
	m.observed_ticks_after = rows.size() - before
	if before > 0:
		m.max_speed_before_mps = _r(top)
		m.displacement_before_m = _r(a.distance_to(z))
	if before > 1:
		m.max_step_before_m = _r(step)
		m.max_step_tick = step_at
		m.path_before_m = _r(path)
	return m


static func _r(v: Variant) -> Variant:
	return snappedf(v, 0.001) if v is float and is_finite(v) else v


static func _rv(v: Variant) -> Variant:
	return (v as Array).map(_r) if v is Array else null


## 周圍的一行說法
static func _around(a: Variant) -> Variant:
	if not a is Dictionary or (a as Dictionary).is_empty():
		return null
	var o := PackedStringArray(["tick %d" % int(a.f), "pos %s" % [_rv(a.pos)]])
	if a.inside != "":
		o.append("inside %s" % a.inside)
	var unit := "m" if a.has("near_m") else "px"
	var near: Dictionary = a["near_" + unit]
	for k: String in near:
		var h: Variant = near[k]
		o.append("%s %s" % [k, "none" if h == null else "%.2f %s %s" % [h[0], unit, h[1]]])
	for x: Dictionary in a.others:
		o.append("%s %.2f %s, between: %s" % [x.code, x["distance_" + unit], unit, x.between if x.between != "" else "nothing"])
	return "; ".join(o)


static func _short(v: Variant) -> Variant:
	if v == null:
		return null
	if v is Dictionary:
		var out := PackedStringArray()
		for k: String in v:
			out.append("%s=%s" % [k, _rv(v[k]) if v[k] is Array else _r(v[k])])
		return ", ".join(out)
	return str(_r(v))


## 由 summary.json 的內容產生，不另外找資料
static func to_md(d: Dictionary) -> String:
	var o := PackedStringArray(["# %s：%s %s" % [d.identity.capsule_id, d.failure.rule, d.failure.code], ""])
	for sec: String in ["identity", "failure", "reproduction"]:
		o.append("## " + sec)
		o.append(_flat(d[sec]))
	o.append("## timeline")
	for t: Dictionary in d.timeline:
		o.append("- tick %d %s %s%s" % [t.tick, t.code, t.what, "：" + str(t.detail) if t.detail not in [null, ""] else ""])
	if d.timeline.is_empty():
		o.append("- （這段時間沒有事件）")
	o.append("## key_metrics")
	o.append(_flat(d.key_metrics))
	o.append("## divergence")
	o.append(_flat(d.divergence))
	o.append("## evidence_refs")
	for r: Dictionary in d.evidence_refs:
		o.append("- %s：%s tick %d–%d%s" % [r.what, r.file, r.from_tick, r.to_tick, "（已不在緩衝，要重新擷取）" if r.needs_recapture else ""])
	for sec: String in ["coverage", "integrity"]:
		o.append("## " + sec)
		o.append(_flat(d[sec]))
	o.append("")
	o.append(LAST_LINE)
	return "\n".join(o) + "\n"


static func _flat(d: Dictionary) -> String:
	var o := PackedStringArray()
	for k: String in d:
		o.append("%s=%s" % [k, "unknown" if d[k] == null else str(d[k])])
	return "- " + "; ".join(o)
