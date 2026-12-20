# Godot AI Watch

English | [繁體中文](README.zh-TW.md)

An idea for a Godot 4 collaboration layer that helps people make games together with AI. It is not a new engine. It is a set of plugins, autoload scripts and small tools on top of Godot, so that the AI can see what actually happened while the game ran, and the person can see what the AI changed.

## I already use godot-ai. Why would I need this?

Tools like [godot-ai](https://pypi.org/project/godot-ai/1.0.0/) (a Godot MCP server) solve **how the AI operates Godot**: create nodes, edit scripts, run the game, run tests. This project solves a different problem: **how a person can safely let the AI take part** in making their game.

| godot-ai and similar tools | This project adds |
| --- | --- |
| The AI sees nodes and properties | **Probes** (AIProbe / AIWatch) that turn moving gameplay into an event timeline and an evidence file the AI can read ("frame 312: player stuck on wall") |
| The AI can change scenes and scripts | A **record** of what changed, and (planned) a Git save point before each change so committed files can be restored |
| The AI can run your tests | (Planned) checks after each change that **detect** when test files were edited |
| The AI can change any value | (Planned) **detection** when a value you marked `@human` was changed |
| Context lives in one chat | (Planned) a change report and handoff file, so the next AI or chat knows what happened |

It is built **on top of godot-ai, not instead of it**. godot-ai stays the hands; this layer records and reports around it. If godot-ai already does something, this project uses it instead of rebuilding it.

**The stronger the AI, the more useful this plugin gets.** The plugin records faithfully and lets the AI query the evidence and run experiments; the diagnosis is left to the AI, not hard-coded. See [premises.md](docs/premises.md) (item 10).

### What it does and does not promise

- It **records** what happened in the game and what files changed. It does not guarantee the AI's change is correct.
- Restoring only covers **files that were committed to Git**. Things outside the project, or work that was never committed, cannot be restored.
- Locks **detect** that a locked value was changed and flag it. They do not make it impossible for an AI to change it.
- **Locking a number is not locking the feel.** Feel comes from many values, the code around them, animation and frame rate together. The AI can leave your locked jump height alone and still change how the jump feels. Play it yourself after big changes.

## Example: a bug no error message caught

This happened in a 3D game in development (called "Test game A" in the docs). The player character got squeezed through a wall and fell to -70 m below the map. There was no error and no warning; the game just kept running. A report for it would look like this (the format is a draft, and the frame numbers and tags are illustrative; the fall to -70 m, the empty error log and the 5/5 result are what actually happened):

```text
Evidence: "squeezed_through_wall"   Test game A
#P1 Player (key_object)
  frame 402  squeezed against wall, position jumps to the other side
  frame 403  ANOMALY: outside the walkable area
  frame 405  ANOMALY: below map floor, falling
  frame 470  y = -70 m
Errors in log: none

After fix: same scenario, 5 runs, 5 passed (player stays inside the walls)
```

Without a record like this, the only clue is "the player sometimes disappears".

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
- **AI output (planned):** record what each step changed, save a Git point before it, and report what it affected.
- **Free by default:** checks only warn and do not block (see [decisions.md](docs/decisions.md)).
- **People own taste:** a person tunes game feel by playing. The tools can flag when a locked value changes, but only playing tells you if the feel changed.
- **One thing at a time:** v0.1 is only the evidence recorder. See [roadmap.md](docs/roadmap.md) for what comes next and how v0.1 will be measured.

## Environment

- Godot 4.7.2 stable (standard build), GDScript
- Developed on Windows
- Planned integrations: godot-ai, gdUnit4, GDTuner (see [sources.md](docs/sources.md))

## Quick start

> Steps marked **planned** are not built yet.

1. Open a Godot 4.7 or newer project (standard build, GDScript).
2. Copy the `addons/ai_collab/` folder from this repository into your project's `addons/` folder.
3. In Godot, go to Project → Project Settings → Plugins and enable **Godot AI Watch**. It adds the `AIWatch` autoload.
4. Under an object you want to watch (for example the player), add an `AIProbe` node. Give it a short tag such as `#P1`. Turn on `key_object` for important objects.
5. Run the game. Call `AIWatch.save_evidence("test")` from your code. It writes an evidence file (JSON) to `user://ai_evidence/`. The code is an untested draft and may need fixes before it runs.
6. **Planned:** a command-line tool that turns evidence and test results into a readable change report, and MCP tools so an AI can query the data.

## Documents (Traditional Chinese)

| File | Contents |
| --- | --- |
| [docs/design.md](docs/design.md) | Full design document |
| [docs/premises.md](docs/premises.md) | Settled premises |
| [docs/decisions.md](docs/decisions.md) | Key decisions and reasons |
| [docs/roadmap.md](docs/roadmap.md) | v0.1–v0.4 scope, acceptance criteria, A/B benchmark |
| [docs/v0.1-plan.md](docs/v0.1-plan.md) | v0.1 build plan from an external review (draft API, benchmark scene) |
| [docs/risks-and-pitfalls.md](docs/risks-and-pitfalls.md) | Verified pitfalls and fixes |
| [docs/sources.md](docs/sources.md) | References (links only) |
| [docs/good-first-issues.md](docs/good-first-issues.md) | Good first tasks for contributors |
| [addons/ai_collab/](addons/ai_collab/) | AIProbe and AIWatch draft code (untested) |

## Contributing

Bug reports and ideas are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Issues can be written in English or Chinese.

## License

[Apache License 2.0](LICENSE). Third-party tools mentioned here (godot-ai, gdUnit4, GDTuner and others) are only linked, not included, and keep their own licenses.
