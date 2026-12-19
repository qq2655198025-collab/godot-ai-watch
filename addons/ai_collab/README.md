# addons/ai_collab

**這些檔案是沒有測試過的草稿**，用來說明觀測器的設計，還不能直接放進遊戲用。

- `ai_probe.gd`：掛在要觀察的物件底下，宣告短碼和要記的欄位。
- `ai_watch.gd`：自動載入的集中收集器，管環形緩衝、異常事件和證據包。
- `plugin.gd`、`plugin.cfg`：啟用外掛時把 AIWatch 加成自動載入腳本。

設計說明見 [docs/design.md](../../docs/design.md) 的「觀測器和自動試玩的做法」。
