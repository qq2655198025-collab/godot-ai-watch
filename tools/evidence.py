# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""證據檔（格式 v0.2、v0.3）的工具。

  python tools/evidence.py summary 證據.json          # 文字摘要（約 1,200 tokens），也寫成 證據.summary.md
  python tools/evidence.py state 證據.json "#P1" 2930  # 某物件某一格的狀態（JSON）
  python tools/evidence.py events 證據.json --code "#P1" --from 2900 --to 2940
  python tools/evidence.py violations 證據.json --rule V04_NO_PROGRESS
  python tools/evidence.py hypothesis 證據.json "路線穿過牆" --status proposed
  python tools/evidence.py hypothesis 證據.json --id h1 --status supported --note "拿掉牆就不再發生"
  python tools/evidence.py resolution 證據.json "改走門口" --commit abc123
  python tools/evidence.py verify 證據.json "修正後跑 30 次" --result NOT_REPRODUCED

規則：
- schema_version、run、observations、events、violations 是原始證據，這個工具不改；
  第一次寫推論時把原始區的雜湊記在 raw_sha256，之後每次都核對，對不上就拒絕。
- hypotheses 的狀態只能是 proposed / supported / rejected / confirmed，不寫信心分數。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

RAW = ("schema_version", "run", "observations", "events", "violations")
STATUSES = ("proposed", "supported", "rejected", "confirmed")
BEFORE, AFTER, STEP = 2.0, 1.0, 0.25          # 摘要：第一個異常前 2 秒、後 1 秒，每 0.25 秒一行
NEAR = 15.0                                    # 摘要裡「和誰的距離」只列這麼近的；都更遠就列最近的一個
VIO_CHARS = 700                                # 違規清單超過這麼長就改用每條規則一行
MAX_CHARS = 2400                               # 約 1,200 tokens（中文約 2 字 1 token）


def load(p: Path) -> dict:
    if p.is_dir():
        sys.exit("這個工具只讀證據 .json；封存包資料夾請直接看裡面的 summary.md")
    return json.loads(p.read_text(encoding="utf-8"))


def raw_hash(doc: dict) -> str:
    raw = {k: doc.get(k) for k in RAW}
    return hashlib.sha256(json.dumps(raw, ensure_ascii=False, sort_keys=True).encode("utf-8")).hexdigest()


def save_inference(p: Path, doc: dict) -> None:
    h = raw_hash(doc)
    if doc.get("raw_sha256") and doc["raw_sha256"] != h:
        sys.exit("原始證據（run/observations/events/violations）被改過，和 raw_sha256 對不上，拒絕寫入")
    doc["raw_sha256"] = h
    p.write_text(json.dumps(doc, ensure_ascii=False, indent="\t"), encoding="utf-8")


# ---------------------------------------------------------------- 查詢（純資料進出，之後包成 MCP 工具）

def state_at(doc: dict, code: str, frame: int) -> dict:
    """某物件在某一格（或之前最近一次取樣）的位置、速度、狀態欄位"""
    tr = doc.get("observations", {}).get("tracks", {}).get(code)
    if not tr:
        return {}
    ks = [k for k, f in enumerate(tr["frames"]) if f <= frame]
    if not ks:
        return {}
    k = ks[-1]
    st = {}
    for s in tr.get("states", []):
        if int(s.get("f", 0)) <= frame:
            st = s
    return {"code": code, "f": tr["frames"][k], "pos": tr["pos"][k], "vel": tr["vel"][k], "state": st}


def events_between(doc: dict, code: str = "", start: int = -1, end: int = 1 << 62) -> list:
    return [e for e in doc.get("events", []) if start <= int(e.get("f", 0)) <= end and (not code or e.get("code") == code)]


def violations(doc: dict, rule: str = "", code: str = "") -> list:
    return [v for v in doc.get("violations", []) if (not rule or v.get("rule") == rule) and (not code or v.get("code") == code)]


# ---------------------------------------------------------------- 摘要

def _v(a) -> str:
    if isinstance(a, list) and len(a) == 2:                 # 2D：像素
        return "(%.1f, %.1f)" % tuple(a)
    return "(%.2f, %.2f, %.2f)" % tuple(a) if isinstance(a, list) and len(a) == 3 else str(a)


def _merge(lines: list[tuple[float, str]]) -> list[str]:
    """連續重複的事件合併成一行"""
    out: list[str] = []
    prev, n, t0 = None, 0, 0.0
    for t, s in lines + [(0.0, None)]:
        if s == prev:
            n += 1
            continue
        if prev is not None:
            out.append("  %.2f  %s%s" % (t0, prev, "（×%d）" % n if n > 1 else ""))
        prev, n, t0 = s, 1, t
    return out


def _round(v):
    """只給摘要看的：原始檔是全精度"""
    if isinstance(v, float):
        return round(v, 3)
    if isinstance(v, list):
        return [_round(x) for x in v]
    if isinstance(v, dict):
        return {k: _round(x) for k, x in v.items() if k not in ("physics_tick", "render_frame", "sample_phase", "phase", "sample_sequence", "visual_pos", "phases")}
    return v


def _name(x: str) -> str:
    """沒取名的節點是「類別@(x, y, z)」：3D 摘要只留座標"""
    return re.sub(r"^\w+@\((-?[\d.]+), (-?[\d.]+), (-?[\d.]+)\)$", lambda m: "@(%.1f,%.1f,%.1f)" % tuple(map(float, m.groups())), x)


def _around(a: dict) -> list[str]:
    """周圍的事實：位置、六個方向的距離、和附近重要物件之間隔著什麼"""
    if not a or not a.get("pos"):
        return []
    flat = "near_px" in a
    unit = "像素" if flat else "公尺"
    near = a.get("near_px" if flat else "near_m", {})
    hit = "，".join("%s %.2f %s" % (k, v[0], _name(v[1])) for k, v in near.items() if v)
    none = "、".join(k for k, v in near.items() if v is None)
    out = ["  第 %s 格 %s%s" % (a.get("f"), _v(a["pos"]), "，在 %s 裡面" % _name(a["inside"]) if a.get("inside") else ""),
           "  碰撞體（方向、%s、哪一個）：" % unit + (hit or "無") + ("；沒碰到：" + none if none else "")]
    others = a.get("others", [])
    dist = "distance_px" if flat else "distance_m"
    for o in [o for o in others if o[dist] <= NEAR * (64 if flat else 1)] or others[:1]:
        out.append("  和 %s 距離 %.2f %s，中間%s" % (o["code"], o[dist], unit, "隔著 " + _name(o["between"]) if o["between"] else "沒有東西"))
    return out


def _violation_lines(vio: list) -> list[str]:
    """同一條規則、同樣的預期和實際值合併成一行；太長就每條規則一行、列出每個短碼（事件不能因為長度被截掉）"""
    groups: dict[tuple, list] = {}
    for v in vio:
        groups.setdefault((v.get("rule"), str(v.get("expected")), json.dumps(v.get("actual"), ensure_ascii=False, sort_keys=True)), []).append(v)
    out = []
    for (rule, exp, act), vs in groups.items():
        who = "、".join(sorted({"%s" % x.get("code") for x in vs}))
        ids = vs[0]["id"] if len(vs) == 1 else "%s…%s（%d 筆）" % (vs[0]["id"], vs[-1]["id"], len(vs))
        out.append("- %s %s %s 第 %s 格：預期 %s，實際 %s" % (ids, rule, who, vs[0].get("f"), exp or "-", act[:160]))
    if len("\n".join(out)) <= VIO_CHARS:
        return out
    out = []
    by: dict[str, dict[str, list]] = {}
    for v in vio:
        by.setdefault(str(v.get("rule")), {}).setdefault(str(v.get("code")), []).append(v.get("f"))
    for rule, who in by.items():
        out.append("- %s（%d 筆，短碼@第一次的格數）：%s" % (rule, sum(map(len, who.values())), "、".join(
            "%s@%s%s" % (c, fs[0], "×%d" % len(fs) if len(fs) > 1 else "") for c, fs in who.items())))
    return out


def summary(doc: dict) -> str:
    doc = _round({k: v for k, v in doc.items()})
    run = doc.get("run", {})
    vio = doc.get("violations", [])
    first = vio[0] if vio else None
    trig = run.get("trigger") or {}
    focus = trig.get("code") or run.get("focus") or (first or {}).get("code", "")
    t0 = float(trig.get("t", (first or {}).get("t", run.get("game_time", 0.0))))
    out = ["# 證據摘要（v%s）" % doc.get("schema_version", "?"),
           "情境 %s｜種子 %s｜物理 %s Hz｜%s｜第 %s 格 %.2f 秒" % (
               run.get("scenario") or "-", run.get("seed"), run.get("physics_hz"), run.get("state"),
               run.get("frame"), float(run.get("game_time", 0.0)))]
    if run.get("order_warnings"):
        out.append(("取樣順序警告：" + "；".join(run["order_warnings"]))[:200])
    ctx = doc.get("observations", {}).get("context", {})
    if ctx:
        out.append(("當時：" + "，".join("%s=%s" % (k, ctx[k]) for k in list(ctx)[:8]))[:200])
    scope = run.get("scope")
    if scope:
        out.append("範圍：1 次執行；%s 在這次執行共 %d 筆。%s。" % (trig.get("rule") or "違規", scope["same_rule_total"], scope["not_covered"]))
    out += ["", "## 違規（共 %d）" % len(vio)] + _violation_lines(vio)
    tracks = doc.get("observations", {}).get("tracks", {})
    tr = tracks.get(focus)
    hit = next((v for v in vio if v.get("id") == trig.get("violation")), first) or {}
    placed = (tr or {}).get("last_placed") or {}
    if placed.get("pos") == ((tr or {}).get("first_seen") or {}).get("pos"):   # 沒換地方：不重複印
        placed = {}
    for title, a in (("%s 第一次被記錄到" % focus, (tr or {}).get("first_seen")),
                     ("%s 最近一次被直接搬動（%s）" % (focus, placed.get("reason")), placed),
                     ("%s 違規那一刻" % focus, hit.get("around"))):
        ls = _around(a or {})
        if ls:
            out += ["", "## " + title] + ls
    body = []
    if tr:
        body += ["", "## %s（%s）%.1f 秒前到 %.1f 秒後" % (focus, tr.get("label", ""), BEFORE, AFTER)]
        nxt, prev, still = t0 - BEFORE, None, 0
        for k, t in enumerate(_times(tr)):
            if t < t0 - BEFORE or t > t0 + AFTER or t + 1e-6 < nxt:
                continue
            nxt = t + STEP
            row = (_v(tr["pos"][k]), _v(tr["vel"][k]))
            at = abs(t - t0) < STEP / 2
            if row == prev and not at:             # 沒變就不重複印
                still += 1
                continue
            if still:
                body.append("  （之後 %d 次取樣沒變）" % still)
            prev, still = row, 0
            body.append("  %.2f  格 %s  位置 %s  速度 %s%s" % (t, tr["frames"][k], *row, "  ←" if at else ""))
        if still:
            body.append("  （之後 %d 次取樣沒變）" % still)
        st = [s for s in tr.get("states", []) if t0 - BEFORE <= float(s.get("t", 0)) <= t0 + AFTER]
        if st:
            body.append("狀態變化：")
            prev = None
            for s in st:
                d = {k: v for k, v in s.items() if k not in ("f", "t")}
                if d != prev:
                    diff = d if prev is None else {k: v for k, v in d.items() if prev.get(k) != v}
                    body.append("  %.2f  %s" % (float(s["t"]), json.dumps(diff, ensure_ascii=False)[:140]))
                prev = d
    ev = [(float(e.get("t", 0)), "%s %s %s" % (e.get("code"), e.get("event"), json.dumps(e.get("data", {}), ensure_ascii=False)[:80]))
          for e in doc.get("events", []) if t0 - BEFORE <= float(e.get("t", 0)) <= t0 + AFTER]
    if ev:
        body += ["", "## 事件（前後）"] + _merge(ev)
    body += ["", "## 最終狀態"]
    order = [focus] + [c for c in tracks if c != focus][:5]
    for code in order:
        t = tracks.get(code, {})
        if not t.get("pos"):
            continue
        last = t["states"][-1] if t.get("states") else {}
        d = {k: v for k, v in last.items() if k not in ("f", "t")}
        body.append("- %s 格 %s 位置 %s %s" % (code, t["frames"][-1], _v(t["pos"][-1]), json.dumps(d, ensure_ascii=False)[:120]))
    if len(tracks) > len(order):
        body.append("- 另有 %d 個物件，看 JSON" % (len(tracks) - len(order)))
    for sec in ("hypotheses", "resolution", "verification"):
        if doc.get(sec):
            body += ["", "## %s" % sec, json.dumps(doc[sec], ensure_ascii=False)[:400]]
    text = "\n".join(out + body)
    if len(text) > MAX_CHARS:                      # 違規、範圍、周圍排在前面，截掉的是軌跡細節
        text = text[:MAX_CHARS] + "\n…（截斷，完整內容看 JSON）"
    return text


def _times(tr: dict) -> list[float]:
    """軌跡只有格數；用狀態列的 (格, 秒) 分段內插回遊戲時間（中途改變速會變斜率）"""
    import bisect
    st = sorted({int(s["f"]): float(s["t"]) for s in tr.get("states", []) if "f" in s}.items())
    if len(st) < 2:
        return [f / 60 for f in tr["frames"]]
    fs = [f for f, _ in st]
    out = []
    for f in tr["frames"]:
        k = min(max(bisect.bisect_right(fs, f), 1), len(st) - 1)
        (f0, t0), (f1, t1) = st[k - 1], st[k]
        out.append(t0 + (f - f0) * (t1 - t0) / (f1 - f0))
    return out


# ---------------------------------------------------------------- 主程式

def main() -> None:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")   # Windows 主控台預設不是 UTF-8
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("summary")
    a.add_argument("file")
    a.add_argument("--no-write", action="store_true")
    a = sub.add_parser("state")
    a.add_argument("file")
    a.add_argument("code")
    a.add_argument("frame", type=int)
    a = sub.add_parser("events")
    a.add_argument("file")
    a.add_argument("--code", default="")
    a.add_argument("--from", dest="start", type=int, default=-1)
    a.add_argument("--to", dest="end", type=int, default=1 << 62)
    a = sub.add_parser("violations")
    a.add_argument("file")
    a.add_argument("--rule", default="")
    a.add_argument("--code", default="")
    a = sub.add_parser("hypothesis")
    a.add_argument("file")
    a.add_argument("text", nargs="?", default="")
    a.add_argument("--id", default="")
    a.add_argument("--status", choices=STATUSES, default="proposed")
    a.add_argument("--note", default="")
    a = sub.add_parser("resolution")
    a.add_argument("file")
    a.add_argument("text")
    a.add_argument("--commit", default="")
    a = sub.add_parser("verify")
    a.add_argument("file")
    a.add_argument("text")
    a.add_argument("--result", required=True)
    args = ap.parse_args()
    p = Path(args.file)
    doc = load(p)
    if args.cmd in ("state", "events", "violations"):
        r = state_at(doc, args.code, args.frame) if args.cmd == "state" else \
            events_between(doc, args.code, args.start, args.end) if args.cmd == "events" else \
            violations(doc, args.rule, args.code)
        print(json.dumps(r, ensure_ascii=False))
        return
    if args.cmd == "summary":
        text = summary(doc)
        if not args.no_write:
            p.with_suffix(".summary.md").write_text(text, encoding="utf-8")
        print(text)
        return
    if args.cmd == "hypothesis":
        hs = doc.setdefault("hypotheses", [])
        if args.id:
            h = next((x for x in hs if x["id"] == args.id), None)
            if h is None:
                sys.exit("找不到假設 " + args.id)
            h["status"] = args.status
            if args.note:
                h.setdefault("notes", []).append(args.note)
        else:
            if not args.text:
                sys.exit("新假設要寫內容")
            h = {"id": "h%d" % (len(hs) + 1), "text": args.text, "status": args.status, "notes": [args.note] if args.note else []}
            hs.append(h)
        h["unverified"] = h["status"] != "confirmed"
        print("%s %s：%s" % (h["id"], h["status"], h["text"]))
    elif args.cmd == "resolution":
        doc["resolution"] = {"text": args.text, "commit": args.commit}
    elif args.cmd == "verify":
        doc.setdefault("verification", []).append({"text": args.text, "result": args.result})
    save_inference(p, doc)


if __name__ == "__main__":
    main()
