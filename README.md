# AI Collab Layer (ai-collab-engine)

English | [繁體中文](README.zh-TW.md)

An idea for a Godot 4 collaboration layer that helps people make games together with AI. It is not a new engine. It is a set of plugins, autoload scripts and small tools on top of Godot, so that the AI can see the game clearly, every change it makes can be undone, it can check its own work, and the person can quickly see what changed.

## I already use godot-ai. Why would I need this?

Tools like [godot-ai](https://pypi.org/project/godot-ai/1.0.0/) (a Godot MCP server) solve **how the AI operates Godot**: create nodes, edit scripts, run the game, run tests. This project solves a different problem: **how a person can safely let the AI take part** in making their game.

| godot-ai and similar tools | This project adds |
| --- | --- |
| The AI can change scenes and scripts | A **save point** (Git commit) before every change, and one-step undo that also reloads the editor |
| The AI can run your tests | **Checks** after each change, with test files the AI cannot quietly edit to make them pass |
| The AI can change any value | **Locks**: values you tuned by hand (`@human`) can only be suggested, not overwritten |
| The AI sees nodes and properties | **Probes** (AIProbe / AIWatch) that turn moving gameplay into an event timeline the AI can read ("frame 312: player stuck on wall") |
| Context lives in one chat | **Handoff**: a change report and a handoff file, so the next AI or the next chat knows what happened |

It is built **on top of godot-ai, not instead of it**. godot-ai stays the hands; this layer adds save points, checks, locks, probes and handoff around it. If godot-ai already does something, this project uses it instead of rebuilding it.

> **Status: idea and draft stage.** Right now there are only design documents (in Traditional Chinese) and an **untested** GDScript draft. It is not ready to use yet.

## Goal

Make it easier for everyone to develop games with AI.

## Problems it tries to solve

- After the AI changes the game, a person has to play it to know if something broke.
- The AI cannot see the screen, and cannot notice problems that only appear while the game is moving (stuck on a wall, clipping, an enemy that stops chasing).
- The AI may change feel values a person tuned by hand, or change tests so they pass.
- When you switch AI models or start a new chat, the project context is lost.

## Main ideas

- **AI input:** give the AI organized descriptions, an event timeline and annotated screenshots, not huge raw dumps.
- **AI output:** every step has a save point, is checked, can be undone in one step, and reports what it affected.
- **Free by default:** checks only warn and do not block. Only five things that cannot be fixed by undo are hard limits (see [decisions.md](docs/decisions.md)).
- **People own taste:** a tuning panel lets a person adjust game feel while playing. Locked values can only be suggested by the AI, not overwritten.

## Environment

- Godot 4.7.2 stable (standard build), GDScript
- Developed on Windows
- Planned integrations: godot-ai, gdUnit4, GDTuner (see [sources.md](docs/sources.md))

## Quick start

> Steps marked **planned** are not built yet.

1. Open a Godot 4.7 or newer project (standard build, GDScript).
2. Copy the `addons/ai_collab/` folder from this repository into your project's `addons/` folder.
3. In Godot, go to Project → Project Settings → Plugins and enable **AI Collab**. It adds the `AIWatch` autoload.
4. Under an object you want to watch (for example the player), add an `AIProbe` node. Give it a short tag such as `#P1`. Turn on `key_object` for important objects.
5. Run the game. Call `AIWatch.save_evidence("test")` from your code. It writes an evidence file (JSON) to `user://ai_evidence/`. The code is an untested draft and may need fixes before it runs.
6. **Planned:** a command-line tool that turns evidence and test results into a readable change report, and MCP tools so an AI can query the data.

## Documents (Traditional Chinese)

| File | Contents |
| --- | --- |
| [docs/design.md](docs/design.md) | Full design document |
| [docs/premises.md](docs/premises.md) | Settled premises |
| [docs/decisions.md](docs/decisions.md) | Key decisions and reasons |
| [docs/roadmap.md](docs/roadmap.md) | Version 1 week by week, version 2 items |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | Verified pitfalls and fixes |
| [docs/sources.md](docs/sources.md) | References (links only) |
| [docs/good-first-issues.md](docs/good-first-issues.md) | Good first tasks for contributors |
| [addons/ai_collab/](addons/ai_collab/) | AIProbe and AIWatch draft code (untested) |

## Contributing

Bug reports and ideas are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Issues can be written in English or Chinese.

## License

[Apache License 2.0](LICENSE). Third-party tools mentioned here (godot-ai, gdUnit4, GDTuner and others) are only linked, not included, and keep their own licenses.
