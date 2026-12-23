# addons/ai_watch

Godot 4.7.2, pure GDScript, 3D (`Node3D`) and 2D (`Node2D`). Code comments and rule messages are in Traditional Chinese.
支援 3D（`Node3D`）和 2D（`Node2D`）。程式註解和規則訊息是繁體中文。

| File / 檔案 | What it does / 做什麼 |
| --- | --- |
| `ai_probe.gd` | Put it under the object to watch / 掛在要觀察的物件底下 |
| `ai_watch.gd` | The `AIWatch` autoload: samples, keeps about 10 seconds in memory, writes evidence / 取樣、保留約 10 秒、寫證據檔 |
| `ai_contracts.gd` | Four built-in rules / 四條內建規則 |
| `ai_watch_config.gd` | Settings / 設定 |
| `ai_sweep.gd` / `.tscn` | Repeats one scenario from many positions, directions and seeds, and lists the failing ones / 同一個情境換多組位置、方向、種子，列出哪幾組失敗 |
| `ai_ring.gd` | Preallocated ring buffer / 預先配好的環形緩衝 |
| `ai_capsule.gd`, `ai_summary.gd` | Failure capsule (optional) / 失敗封存包（選用） |
| `ai_replay.gd`, `ai_input_*.gd` | Input recording and replay (optional) / 輸入錄製和重播（選用） |

## Use it from your game / 在遊戲裡使用

```gdscript
@onready var probe: AIProbe = $AIProbe

func _physics_process(_delta: float) -> void:
	if is_instance_valid(probe):        # release builds remove probes / 正式版會移除探針
		probe.expect_motion(chasing, target, &"chase")   # should it be moving now? / 現在應不應該在動
		probe.observe(&"door_open", door_open)           # your own value / 自己的觀測值
		probe.record_event(&"hit", {"by": "arrow"})      # something that just happened / 剛發生的事
```

```gdscript
AIWatch.save_evidence("why")                 # write now / 立刻寫
AIWatch.query("#P1", 2.0)                    # last 2 seconds / 最近 2 秒
AIWatch.add_rule(&"TOO_LOW", func(w, _delta):
	for p in w.probes():
		if p.last_pos.y < -20.0:
			w.report(p.code, &"TOO_LOW", "y < -20"))   # reports every frame until it stops / 沒停就每格都報
```

## What the evidence contains / 證據裡有什麼

Besides the track, events and violations, each watched object has the facts around it at three moments: when it was first recorded (`first_seen`), when the game last placed it directly (`last_placed`), and when a rule was broken (`violations[].around`). Each one gives the position, the nearest collider in each direction, and what stands between it and the nearest important objects. `run.scope` says how much this file covers: one run, these positions only.
除了軌跡、事件、違規，每個物件還有三個時刻的周圍：第一次被記錄到（`first_seen`）、最近一次被遊戲直接搬動（`last_placed`）、違規那一刻（`violations[].around`）。內容是位置、每個方向最近的碰撞體、和附近重要物件之間隔著什麼。`run.scope` 寫這份檔案涵蓋多少：一次執行、只有這些位置。

Format 0.3 only adds these fields to 0.2. / 格式 0.3 只比 0.2 多這些欄位。

## 2D

- Put `AIProbe` under a `Node2D`. Use `probe.mark_phase_2d(phase, Vector2)` and `AIWatch.contracts.bounds_2d = [Rect2(...)]`. / 用這兩個取代 3D 的寫法。
- Limits in the settings are in meters; `pixels_per_meter` (default 64) converts them. / 設定裡的門檻是公尺，用 `pixels_per_meter`（預設 64）換算。
- In evidence, 2D objects have `"dims": 2`, positions are `[x, y]` in pixels, and fields end in `_px` instead of `_m`. 3D objects are unchanged. / 證據裡 2D 物件有 `"dims": 2`，位置是 `[x, y]` 像素，欄位結尾是 `_px`。3D 物件不變。
- In your own rules, `p.last_pos` of a 2D object is in meters on the X–Z plane; use `p.shown(p.last_pos)` to get pixels. / 自己寫規則時，2D 物件的 `p.last_pos` 是公尺、放在 X–Z 平面；用 `p.shown()` 換成像素。
- Not supported in 2D: drawn (interpolated) positions, `extra_motion`. / 2D 沒有：畫面位置、`extra_motion`。

## Check a fix from many positions / 修好之後換位置檢查

A fix that passes at the reported position often fails somewhere else. / 在回報的位置通過，換個位置常常還是壞的。

```
godot --headless --fixed-fps 60 --path . res://addons/ai_watch/ai_sweep.tscn -- scene=res://level.tscn move=Enemy at="-3,1,0;-3,1,4" yaw=0,90,180,270 seeds=1-3 seconds=5 ring=1.5
```

It loads the scene again for each combination, moves the node there, and lists every combination that broke a rule. Exit code: 0 all passed, 1 something failed, 2 could not judge (for example, the start point is inside a wall). 2D positions are `at="x,y;x,y"`. If your game needs its own setup or its own check, call `AISweep.run()` from a script; see the top of `ai_sweep.gd`.
每組都重新載入場景、把節點搬過去，列出違反規則的組合。結束碼：0 全過、1 有失敗、2 不能判斷（例如起點在牆裡）。2D 的位置寫 `at="x,y;x,y"`。遊戲要自己開局或自己判斷，就在腳本裡呼叫 `AISweep.run()`，見 `ai_sweep.gd` 開頭。

## Rules / 規則

| Rule / 規則 | Reported when / 什麼時候報 | You must provide / 你要提供 |
| --- | --- | --- |
| `EXPECTED_MOTION_NOT_OBSERVED` | Expected to move, but stayed within 0.15 m for 2 s / 應該在動，2 秒內沒離開 0.15 公尺 | `expect_motion()` every frame / 每格呼叫 |
| `V01_OUT_OF_WORLD` | 3 frames outside the allowed area / 連續 3 格在範圍外 | `AIWatch.contracts.bounds = [AABB(...)]`（2D：`bounds_2d`） |
| `V03_UNEXPECTED_JUMP` | Moved much further in one frame than its speed allows / 一格的位移遠大於速度 | `probe.mark_discontinuity(&"teleport")` before real teleports / 真的瞬移前呼叫 |
| `V04_NO_PROGRESS` | Wants to move, no progress for 120 frames / 想走卻 120 格沒前進 | `probe.moves_by_itself = true`, `mark_phase(DECISION_COMPLETED, wanted_velocity)` |
| `V07_STATE_TIMEOUT` | Stayed in a state longer than declared / 狀態待超過宣告的上限 | `probe.state_limits` |

`V03` needs a body with its own velocity (`CharacterBody`, `RigidBody`). For other nodes the speed is computed from the movement itself, so a jump is not noticed. / `V03` 要物件有自己的速度；其他節點的速度是用位移算的，瞬移看不出來。

The V rules skip a body that has no `_physics_process` of its own. / V 開頭的規則會跳過自己沒有 `_physics_process` 的物件。

Rules state what was seen, not why. / 規則只說看到什麼，不說原因。

## Settings / 設定

Create an `AIWatchConfig` resource at `res://ai_watch_config.tres`. Without it, the defaults are used.
在 `res://ai_watch_config.tres` 建一個 `AIWatchConfig` 資源；沒有就用預設值。

## Capsule and replay / 封存包和重播

Arguments go after `--` / 參數放在 `--` 後面：

- `seed=1 capsule=C:/some/new_folder target=any`: writes one failure capsule for the first ERROR or CRITICAL. The game must call `AIWatch.mark_start(&"new_game")` when play begins. / 第一個 ERROR 或 CRITICAL 發生時寫一份封存包；遊戲開始時要呼叫 `mark_start`。
- `rec=`, `play=`, `inject=`: record and replay input. The player controller must take its input from `AIInputSource` and pass every frame to `AIWatch.record_input()`. There is no example for this yet. / 錄製和重播輸入；玩家控制器要改成從 `AIInputSource` 拿輸入，每格交給 `record_input()`。目前沒有範例。

## Before you share an evidence file / 分享證據檔之前

Evidence contains your project name, command-line arguments, object names and recorded values. Capsules also contain the CPU and operating system name. Check them first.
證據檔有專案名稱、啟動參數、物件名稱和記錄的值；封存包還有處理器和系統名稱。分享前先看過。
