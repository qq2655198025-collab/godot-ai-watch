# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""幀時間比較：同一個場景，AIWatch 開和關交錯跑很多次。

  python tools/frame_time.py --godot godot.exe --project 專案 --runs 8 -- res://tests/frame_time.tscn
  「--」後面是要跑的場景和給遊戲的參數；場景要印出 FRAMETIME 和 FRAMETIME_STATE（見 tests/frame_time.gd）

會開視窗。量的時候不要用電腦。第一對只當熱身，不算。
"""
import argparse
import re
import statistics as st
import subprocess
import sys


def one(a, on: bool) -> tuple[float, float, str]:
    scene = [x for x in a.rest if x.startswith("res://")]
    args = ([] if on else ["--no-aiwatch"]) + [x for x in a.rest if not x.startswith("res://") and x != "--"]
    cmd = [a.godot, "--fixed-fps", "60", "--disable-vsync", "--resolution", a.resolution, "--path", a.project] + scene + ["--"] + args
    out = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=600).stdout.decode("utf-8", "replace")
    m = re.search(r"FRAMETIME frames=\d+ mean_us=([\d.]+) p50_us=\d+ p99_us=(\d+)", out)
    s = re.search(r"FRAMETIME_STATE (.*?) probes=(\d+)", out)
    if not m or not s:
        sys.exit("沒有量到：\n" + out[-1500:])
    if (int(s[2]) > 0) != on:
        sys.exit("AIWatch 的開關沒有照要求：probes=%s，要求 %s" % (s[2], "開" if on else "關"))
    return float(m[1]), float(m[2]), s[1]


def main() -> None:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--godot", required=True)
    ap.add_argument("--project", default=".")
    ap.add_argument("--runs", type=int, default=8)
    ap.add_argument("--resolution", default="1280x720")
    ap.add_argument("rest", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    rows = []
    for k in range(a.runs + 1):
        order = (True, False) if k % 2 else (False, True)      # 先後輪流，免得總是同一邊先跑
        got = {on: one(a, on) for on in order}
        if got[True][2] != got[False][2]:
            sys.exit("開和關的模擬結果不同，不能比：%s / %s" % (got[True][2], got[False][2]))
        print("%s 關 平均 %.0f P99 %.0f｜開 平均 %.0f P99 %.0f 微秒" % ("熱身" if k == 0 else "%2d  " % k, *got[False][:2], *got[True][:2]), flush=True)
        if k:
            rows.append(got)
    for i, name in ((0, "平均"), (1, "P99")):
        off, on = [r[False][i] for r in rows], [r[True][i] for r in rows]
        diff = [y - x for x, y in zip(off, on)]
        sd = st.stdev(diff) / len(diff) ** 0.5 if len(diff) > 1 else 0.0
        print("%s：關 %.0f、開 %.0f，差 %+.0f 微秒（標準誤 %.0f）＝ %+.1f%%；佔 60 FPS 一幀 %.1f%%" % (
            name, st.mean(off), st.mean(on), st.mean(diff), sd, 100 * st.mean(diff) / st.mean(off), st.mean(diff) / 166.67))


if __name__ == "__main__":
    main()
