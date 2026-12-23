# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""replay_view.py 的自我檢查：python tests/test_replay_view.py（不用開 Godot）"""
import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import replay_view as rv  # noqa: E402

fail = 0


def ok(name, cond):
    global fail
    fail += not cond
    print("%s  %s" % ("ok  " if cond else "FAIL", name))


def data_of(html):
    a = html.index('type="application/json">') + len('type="application/json">')
    return json.loads(html[a:html.index("</script>", a)])


with tempfile.TemporaryDirectory() as d:
    p = Path(d) / "t.jsonl"
    rows = [{"tick": 1, "simulation": {"actor/a": [1, 0, 2, 0, 0, 0]}, "codes": {"actor/a": "#P1"}},
            {"tick": 2, "simulation": {"actor/a": [1.5, 9, 2, 0, 0, 0], "flat": [10, 20, 0, 0]}}]
    p.write_text("\n".join(json.dumps(r) for r in rows), encoding="utf-8")
    t = rv.from_trace(p)
ok("軌跡：永久 ID 換成短碼，3D 是 (x, z, 高)", t["#P1"] == {1: (1, 2, 0), 2: (1.5, 2, 9)})
ok("軌跡：2D 是 (x, y)", t["flat"] == {2: (10, 20, 0.0)})
doc = {"observations": {"tracks": {"#P1": {"frames": [1, 2], "pos": [[0, 0, 0], [1, 0, 1]]}}},
       "violations": [{"f": 2, "code": "#P1", "rule": "V03"}],
       "events": [{"f": 1, "code": "#P1", "event": "hurt"}, {"f": 2, "code": "#P1", "event": "violation", "rule": "V03"}]}
tr, m = rv.from_evidence(doc)
ok("證據：違規和事件都標出來，違規不重複", len(m) == 2 and sum(1 for x in m if not x.get("minor")) == 1)
got = data_of(rv.build(tr, m, [], "</script><b>名字", ""))
ok("標題裡的標籤不會跑出來", got["title"] == "</script><b>名字")
long = {"#P1": {i: (i, 0, 0) for i in range(1, 30001)}}
got = data_of(rv.build(long, [{"f": 12345, "code": "#P1", "text": "x"}], [], "t"))
ok("很長的會隔幾格取一筆，出事那格一定留著", len(got["t"]) <= rv.MAX_SAMPLES + 1 and 12345 in got["t"])
ok("每個角色的筆數和時間軸一樣長", len(got["e"][0]["p"]) == len(got["t"]))
try:
    rv.build({}, [], [], "t")
    ok("沒有位置紀錄要說", False)
except ValueError:
    ok("沒有位置紀錄要說", True)
print("REPLAY_VIEW fail=%d" % fail)
sys.exit(1 if fail else 0)
