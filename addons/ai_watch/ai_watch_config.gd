# Copyright 2026 The ai-collab-engine contributors
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

class_name AIWatchConfig
extends Resource
## AIWatch 的設定（通用，不含任何遊戲專屬的門檻）。專案用的值在 res://ai_watch_config.tres（要自己建；沒有就用這裡的預設值）。

## 環形緩衝保留幾秒（以物理格數計算，60 格/秒 × 10 秒 ＝ 600 格）。平時只在記憶體，出事才寫檔。
@export var buffer_seconds := 10.0
## 一般物件（探針 important = false）的狀態欄位每秒記幾次；重要物件每個物理格都記。位置、速度一律每格記
@export var normal_hz := 15.0
## 出事之後再收幾秒才寫檔（最多 2 秒；程式結束時會提早寫出）
@export_range(0.0, 2.0) var post_capture_seconds := 2.0
## 遊戲狀態（血量、狀態機）平時每秒記幾次；「立刻補記」的欄位一變就記
@export var state_hz := 15.0
## 證據檔放哪裡。user:// 在哪：編輯器「專案 → 開啟使用者資料夾」
@export var evidence_dir := "user://ai_evidence"
## 同一條規則、同一個物件，幾秒內只寫一份證據
@export var evidence_cooldown := 10.0
## 證據檔裡，出事物件以外的物件：只收這個半徑（公尺）內的……
@export var evidence_radius := 15.0
## ……而且只收違規之前這幾秒到寫檔為止（遊戲時間）。重要物件不管多遠都收
@export var evidence_other_seconds := 2.0
## 記錄「周圍有什麼」時，往每個方向看多遠（公尺）；從物件原點往上 surround_height 的地方看出去
@export var surround_range := 5.0
@export var surround_height := 0.5
## 看哪些碰撞層；被觀測的物件自己一律不算
@export_flags_3d_physics var surround_mask := 0xFFFFFFFF
## 2D 遊戲：幾個像素當成 1 公尺。這份設定和規則裡的公尺門檻都照這個換算；證據裡 2D 物件一律寫像素。
## 用 2 的次方（32、64、128）換算才不會有誤差
@export var pixels_per_meter := 64.0
## 一次執行最多寫幾份證據
@export var max_evidence_per_run := 20
## 遊戲專屬的規則腳本（RefCounted，可有 setup/tick/reset/context 四個函式）
@export_file("*.gd") var rules_script := ""
## 要記在輸入時間軸上的動作；空的就記 InputMap 裡所有不是 ui_ 開頭的動作（最多 31 個）
@export var watched_actions: PackedStringArray = []

## 「應該在動卻沒動」（EXPECTED_MOTION_NOT_OBSERVED）：意圖是 EXPECTED 的物件，
## 最近 motion_window 秒的水平活動範圍小於 motion_min_displacement 公尺就報。
@export var motion_window := 2.0
@export var motion_min_displacement := 0.15
## 意圖剛變成 EXPECTED 之後，這幾秒不算（起步、轉身）
@export var motion_grace := 0.3
## 意圖多久沒重新回報就過期，變成 UNKNOWN（不檢查）
@export var intent_ttl := 0.5

## 四條契約（AIContracts）要蓋掉的預設值：規則名 → {"on", "severity", "grace", "ticks", "cooldown", "recovery", ...}
@export var contracts := {}
## 其他規則的嚴重程度（沒寫的是 WARNING）。沒指定目標的封存包只收 ERROR、CRITICAL
@export var severities := {"nan": "CRITICAL"}
## 封存包留失敗前幾格、失敗後幾格（不含失敗那格）；某條規則要不一樣就寫進 capsule_windows：規則名 → Vector2i(前, 後)
@export var capsule_window := Vector2i(480, 119)
@export var capsule_windows := {}

## 同時最多觀測幾個物件（環形緩衝預先配好這麼多欄）；滿了就讓已經死掉的讓位，再滿就不記並列在證據裡
@export var max_slots := 50
## 每個物件最多記幾個狀態欄位（含 observe 的）
@export var max_fields := 12
## 完整輸入紀錄的上限（錄製、封存用）：格數和記憶體，先到的算。超過就標 truncated，這份不能重播
@export var input_max_ticks := 216000
@export var input_max_mb := 16.0
