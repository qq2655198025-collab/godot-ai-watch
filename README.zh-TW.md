# AI 協作層（ai-collab-engine）

[English](README.md) | 繁體中文

給「人和 AI 一起做遊戲」用的 Godot 4 協作層構想。不是新引擎，而是一組疊在 Godot 上的外掛、自動載入腳本和小工具，讓 AI 看得清楚、動手安全、改完能自己驗證，人一眼看懂改了什麼。

## 我已經能用 godot-ai 讓 AI 操作 Godot 了，為什麼還要這個？

[godot-ai](https://pypi.org/project/godot-ai/1.0.0/) 這類 Godot MCP 工具解決的是 **AI 怎麼操作 Godot**：建節點、改腳本、跑遊戲、跑測試。這個專案解決的是另一件事：**人怎麼放心讓 AI 參與**做遊戲。

| godot-ai 這類工具 | 這個專案補上的 |
| --- | --- |
| AI 能改場景和腳本 | 每次修改前自動建**存檔點**（Git 提交），一鍵退回，並讓編輯器重新載入 |
| AI 能跑你的測試 | 每次修改後自動**檢查**，而且測試檔 AI 不能偷改來讓自己通過 |
| AI 能改任何數值 | **鎖定**：你手調好的數值（`@human`）AI 只能提建議，不能覆蓋 |
| AI 看到的是節點和屬性 | **觀測器**（AIProbe / AIWatch）把動態中的問題變成 AI 讀得懂的事件時間線（「第 312 格玩家卡牆」） |
| 脈絡只存在一次對話裡 | **交接**：變更報告和交接文件，換 AI 或換對話也接得上 |

它是**建在 godot-ai 之上，不是重做一套**。godot-ai 負責動手，這一層在外面加上存檔點、檢查、鎖定、觀測器和交接；godot-ai 已經做得到的事，這裡直接用，不重寫。

> **狀態：構想和草稿階段。** 目前只有設計文件和一份**沒有測試過**的 GDScript 草稿，還不能拿來用。

## 想解決的問題

- AI 改完遊戲，人得自己開來玩才知道有沒有改壞。
- AI 看不到畫面，也看不出只在動態中出現的問題（卡牆、穿模、追擊發呆）。
- AI 會動到人調好的手感數值，或改測試讓自己通過。
- 換一個 AI 或換一次對話，專案脈絡就斷掉。

## 核心想法

- **AI 的輸入：** 給整理過的語意描述、事件時間線和標註截圖，不給一大串原始資料。
- **AI 的輸出：** 每一步都有存檔點、會被檢查、可以一鍵退回，並回報影響範圍。
- **預設放手：** 檢查只警告不擋；只有回檔救不回來的事才硬性擋下（共五項，見 [decisions.md](docs/decisions.md)）。
- **人負責品味：** 手調面板讓人邊玩邊調手感，調好就鎖定，AI 只能提建議。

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
| [docs/roadmap.md](docs/roadmap.md) | 第一版各週範圍、第二版項目 |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | 已查證的坑和對策 |
| [docs/sources.md](docs/sources.md) | 參考資料 |
| [docs/good-first-issues.md](docs/good-first-issues.md) | 適合第一次參與的題目 |
| [addons/ai_collab/](addons/ai_collab/) | AIProbe 和 AIWatch 的程式草稿（未測試） |

## 快速開始

> 標「規劃中」的步驟還沒做出來。

1. 用 Godot 4.7 以上開一個專案（標準版，GDScript）。
2. 把這個倉庫的 `addons/ai_collab/` 資料夾複製到你專案的 `addons/` 底下。
3. 在 Godot 的「專案 → 專案設定 → 外掛」啟用 **AI Collab**，它會自動加上 `AIWatch` 自動載入腳本。
4. 在要觀察的物件（例如玩家）底下加一個 `AIProbe` 節點，設定短碼（例如 `#P1`），重點物件勾選 `key_object`。
5. 執行遊戲。在程式裡呼叫 `AIWatch.save_evidence("test")`，會在 `user://ai_evidence/` 寫出一份證據包（JSON）。程式是未測試的草稿，可能需要修改才跑得起來。
6. **規劃中：** 用命令列工具把證據包和測試結果整理成給人看的變更報告，並透過 MCP 讓 AI 查詢。

## 想一起做

目標是讓大家都能更方便地用 AI 開發遊戲。歡迎回報問題和提想法，見 [CONTRIBUTING.md](CONTRIBUTING.md)；適合第一次參與的題目在 [docs/good-first-issues.md](docs/good-first-issues.md)。

## 授權

[Apache License 2.0](LICENSE)。文件裡提到的第三方工具（godot-ai、gdUnit4、GDTuner 等）只放連結、沒有放進倉庫，各自保有原本的授權。
