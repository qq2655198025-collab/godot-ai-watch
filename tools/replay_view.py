# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""把一段軌跡變成一個 HTML 檔：俯視圖、可以拖的時間軸、標出出事的格子。單檔、不連網。

  python tools/replay_view.py 證據檔.json [-o 輸出.html]
  python tools/replay_view.py 軌跡.jsonl [-o 輸出.html] [--marks 標記.json] [--rects 房間.json]

軌跡是遊戲用 trace=檔案 寫的 JSONL；證據檔是 ai_evidence/ 裡的。
標記：[{"f": 格數, "code": 短碼, "text": 說明}]；房間：[{"name": 名字, "r": [x0, z0, x1, z1]}]。
"""
import argparse
import json
import math
import os
import sys

MAX_SAMPLES = 8000        # 太長就隔幾格取一筆，檔案才開得動
HZ = 60


def from_trace(path):
    """{短碼: {格數: (x, z, y)}}；舊的軌跡沒寫短碼，就用永久 ID"""
    out, codes = {}, {}
    with open(path, encoding="utf-8") as f:
        for ln in f:
            if not ln.strip():
                continue
            d = json.loads(ln)
            codes.update(d.get("codes", {}))
            for k, v in d["simulation"].items():
                k = codes.get(k, k)
                flat = len(v) in (2, 4)
                out.setdefault(k, {})[d["tick"]] = (v[0], v[1], 0.0) if flat else (v[0], v[2], v[1])
    return out


def from_evidence(doc):
    out, marks = {}, []
    for code, t in doc["observations"]["tracks"].items():
        flat = t.get("dims") == 2
        out[code] = {f: ((p[0], p[1], 0.0) if flat else (p[0], p[2], p[1])) for f, p in zip(t["frames"], t["pos"])}
    for v in doc.get("violations", []):
        marks.append({"f": v["f"], "code": v.get("code", ""), "text": v.get("rule", "")})
    for e in doc.get("events", []):
        if e.get("event") and e.get("f") is not None and not e.get("rule"):
            marks.append({"f": e["f"], "code": e.get("code", ""), "text": str(e["event"]), "minor": True})
    return out, marks


def build(tracks, marks, rects, title, note=""):
    ticks = sorted({t for tr in tracks.values() for t in tr})
    if not ticks:
        raise ValueError("沒有任何位置紀錄")
    step = max(1, math.ceil(len(ticks) / MAX_SAMPLES))
    keep = {m["f"] for m in marks}
    ticks = [t for i, t in enumerate(ticks) if i % step == 0 or t in keep]
    ents = []
    for name in sorted(tracks):
        tr = tracks[name]
        ents.append({"n": name, "p": [[round(c, 2) for c in tr[t]] if t in tr else None for t in ticks]})
    data = {"title": title, "note": note, "hz": HZ, "t": ticks, "e": ents,
            "m": sorted(marks, key=lambda m: m["f"]), "r": rects}
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")
    return PAGE.replace("/*DATA*/", text)


PAGE = r"""<!DOCTYPE html>
<html lang="zh-Hant"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>重播</title>
<style>
:root{--bg:#14171c;--fg:#e6e3da;--dim:#8e939b;--line:#343a44;--hot:#ff6b57;--acc:#e8ba66}
*{box-sizing:border-box}
body{margin:0;height:100vh;display:flex;flex-direction:column;background:var(--bg);color:var(--fg);font:14px/1.5 "Noto Sans TC","Microsoft JhengHei",system-ui,sans-serif}
header{padding:8px 16px;border-bottom:1px solid var(--line)}h1{font-size:16px;margin:0}#note{color:var(--dim)}
main{flex:1;display:flex;min-height:0}#map{flex:1;min-width:0;position:relative}canvas{display:block;width:100%;height:100%}
#side{width:270px;overflow:auto;border-left:1px solid var(--line);padding:8px}
#side h2{font-size:13px;color:var(--dim);margin:8px 4px 4px}
#side button{display:block;width:100%;text-align:left;margin:2px 0}
#marks button.on{border-color:var(--hot);color:var(--hot)}
footer{border-top:1px solid var(--line);padding:8px 16px}
#bar{position:relative;height:30px}#bar input{width:100%;margin:12px 0 0;accent-color:var(--acc)}
#ticks i{position:absolute;top:0;width:3px;height:12px;margin-left:-1px;background:var(--hot)}#ticks i.minor{background:var(--dim);height:7px;top:5px;width:2px}
.row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
button,select{background:#20252d;color:var(--fg);border:1px solid var(--line);border-radius:4px;padding:4px 10px;font:inherit;cursor:pointer}
button:hover{border-color:var(--acc)}:focus-visible{outline:2px solid var(--acc);outline-offset:1px}
#now{font-variant-numeric:tabular-nums;min-width:190px}
@media(max-width:700px){#side{width:150px}}
</style></head><body>
<header><h1 id="h"></h1><div id="note"></div></header>
<main><div id="map"><canvas id="c"></canvas></div><div id="side"><h2>出事的格子</h2><div id="marks"></div><h2>角色（點一下跟著他）</h2><div id="ents"></div></div></main>
<footer><div id="bar"><div id="ticks"></div><input id="s" type="range" min="0" value="0" aria-label="時間軸"></div>
<div class="row"><button id="play">播放</button><button id="b1" title="左方向鍵">上一格</button><button id="f1" title="右方向鍵">下一格</button>
<select id="sp" aria-label="速度"><option value=".25">0.25 倍</option><option value="1" selected>1 倍</option><option value="4">4 倍</option></select>
<button id="fit">看全部</button><span id="now"></span></div></footer>
<script id="d" type="application/json">/*DATA*/</script>
<script>
const D=JSON.parse(document.getElementById('d').textContent),$=i=>document.getElementById(i),cv=$('c'),g=cv.getContext('2d');
$('h').textContent=D.title;$('note').textContent=D.note;document.title=D.title;
let i=0,playing=false,follow=-1,view=null,last=0,acc=0;const N=D.t.length;$('s').max=N-1;
const idx=f=>{let a=0,b=N-1;while(a<b){const m=(a+b+1)>>1;D.t[m]<=f?a=m:b=m-1}return a};
const hue=k=>`hsl(${(k*67+35)%360} 70% 65%)`;
D.m.forEach((m,k)=>{const x=document.createElement('i');x.style.left=(idx(m.f)/Math.max(N-1,1)*100)+'%';if(m.minor)x.className='minor';x.title=m.text;$('ticks').append(x);
 if(!m.minor){const b=document.createElement('button');b.textContent=`第 ${m.f} 格　${m.code}　${m.text}`;b.dataset.f=m.f;b.onclick=()=>{follow=D.e.findIndex(e=>e.n===m.code||e.n===m.id);stop();go(idx(m.f))};$('marks').append(b)}});
if(!$('marks').children.length)$('marks').textContent='沒有';
D.e.forEach((e,k)=>{const b=document.createElement('button');b.textContent=e.n;b.style.color=hue(k);b.onclick=()=>{follow=follow===k?-1:k;draw()};$('ents').append(b)});
function fit(){let a=1e9,b=1e9,c=-1e9,d=-1e9;const add=(x,z)=>{a=Math.min(a,x);b=Math.min(b,z);c=Math.max(c,x);d=Math.max(d,z)};
 D.e.forEach(e=>e.p.forEach(p=>p&&add(p[0],p[1])));const w=cv.clientWidth,h=cv.clientHeight,s=Math.min(w/(c-a+4),h/(d-b+4));view={x:(a+c)/2,z:(b+d)/2,s};follow=-1;draw()}
function draw(){const r=devicePixelRatio||1,w=cv.clientWidth,h=cv.clientHeight;if(cv.width!==w*r||cv.height!==h*r){cv.width=w*r;cv.height=h*r}
 g.setTransform(r,0,0,r,0,0);g.clearRect(0,0,w,h);const fp=follow>=0&&D.e[follow].p[i];if(fp){view.x=fp[0];view.z=fp[1]}
 const X=x=>w/2+(x-view.x)*view.s,Z=z=>h/2+(z-view.z)*view.s;g.font='12px sans-serif';g.lineWidth=1;
 D.r.forEach(q=>{const[a,b,c,d]=q.r;g.fillStyle='#1c2129';g.strokeStyle='#3b4350';g.fillRect(X(a),Z(b),(c-a)*view.s,(d-b)*view.s);g.strokeRect(X(a),Z(b),(c-a)*view.s,(d-b)*view.s)});
 g.fillStyle='#6d7480';D.r.forEach(q=>g.fillText(q.name,X(q.r[0])+4,Z(q.r[1])+14));
 const hot=new Set(D.m.filter(m=>!m.minor&&Math.abs(m.f-D.t[i])<=30).map(m=>m.code));
 D.e.forEach((e,k)=>{const p=e.p[i];g.strokeStyle=hue(k);g.globalAlpha=.55;g.beginPath();let on=false;for(let j=Math.max(0,i-120);j<=i;j++){const q=e.p[j];if(!q){on=false;continue}on?g.lineTo(X(q[0]),Z(q[1])):g.moveTo(X(q[0]),Z(q[1]));on=true}g.stroke();g.globalAlpha=1;
  if(!p)return;g.fillStyle=hue(k);g.beginPath();g.arc(X(p[0]),Z(p[1]),follow===k?7:5,0,7);g.fill();if(hot.has(e.n)){g.strokeStyle='#ff6b57';g.lineWidth=2;g.beginPath();g.arc(X(p[0]),Z(p[1]),13,0,7);g.stroke();g.lineWidth=1}
  g.fillText(e.n.split('/').pop()+(Math.abs(p[2])>1.5?` 高 ${p[2].toFixed(1)}`:''),X(p[0])+9,Z(p[1])-7)});
 $('now').textContent=`第 ${D.t[i]} 格（${(D.t[i]/D.hz).toFixed(2)} 秒）`;$('s').value=i;
 document.querySelectorAll('#marks button').forEach(b=>b.classList.toggle('on',+b.dataset.f===D.t[i]))}
function go(n){i=Math.max(0,Math.min(N-1,n));draw()}
function stop(){playing=false;$('play').textContent='播放'}
$('play').onclick=()=>{playing=!playing;$('play').textContent=playing?'暫停':'播放';if(playing&&i>=N-1)i=0;last=performance.now();acc=0;if(playing)requestAnimationFrame(run)};
function run(t){if(!playing)return;acc+=(t-last)/1000*D.hz*+$('sp').value;last=t;const at=D.t[i]+acc,n=idx(at);if(n>i){acc=at-D.t[n];go(n)}if(i>=N-1)return stop();requestAnimationFrame(run)}
$('s').oninput=e=>{stop();go(+e.target.value)};$('b1').onclick=()=>{stop();go(i-1)};$('f1').onclick=()=>{stop();go(i+1)};$('fit').onclick=fit;
addEventListener('keydown',e=>{if(e.target.tagName==='SELECT'||e.target.id==='s')return;if(e.key==='ArrowLeft')$('b1').click();else if(e.key==='ArrowRight')$('f1').click();else if(e.key===' '&&e.target.tagName!=='BUTTON'){e.preventDefault();$('play').click()}});
cv.addEventListener('wheel',e=>{e.preventDefault();view.s*=e.deltaY<0?1.2:1/1.2;draw()},{passive:false});
let drag=null;cv.onpointerdown=e=>{drag=[e.clientX,e.clientY];follow=-1;cv.setPointerCapture(e.pointerId)};cv.onpointermove=e=>{if(!drag)return;view.x-=(e.clientX-drag[0])/view.s;view.z-=(e.clientY-drag[1])/view.s;drag=[e.clientX,e.clientY];draw()};cv.onpointerup=()=>drag=null;
addEventListener('resize',draw);fit();
</script></body></html>
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file")
    ap.add_argument("-o", "--out", default="")
    ap.add_argument("--marks", default="")
    ap.add_argument("--rects", default="")
    a = ap.parse_args()
    marks, rects = [], []
    if a.file.endswith(".jsonl"):
        tracks = from_trace(a.file)
    else:
        tracks, marks = from_evidence(json.load(open(a.file, encoding="utf-8")))
    if a.marks:
        marks += json.load(open(a.marks, encoding="utf-8"))
    if a.rects:
        rects = json.load(open(a.rects, encoding="utf-8"))
    out = a.out or os.path.splitext(a.file)[0] + ".html"
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(build(tracks, marks, rects, "重播：" + os.path.basename(a.file)))
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
