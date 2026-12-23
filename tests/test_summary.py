# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""文字摘要的測試：python tests/test_summary.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import evidence  # noqa: E402

near = {"+x": [0.4, "Wall"], "-x": None, "+z": None, "-z": None, "up": None, "down": [0.0, "Floor"]}
spot = {"f": 5, "pos": [1.0, 0.0, 2.0], "inside": "", "near_m": near, "others": [{"code": "#P1", "pos": [0, 0, 0], "distance_m": 2.2, "between": "Wall"}]}


def doc(n: int) -> dict:
    """n 筆違規、很長的軌跡：一定會超過長度上限"""
    vio = [{"id": "v%d" % (k + 1), "rule": "RULE_%d" % (k % 4), "code": "#E%d" % k, "f": 100 + k, "t": 10.0 + k / 60,
            "expected": "a fairly long expectation, number %d" % k, "actual": {"pos": [k, 0.0, 0.0], "bad_ticks": 120}, "around": spot} for k in range(n)]
    frames = list(range(0, 1200, 4))
    track = {"label": "Dog", "frames": frames, "pos": [[f / 7.0, 0.0, 0.0] for f in frames], "vel": [[8.0, 0.0, 0.0]] * len(frames),
             "states": [{"f": 0, "t": 0.0, "mode": "x" * 60}], "first_seen": spot, "last_placed": {}}
    return {"schema_version": "0.3", "run": {"scenario": "s", "seed": 1, "physics_hz": 60, "state": "captured", "frame": 1200, "game_time": 20.0,
            "trigger": {"violation": "v1", "rule": "RULE_0", "code": "#E0", "f": 100, "t": 10.0},
            "scope": {"runs": 1, "same_rule_total": n, "same_rule_first": [], "not_covered": "其他位置沒有記錄"}},
            "observations": {"context": {}, "tracks": {"#E%d" % k: track for k in range(n)}}, "events": [], "violations": vio}


for n in (1, 3, 12, 30):
    s = evidence.summary(doc(n))
    assert len(s) <= evidence.MAX_CHARS + 30, (n, len(s))
    missing = [k for k in range(n) if "#E%d" % k not in s.split("第一次被記錄到")[0]]
    assert not missing, ("違規沒列出來", n, missing)
    for want in ("其他位置沒有記錄", "中間隔著 Wall", "+x 0.40 Wall", "違規那一刻"):
        assert want in s, (n, want)
old = doc(2)                                              # 舊格式沒有這些欄位，也要能讀
old["run"].pop("scope")
for v in old["violations"]:
    v.pop("around")
for t in old["observations"]["tracks"].values():
    t.pop("first_seen", None), t.pop("last_placed", None)
assert "碰撞體" not in evidence.summary(old)
print("ok")
