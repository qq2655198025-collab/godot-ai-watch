# 已查證的坑和對策

查證日期 2026-12-20。標「未查證」的是我們找不到出處的說法。

## godot-ai

- **目前的 v4 要 Godot 4.7 以上。**（[README](https://raw.githubusercontent.com/hi-godot/godot-ai/main/README.md)）
- **有 `game_eval`，能在遊戲裡執行程式。** 它用你作業系統帳號的權限跑，所以只擋寫檔工具不夠；鎖定檔另外靠唯讀屬性、跑測試前比對雜湊、Git 提交前檢查。（[工具列表](https://raw.githubusercontent.com/hi-godot/godot-ai/main/docs/TOOLS.md)）
- **遙測預設開啟。** 設環境變數 `GODOT_AI_DISABLE_TELEMETRY=true` 關掉。它收工具呼叫的成功失敗和耗時，不收程式碼和檔案路徑。（[遙測說明](https://raw.githubusercontent.com/hi-godot/godot-ai/main/docs/TELEMETRY.md)）
- **`scene_save` 可能蓋掉在編輯器外面做的修改。** 問題還開著。（[#1427](https://github.com/hi-godot/godot-ai/issues/1427)，另見已關閉的 [#1057](https://github.com/hi-godot/godot-ai/issues/1057)）對策：同一個場景只用一種方式改；存檔前比對檔案有沒有被外部改過；每次動手前的 Git 提交讓被蓋掉的內容找得回來。
- **能不能讓多個 AI 同時連同一個編輯器：文件沒寫。** 所以只讓建造者連。
- 未查證：舊版 v3.2.5 支援 Godot 4.5/4.6。

## gdUnit4

以下來自[第三方實測](https://ziva.sh/blogs/godot-gut-gdunit4-simulate-input)（gdUnit4 6.2.3），官方文件沒寫：

- 無畫面模式不加 `--ignoreHeadlessMode` 會以代碼 103 結束。
- 無畫面時點 UI 按鈕無效，要開視窗。
- `simulate_frames` 算的是格數不是秒數。
- 一次按放的模擬按鍵可能被物理格漏接，要改成按住、等待、放開。

## GDTuner

- 標的是 Godot 4.3，在 4.7.2 上要先試。F12 開面板。（[資源頁](https://www.godotengine.org/asset-library/asset/4969)）
- 「Bake to Source」會直接改寫 .gd 裡的預設值。對策：烘回目標改成鎖定的 .tres；沒有這個設定就寫一個小轉接器（未查證有沒有這個設定）。
- 跑 gdUnit4 測試時跳過它的面板初始化。

## Godot 本身

- 無畫面模式不能截圖，截圖要開視窗（Windows 上直接開真視窗）。
- 物理只在同一台電腦上大致一致，比對位置要允許誤差（例如 0.02 公尺），再加狀態判斷。
- 退回只改磁碟，編輯器記憶體和檔案編號（UID）快取還是舊的；退回後要強制重新載入場景並重掃檔案。
- 內建的物理格數不會歸零，觀測器要用自己的計數器。
- 自動載入腳本換場景時不會重置，每個測試開始前要還原。

## 觀測器（AIProbe）

- 每個探針自己跑每格邏輯、每格新建字典，物件一多會抖動 → 集中一個收集器、預先配置緩衝。
- 探針比狀態機先更新會錄到錯位資料 → 收集器的處理順序排最後。
- 物件被刪掉，存在它身上的緩衝也沒了 → 緩衝放在收集器。
- 存到節點、陣列、字典的參考，寫檔時全變成最新值 → 只存純值。
- 遊戲當掉或無窮迴圈時，記憶體緩衝寫不出來 → 靠 Godot 紀錄檔和試玩時間上限。
- 不報錯的問題（追擊發呆、卡樓梯、攻擊穿牆）要自己定義異常條件，不然不會觸發寫檔。

## AI 行為

- 改測試讓自己通過 → 測試檔唯讀。
- 改遊戲邏輯寫特例湊測試 → 審查者看程式差異；Bot 每次換路線、出生點和種子。
- 一直修不好越改越壞 → 3 次就停，退回並給人失敗簡報。
