# Godot AI Watch

[English](README.md) | 繁體中文

一個 Godot 4 外掛：把遊戲跑起來時實際發生的事記下來，讓 AI 或人看得到事實。純 GDScript，不改引擎。長遠目標是做出一組小工具，幫人和 AI 一起做遊戲。

> **狀態：早期，記錄功能可以用。** 記錄器在兩款開發中的遊戲裡測過，也能裝進全新的 Godot 4.7.2 空專案。它抓得到沒有報錯的動態問題。**目前看不出它會提高 AI 修 bug 的成功率**（真 bug 盲測：沒證據 16/30、有證據 15/30）。詳見[實測結果](docs/results.zh-TW.md)。

## 我已經能用 godot-ai 讓 AI 操作 Godot 了，為什麼還要這個？

[godot-ai](https://pypi.org/project/godot-ai/1.0.0/) 這類 Godot MCP 工具解決的是 **AI 怎麼操作 Godot**：建節點、改腳本、跑遊戲、跑測試。這個專案解決的是另一件事：**人怎麼放心讓 AI 參與**做遊戲。

| godot-ai 這類工具 | 這個專案補上的 |
| --- | --- |
| AI 看到的是節點和屬性 | **觀測器**（AIProbe / AIWatch）把動態中的問題變成 AI 讀得懂的事件時間線和證據包（「第 312 格玩家卡牆」） |
| AI 能改場景和腳本 | （規劃中）**記錄**改了什麼，每次修改前建 Git 存檔點，能還原已提交的檔案 |
| AI 能跑你的測試 | （規劃中）每次修改後檢查，**偵測**測試檔有沒有被改 |
| AI 能改任何數值 | （規劃中）你標成 `@human` 的數值被改時**偵測並標出來** |
| 脈絡只存在一次對話裡 | （規劃中）變更報告和交接文件，換 AI 或換對話也接得上 |

它是**建在 godot-ai 之上，不是重做一套**。godot-ai 負責動手，這一層在外面記錄和回報；godot-ai 已經做得到的事，這裡直接用，不重寫。

**設計目標，還沒證實：AI 越強，這個外掛就越好用。** 目前沒有數據支持這句話。外掛負責如實記錄、讓 AI 查證據和做實驗；判斷交給 AI，不寫死在外掛裡。詳見 [premises.md](docs/premises.md) 第 10 條。

### 能做到什麼、不保證什麼

- 它**記錄**遊戲裡發生了什麼，不說原因，也不保證 AI 的修改是對的。
- （規劃中）還原只限**已經提交到 Git 的檔案**。專案以外的東西、沒提交過的修改都救不回來。
- （規劃中）鎖定是**偵測**鎖定的數值被改並標出來，不是讓 AI 改不了。
- **鎖數值不等於鎖手感。** 手感是很多數值、周圍的程式、動畫和幀率一起決定的；AI 可以完全沒動你鎖的跳躍高度，跳起來的感覺還是變了。大改之後要自己玩一次。

## 範例：沒有任何報錯的 bug

這是一款開發中的 3D 遊戲（文件裡叫「試驗遊戲 A」）實際遇到的：主角被敵人擠穿牆。沒有錯誤、沒有警告，遊戲照常跑。記錄器留下的是：

```text
牆在 z = 5.00
#P1  第 2913 格   z = 4.51   在房間裡
#P1  第 2918 格   z = 5.70   在牆外，之後往下掉
```

沒有修法時，整局跑 20 次有 2 次掉出地圖；修好後 30 次 0 次。專門重現的情境從 10/10 變成 0/20。這些數字的限制見[實測結果](docs/results.zh-TW.md)。

沒有這種記錄，唯一的線索只有「主角有時候會不見」。

## 想解決的問題

- AI 改完遊戲，人得自己開來玩才知道有沒有改壞。
- AI 看不到畫面，也看不出只在動態中出現的問題（卡牆、穿模、追擊發呆）。
- AI 會動到人調好的手感數值，或改測試讓自己通過。
- 換一個 AI 或換一次對話，專案脈絡就斷掉。

## 核心想法

- **AI 的輸入：** 先給事件時間線和短摘要，完整資料放在後面讓它查。場景的語意描述和標註截圖還在規劃。
- **AI 的輸出（規劃中）：** 記錄每一步改了什麼，動手前建 Git 存檔點，並回報影響範圍。
- **預設放手：** 檢查只警告不擋（見 [decisions.md](docs/decisions.md)）。
- **人負責品味：** 手感由人邊玩邊調。工具能在鎖定的數值被改時標出來，但手感有沒有變，只有玩了才知道。
- **一次做好一件事：** v0.1 只做執行證據記錄器，哪些做完、哪些沒做見 [roadmap.md](docs/roadmap.md)。

## 環境

- Godot 4.7.2 穩定版（標準版），GDScript
- 開發環境 Windows
- 2D（`Node2D`）只在最小範例和小測試裡跑過，還沒接過真的 2D 遊戲
- 預計整合的現成工具：godot-ai、gdUnit4、GDTuner（見 [sources.md](docs/sources.md)）

## 文件

| 檔案 | 內容 |
| --- | --- |
| [docs/results.zh-TW.md](docs/results.zh-TW.md) | 實測結果和限制 |
| [docs/design.md](docs/design.md) | 完整構想文件 |
| [docs/premises.md](docs/premises.md) | 已定下的前提 |
| [docs/decisions.md](docs/decisions.md) | 重要決定和理由 |
| [docs/roadmap.md](docs/roadmap.md) | v0.1–v0.4 範圍、驗收標準、A/B 對比基準 |
| [docs/v0.1-plan.md](docs/v0.1-plan.md) | v0.1 施工計畫（外部審查建議，API 是草稿） |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | 已查證的坑和對策 |
| [docs/sources.md](docs/sources.md) | 參考資料 |
| [docs/good-first-issues.md](docs/good-first-issues.md) | 適合第一次參與的題目 |
| [addons/ai_watch/](addons/ai_watch/) | 外掛本體：用法、規則、設定 |

## 快速開始

需要 Godot 4.7.2 標準版。其他版本沒測過。

1. 打開你的專案，或開一個空專案。
2. 下載這個倉庫。把 `addons/ai_watch/` 複製到專案的 `addons/` 底下，把 `examples/` 複製到專案最上層。
3. 回到 Godot，等它匯入完，再到「專案 → 專案設定 → 外掛」啟用 **Godot AI Watch**。它會加上 `AIWatch` 自動載入。
4. 打開 `examples/stuck_on_wall/stuck_on_wall.tscn`，按 **F6**。畫面上的膠囊想走到牆後面的球。
5. 約 5 秒後，畫面和輸出面板會出現 `Evidence saved: …`。JSON 檔在 `user://ai_evidence/`（「專案 → 開啟使用者資料夾」）。

**看證據：** 把 JSON 交給 AI，或印出短摘要（要有 Python 3）：

```
python tools/evidence.py summary 證據檔.json
```

也可以變成一個 HTML，用俯視圖和時間軸看（單檔、不連網）：

```
python tools/replay_view.py 證據檔.json
```

**用在自己的遊戲：** 在要觀察的物件底下加 `AIProbe` 節點，設定 `code`（例如 `#P1`），主角或頭目勾選 `important`。遊戲要呼叫哪些函式見 [addons/ai_watch](addons/ai_watch/README.md)；有些規則要遊戲提供資訊才會檢查。

外掛設計成在正式版（release）裡自動停用，還沒用匯出的遊戲實測過。

## 想一起做

目標是讓大家都能更方便地用 AI 開發遊戲。歡迎回報問題和提想法，見 [CONTRIBUTING.md](CONTRIBUTING.md)；適合第一次參與的題目在 [docs/good-first-issues.md](docs/good-first-issues.md)。

## 授權

這一版起採用 [Mozilla Public License 2.0](LICENSE)；`f2794f4` 和更早的版本仍是 Apache-2.0。簡單說：可以用在任何遊戲，也可以拿去賣；但改了這些檔案又發布出去，就要公開那些檔案的原始碼。以授權全文為準。

文件裡提到的第三方工具（godot-ai、gdUnit4、GDTuner 等）只放連結、沒有放進倉庫，各自保有原本的授權。
