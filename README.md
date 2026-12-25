# Godot AI Watch

English | [繁體中文](README.zh-TW.md)

A Godot 4 plugin that records what actually happened while a game ran, so that an AI or a person can look at the facts. It is written in pure GDScript and does not modify the engine. The longer-term goal is a set of small tools that help people make games together with AI.

> **Status: early, usable for recording.** The recorder was tested in two games in development and installs in an empty Godot 4.7.2 project. It catches moving problems that raise no error. **So far we do not see it raising the rate at which an AI fixes bugs** (blind tests on real bugs: 16/30 without evidence, 15/30 with). See [measured results](docs/results.md).

## I already use godot-ai. Why would I need this?

Tools like [godot-ai](https://pypi.org/project/godot-ai/1.0.0/) (a Godot MCP server) solve **how the AI operates Godot**: create nodes, edit scripts, run the game, run tests. This project solves a different problem: **how a person can safely let the AI take part** in making their game.

| godot-ai and similar tools | This project adds |
| --- | --- |
| The AI sees nodes and properties | **Probes** (AIProbe / AIWatch) that turn moving gameplay into an event timeline and an evidence file the AI can read ("frame 312: player stuck on wall") |
| The AI can change scenes and scripts | (Planned) a **record** of what changed, and a Git save point before each change so committed files can be restored |
| The AI can run your tests | (Planned) checks after each change that **detect** when test files were edited |
| The AI can change any value | (Planned) **detection** when a value you marked `@human` was changed |
| Context lives in one chat | (Planned) a change report and handoff file, so the next AI or chat knows what happened |

It is built **on top of godot-ai, not instead of it**. godot-ai stays the hands; this layer records and reports around it. If godot-ai already does something, this project uses it instead of rebuilding it.

**Design goal, not proven: the stronger the AI, the more useful this plugin gets.** We have no data that supports this yet. The plugin records faithfully and lets the AI query the evidence and run experiments; the diagnosis is left to the AI, not hard-coded. See [premises.md](docs/premises.md) (item 10).

### What it does and does not promise

- It **records** what happened in the game. It does not say why, and it does not guarantee the AI's change is correct.
- (Planned) Restoring only covers **files that were committed to Git**. Things outside the project, or work that was never committed, cannot be restored.
- (Planned) Locks **detect** that a locked value was changed and flag it. They do not make it impossible for an AI to change it.
- **Locking a number is not locking the feel.** Feel comes from many values, the code around them, animation and frame rate together. The AI can leave your locked jump height alone and still change how the jump feels. Play it yourself after big changes.

## Example: a bug no error message caught

This happened in a 3D game in development (called "Test game A" in the docs). Enemies squeezed the player through a wall. There was no error and no warning; the game just kept running. The recorder had this:

```text
wall at z = 5.00
#P1  frame 2913   z = 4.51   inside the room
#P1  frame 2918   z = 5.70   outside, then falls
```

Without the fix, the player fell out of the map in 2 of 20 full runs; with it, 0 of 30. In a scene built to repeat the situation, it went from 10/10 to 0/20. The limits of these numbers are in [results.md](docs/results.md).

Without a record like this, the only clue is "the player sometimes disappears".

## Goal

Make it easier for everyone to develop games with AI.

## Problems it tries to solve

- After the AI changes the game, a person has to play it to know if something broke.
- The AI cannot see the screen, and cannot notice problems that only appear while the game is moving (stuck on a wall, clipping, an enemy that stops chasing).
- The AI may change feel values a person tuned by hand, or change tests so they pass.
- When you switch AI models or start a new chat, the project context is lost.

## Main ideas

- **AI input:** give the AI an event timeline and a short summary first, with the full data behind it. Scene descriptions and annotated screenshots are planned.
- **AI output (planned):** record what each step changed, save a Git point before it, and report what it affected.
- **Free by default:** checks only warn and do not block (see [decisions.md](docs/decisions.md)).
- **People own taste:** a person tunes game feel by playing. The tools can flag when a locked value changes, but only playing tells you if the feel changed.
- **One thing at a time:** v0.1 is only the evidence recorder. See [roadmap.md](docs/roadmap.md) for what is done and what is not.

## Environment

- Godot 4.7.2 stable (standard build), GDScript
- Developed on Windows
- 2D (`Node2D`) works in a small example and a small test. It has not been used in a real 2D game.
- Planned integrations: godot-ai, gdUnit4, GDTuner (see [sources.md](docs/sources.md))

## Quick start

You need Godot 4.7.2 (standard build). Other versions have not been tested.

1. Open your project, or create an empty one.
2. Download this repository. Copy `addons/ai_watch/` into your project's `addons/` folder, and `examples/` into the project's top folder.
3. Return to Godot and let it finish importing. Then go to **Project → Project Settings → Plugins** and enable **Godot AI Watch**. It adds the `AIWatch` autoload.
4. Open `examples/stuck_on_wall/stuck_on_wall.tscn` and press **F6**. A capsule tries to reach a ball behind a wall.
5. After about 5 seconds, the window and the Output panel show `Evidence saved: …`. The JSON files are in `user://ai_evidence/` (**Project → Open User Data Folder**).

**Read the evidence.** Give the JSON to your AI, or print a short summary (needs Python 3; the summary is in Chinese):

```
python tools/evidence.py summary path/to/evidence.json
```

Or turn it into one HTML page with a top-down map and a timeline (single file, no network; the page is in Chinese):

```
python tools/replay_view.py path/to/evidence.json
```

**Use it in your own game.** Add an `AIProbe` node under the object you want to watch, set its `code` (for example `#P1`), and turn on `important` for the player or a boss. Then see [addons/ai_watch](addons/ai_watch/README.md) for the calls your game needs to make. Some rules do nothing until the game provides that information.

The plugin is written to switch itself off in release builds. This has not been tested with an exported game yet.

## Documents

In Traditional Chinese unless noted.

| File | Contents |
| --- | --- |
| [docs/results.md](docs/results.md) | Measured results and their limits (English) |
| [docs/design.md](docs/design.md) | Full design document |
| [docs/premises.md](docs/premises.md) | Settled premises |
| [docs/decisions.md](docs/decisions.md) | Key decisions and reasons |
| [docs/roadmap.md](docs/roadmap.md) | v0.1–v0.4 scope, acceptance criteria, A/B benchmark |
| [docs/v0.1-plan.md](docs/v0.1-plan.md) | v0.1 build plan from an external review (draft API, benchmark scene) |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | Verified pitfalls and fixes |
| [docs/sources.md](docs/sources.md) | References (links only) |
| [docs/good-first-issues.md](docs/good-first-issues.md) | Good first tasks for contributors |
| [addons/ai_watch/](addons/ai_watch/) | The plugin: API, rules, settings (English and Chinese) |

## Contributing

Bug reports and ideas are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Issues can be written in English or Chinese.

## License

[Mozilla Public License 2.0](LICENSE), starting with this version; commit `f2794f4` and earlier remain under Apache-2.0. In short: you can use it in any game, including one you sell, but if you change these files and distribute them, you must share the source of those files. The license text is what counts.

Third-party tools mentioned here (godot-ai, gdUnit4, GDTuner and others) are only linked, not included, and keep their own licenses.
