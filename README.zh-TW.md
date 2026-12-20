# Godot AI Watch

[English](README.md) | 繁體中文

給「人和 AI 一起做遊戲」用的 Godot 4 協作層構想。不是新引擎，而是一組疊在 Godot 上的外掛、自動載入腳本和小工具，讓 AI 看得到遊戲跑起來時實際發生了什麼，人看得到 AI 改了什麼。

## 我已經能用 godot-ai 讓 AI 操作 Godot 了，為什麼還要這個？

[godot-ai](https://pypi.org/project/godot-ai/1.0.0/) 這類 Godot MCP 工具解決的是 **AI 怎麼操作 Godot**：建節點、改腳本、跑遊戲、跑測試。這個專案解決的是另一件事：**人怎麼放心讓 AI 參與**做遊戲。

| godot-ai 這類工具 | 這個專案補上的 |
| --- | --- |
| AI 看到的是節點和屬性 | **觀測器**（AIProbe / AIWatch）把動態中的問題變成 AI 讀得懂的事件時間線和證據包（「第 312 格玩家卡牆」） |
| AI 能改場景和腳本 | **記錄**改了什麼；（規劃中）每次修改前建 Git 存檔點，能還原已提交的檔案 |
| AI 能跑你的測試 | （規劃中）每次修改後檢查，**偵測**測試檔有沒有被改 |
| AI 能改任何數值 | （規劃中）你標成 `@human` 的數值被改時**偵測並標出來** |
| 脈絡只存在一次對話裡 | （規劃中）變更報告和交接文件，換 AI 或換對話也接得上 |

它是**建在 godot-ai 之上，不是重做一套**。godot-ai 負責動手，這一層在外面記錄和回報；godot-ai 已經做得到的事，這裡直接用，不重寫。

**AI 越強，這個外掛就越好用。** 外掛負責如實記錄、讓 AI 查證據和做實驗；判斷交給 AI，不寫死在外掛裡。詳見 [premises.md](docs/premises.md) 第 10 條。

### 能做到什麼、不保證什麼

- 它**記錄**遊戲裡發生了什麼、改了哪些檔案，不保證 AI 的修改是對的。
- 還原只限**已經提交到 Git 的檔案**。專案以外的東西、沒提交過的修改都救不回來。
- 鎖定是**偵測**鎖定的數值被改並標出來，不是讓 AI 改不了。
- **鎖數值不等於鎖手感。** 手感是很多數值、周圍的程式、動畫和幀率一起決定的；AI 可以完全沒動你鎖的跳躍高度，跳起來的感覺還是變了。大改之後要自己玩一次。

## 範例：沒有任何報錯的 bug

這是一款開發中的 3D 遊戲（文件裡叫「試驗遊戲 A」）實際遇到的：主角被擠穿牆，掉到地圖下方 -70 m。沒有錯誤、沒有警告，遊戲照常跑。報告大概長這樣（格式是草稿，格數和短碼是示意；掉到 -70 m、記錄裡沒有錯誤、修好後 5 次全過是實際結果）：

```text
證據包：「被擠穿牆」   試驗遊戲 A
#P1 主角（重點物件）
  第 402 格  被擠向牆，位置跳到牆的另一側
  第 403 格  異常：離開可走範圍
  第 405 格  異常：低於地面，持續下墜
  第 470 格  y = -70 m
錯誤記錄：無

修好後：同一情境連跑 5 次，5 次通過（主角留在牆內）
```

沒有這種記錄，唯一的線索只有「主角有時候會不見」。

> **狀態：構想和草稿階段。** 目前只有設計文件和一份**沒有測試過**的 GDScript 草稿，還不能拿來用。

## 想解決的問題

- AI 改完遊戲，人得自己開來玩才知道有沒有改壞。
- AI 看不到畫面，也看不出只在動態中出現的問題（卡牆、穿模、追擊發呆）。
- AI 會動到人調好的手感數值，或改測試讓自己通過。
- 換一個 AI 或換一次對話，專案脈絡就斷掉。

## 核心想法

- **AI 的輸入：** 給整理過的語意描述、事件時間線和標註截圖，不給一大串原始資料。
- **AI 的輸出（規劃中）：** 記錄每一步改了什麼，動手前建 Git 存檔點，並回報影響範圍。
- **預設放手：** 檢查只警告不擋（見 [decisions.md](docs/decisions.md)）。
- **人負責品味：** 手感由人邊玩邊調。工具能在鎖定的數值被改時標出來，但手感有沒有變，只有玩了才知道。
- **一次做好一件事：** v0.1 只做執行證據記錄器，之後的順序和 v0.1 的驗收標準見 [roadmap.md](docs/roadmap.md)。

## 環境

- Godot 4.7.2 穩定版（標準版），GDScript
- 開發環境 Windows
- 預計整合的現成工具：godot-ai、gdUnit4、GDTuner（見 [sources.md](docs/sources.md)）

## 文件

| 檔案 | 內容 |
| --- | --- |
| [docs/design.md](docs/design.md) | 完整構想文件 |
| [docs/premises.md](docs/premises.md) | 已定下的前提 |
| [docs/decisions.md](docs/decisions.md) | 重要決定和理由 |
| [docs/roadmap.md](docs/roadmap.md) | v0.1–v0.4 範圍、驗收標準、A/B 對比基準 |
| [docs/v0.1-plan.md](docs/v0.1-plan.md) | v0.1 施工計畫（外部審查建議，API 是草稿） |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | 已查證的坑和對策 |
| [docs/sources.md](docs/sources.md) | 參考資料 |
| [docs/good-first-issues.md](docs/good-first-issues.md) | 適合第一次參與的題目 |
| [addons/ai_collab/](addons/ai_collab/) | AIProbe 和 AIWatch 的程式草稿（未測試） |

## 快速開始

> 標「規劃中」的步驟還沒做出來。

1. 用 Godot 4.7 以上開一個專案（標準版，GDScript）。
2. 把這個倉庫的 `addons/ai_collab/` 資料夾複製到你專案的 `addons/` 底下。
3. 在 Godot 的「專案 → 專案設定 → 外掛」啟用 **Godot AI Watch**，它會自動加上 `AIWatch` 自動載入腳本。
4. 在要觀察的物件（例如玩家）底下加一個 `AIProbe` 節點，設定短碼（例如 `#P1`），重點物件勾選 `key_object`。
5. 執行遊戲。在程式裡呼叫 `AIWatch.save_evidence("test")`，會在 `user://ai_evidence/` 寫出一份證據包（JSON）。程式是未測試的草稿，可能需要修改才跑得起來。
6. **規劃中：** 用命令列工具把證據包和測試結果整理成給人看的變更報告，並透過 MCP 讓 AI 查詢。

## 想一起做

目標是讓大家都能更方便地用 AI 開發遊戲。歡迎回報問題和提想法，見 [CONTRIBUTING.md](CONTRIBUTING.md)；適合第一次參與的題目在 [docs/good-first-issues.md](docs/good-first-issues.md)。

## 授權

[Apache License 2.0](LICENSE)。文件裡提到的第三方工具（godot-ai、gdUnit4、GDTuner 等）只放連結、沒有放進倉庫，各自保有原本的授權。
