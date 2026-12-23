# Contributing / 參與方式

Thank you for helping. Issues and ideas can be written in **English or Chinese**.
感謝你願意幫忙。回報問題和提想法可以用**英文或中文**。

## Report a problem / 回報問題

Open an issue and include:
開一個 issue，寫上：

1. Godot version and operating system / Godot 版本和作業系統
2. What you did, step by step / 你做了什麼，一步一步寫
3. What you expected and what happened / 你預期的結果和實際發生的事
4. Error messages or the evidence file from `user://ai_evidence/`, if any / 有錯誤訊息或證據包就附上

Please do not post API keys, passwords or private game files.
請不要貼 API 金鑰、密碼或不公開的遊戲檔案。

## Propose an idea / 提想法

Open an issue that starts with `[Idea]` and explain:
開一個標題以 `[Idea]` 開頭的 issue，說明：

- The problem you hit when making games with AI / 你用 AI 做遊戲時碰到的問題
- Your idea for solving it / 你想到的解法
- Whether it fits version 1 or later (see [docs/roadmap.md](docs/roadmap.md)) / 適合放第一版還是之後

## Send code / 送程式

1. Start with a small change. See [docs/good-first-issues.md](docs/good-first-issues.md).
   先從小改動開始，見 [docs/good-first-issues.md](docs/good-first-issues.md)。
2. Use GDScript for Godot 4.7, and follow the [premises](docs/premises.md) (plugins only, no engine fork, no GDExtension).
   用 Godot 4.7 的 GDScript，並遵守[前提](docs/premises.md)（只做外掛、不魔改引擎、不用 GDExtension）。
3. Explain in the pull request what changed and how you tested it.
   在 pull request 寫清楚改了什麼、怎麼測的。
4. If AI helped write the code, say so in the pull request.
   如果有用 AI 幫忙寫，請在 pull request 註明。

## License / 授權

By sending a contribution, you agree that it is licensed under the [Mozilla Public License 2.0](LICENSE), the same as this project.
送出貢獻即表示你同意它採用跟本專案相同的 [Mozilla Public License 2.0](LICENSE) 授權。

If you add code from another project, keep its original license file and credit, and check that its license allows this.
如果放進別的專案的程式，請保留它原本的授權檔和署名，並確認它的授權允許這樣做。

New `.gd` and `.py` files need the same MPL-2.0 header as the existing ones.
新的 `.gd`、`.py` 檔開頭要加上跟現有檔案相同的 MPL-2.0 檔頭。
