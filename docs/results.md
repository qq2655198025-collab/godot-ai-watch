# Measured results (updated 2026-12-25)

English | [繁體中文](results.zh-TW.md)

This page only contains things that were measured. The data in sections 1 to 4 comes from one 3D game in development ("Test game A", not public) and one small test arena. Section 5 comes from another game in development, a tower defense game ("Test game B"). The game code, full logs and benchmark cases are not in this repository, so outsiders **cannot rerun** most of these numbers yet. The exception is the overhead test: [tests/overhead.tscn](../tests/overhead.tscn).

## Conclusions

- **What holds up: catching moving problems that raise no error, and leaving a record you can query.** Some of them can also be reproduced frame by frame.
- **We do not see evidence files raising the AI's fix rate.** Blind tests on real bugs: 16/30 without evidence, 15/30 with evidence.
- **After a trial, the second game did not install the plugin.** It took only two ideas, fixed seeds and a stuck check (see section 5).
- The number of runs is small. These results cannot rank models, and they do not prove that evidence is useless.

## 1. Replay consistency

Same random seed, fixed 60 frames per second, headless:

| Item | Before fixes | After fixes |
| --- | --- | --- |
| Full automated playthrough, same seed | 0/5 identical | 8/8 bit-identical |
| A 20-second recording replayed at 30 / 60 / 144 FPS | one character off by up to 0.36 m | every frame bit-identical |
| Inputs fed back from a failure capsule | not measured | 5/5 reproduced, bit-identical |

The causes were in the game or the tools, not in the engine:

1. **Random numbers used while loading were not fixed.** The seed was set only when play began, after scene loading had already used random numbers.
2. **An ID that changes on every run.** One piece of logic used `get_instance_id()` to choose a standing position.
3. The fixed clock was not turned on during replay, so time scaling followed real time.

Limits: checked on one computer, headless only. Windowed runs were not checked. Replay needs the game to read its input through the recorder (see the [plugin notes](../addons/ai_watch/README.md)).

## 2. Recording overhead

Setup: headless; characters are `CharacterBody3D` nodes without collision shapes, moving at 3 m/s; each records 4 fields and marks 4 phases per frame; 3 of them are "important" objects; 3000 frames. The numbers add up phase marks, sampling and four rule checks. **Writing files is not included.**

| Characters | Average before optimization | Average after | P99 after |
| --- | --- | --- | --- |
| 15 | 237 µs | 120 µs | not recorded separately |
| 50 | 673 µs | 332 µs | about 400 µs |

- For 50 characters, the 332 µs splits into marks 67, sampling 87 and rule checks 178.
- The public version, run once in a new empty project: 15 characters 121 µs (P99 195), 50 characters 334 µs (P99 574). The P99 is higher than before; this was a single run and we did not look into why.
- The original target was an average below 150 µs. 15 characters meet it. 50 do not, and the target for 50 was later relaxed to 350.
- An earlier figure of "about 305 µs" was wrong: the test characters were treated as absent, so every rule check was skipped.
- The figures above are time spent in the plugin only. No other computer was tested.

**Difference in average frame time, plugin on versus off** (`tools/frame_time.py`; Test game A, 1920×1080, 6 interleaved pairs, identical simulation results; other programs may have been running):

| Observed objects | Off | On | Difference | P99 difference |
| --- | --- | --- | --- | --- |
| 20 | 8,612 µs | 8,969 µs | **+357 (SE 32), +4.1%** | +4.6% |
| 33 | 12,036 µs | 12,717 µs | **+681 (SE 48), +5.7%** | +7.8% |

- The target is below 5% with 20 objects: met. It is not met with 33. A little more was saved after the 33-object run, but the re-run was not completed, so the older number stands.
- The first 33-object measurement was +8.9%. One cause: writing an evidence file blocked the main thread for about 170–235 ms, a visible hitch on each anomaly. Files are now written in the background; the main thread is blocked for about 1.5–2.7 ms, and the content is byte-identical. Headless runs still write immediately.

## 3. Real bugs caught and fixed

None of them raised an error. Only the general symptom is described:

| Symptom | Cause | Before | After |
| --- | --- | --- | --- |
| Player squeezed through a wall by enemies, falls out of the map | Physics pushed overlapping bodies apart, through a 0.3 m wall | 2/20 full runs; 10/10 in a repro scene | 0/30 full runs; 0/20 in the repro scene |
| Ally spawns outside a wall and keeps falling | The spawn point was not checked for walls | 6/240 runs | 0/240 runs |
| Enemies keep pushing against a closed door | Navigation does not know the door is closed | 30/30 runs | 0/30 runs |
| Patrolling enemies walk in place against a wall | Part of their circular path was inside the wall | 30/30 runs | 0/30 runs |
| Enemies cannot enter the room they are sent to | Navigation was broken at the doorway | 0/720 arrivals | 720/720 |
| Released enemies stay in their pens | Navigation was broken at some doorways | 30–37 of 162 stay, per run | 0 |

- The repro scene in the first row repeats one situation, and the seed does not change it, so those are not independent samples. For the full runs alone, 2/20 → 0/30 could happen by luck about 16% of the time. The fix covers "squeezed while next to a wall"; it is not a general solution for tunnelling.
- The recorder was used while fixing these bugs. That does not mean they could not have been found without it; there was no comparison.

## 4. Blind test: does evidence help an AI fix bugs?

Every run used a new AI session that had not seen the answer, in a folder with a random name. The two groups differ only in whether evidence files were included. A program did the scoring.

### Round one: small arena, 30 runs

5 planted bugs, about 500 lines of code, 3 runs per bug per group, Claude Sonnet 5.5. **Both groups scored 15/15.** The cases were too easy to show a difference. In 12 of the 15 runs with evidence, the AI never opened it.

### Round two: real bugs, 36 runs

3 bugs that had been fixed in Test game A, about 15,700 lines of code, 2 runs per bug per group:

| | Without evidence | With evidence |
| --- | --- | --- |
| Claude Sonnet 5.5, read and edit only | 6/6 | 4/6 |
| Claude Haiku 5.5, read and edit only | 2/6 | 4/6 |
| Claude Haiku 5.5, could also run a check (up to 8 times) | 2/6 | 3/6 |
| **Total** | **10/18** | **11/18** |

By bug (6 runs per group):

| Bug | Without evidence | With evidence |
| --- | --- | --- |
| Enemies cannot enter the room they are sent to | 4/6 | 6/6 |
| Released enemies stay in their pens | 2/6 | 4/6 |
| Ally spawns outside a wall | 4/6 | 1/6 |

### Round three: real bugs, 24 runs (24 December 2026)

Claude Haiku 5.5, 12 runs per group. Fixed 6/12 without evidence and 4/12 with evidence. A second stage had been planned, but it was not run after this result.

**Rounds two and three together: 16/30 without evidence, 15/30 with evidence. We see no difference.**

### The round two scoring changed twice along the way

Both changes were made after seeing results. All affected answers were scored again:

1. **"Ally spawns outside a wall" went from 1 standing position to 16.** The first version was too loose: many answers only fixed the reported position. Scores before this change:

   | | Without evidence | With evidence |
   | --- | --- | --- |
   | Sonnet 5.5 | 6/6 | 6/6 |
   | Haiku 5.5 | 2/6 | 4/6 |
   | Haiku 5.5, could run a check | 4/6 | 5/6 |
   | Total | 12/18 | 15/18 |

2. **"Released enemies stay in their pens" went from 3 seeds with none left, to 10 seeds with at most 1 left per run.** The first version was too strict: 4 answers that had passed each left 1 enemy in one run once more seeds were used. Under the old rule, Haiku with evidence (read and edit only) scored 3/6.

### Other observations

- **Evidence may make an AI fix only the recorded symptom (a guess).** The evidence showed the ally falling out of the map, and some answers then only checked for a floor and missed the case of a wall in between. There were only 6 runs per group, and we did not test this separately.
- **Letting the AI run a check helps only as far as the check reaches.** For the ally bug, all 4 answers passed the check the AI could run, and all 4 failed in some of the 16 positions. Only 1 answer was corrected because of a check result.
- **So regression tests should cover several positions and directions**, not just the reported one.

### Limits

- The number of runs is small. A difference of one or two answers can easily be luck.
- Only two models were tried, both from the same company.
- All real bugs come from one game, and the same people made the cases, the scoring and the plugin.
- The game developer chooses which fields are recorded, and that choice can affect the result.

## 5. A second game: Test game B (24–25 December 2026)

Test game B is a tower defense game that has been in development for a long time. It already had 3,125 automated tests and test bots that play by themselves. The plugin was tried on a copy; the real project was not touched. All numbers were measured on one computer, headless.

### What helped

- **It found a problem the existing tests had missed.** After coming ashore, a boss got stuck between two plants for about 20 seconds, neither attacking the plants nor getting free. The existing bots reported 0 problems, because they did not check for "wants to move but cannot".
- **A run can be reproduced frame by frame.** In 12 full games, every frame matched on replay, with up to 77 enemies at the same time. At first they did not match: bullets start from the position of the plant model, the model sways to the music, and the music follows real time. Using game time during replay fixed it.
- **A fix can be compared on the same seeds.** This comes from fixed seeds and automated runs, not only from the plugin's records.

| Runs where the boss got stuck | Before | After | Cost |
| --- | --- | --- | --- |
| Copy, 20 seeds | 5/20 | 0/20 | the 5 runs that used to get stuck end with 1–4 fewer plants |
| Newer version, using the game's own check, 20 runs | 6/20 | 0/20 | 5 of the runs have 1–5 fewer plants at the end of night 6 |

### What did not work well

- **False alarms.** Enemies queuing in front of their target were often reported as "jittering in place".
- **Connecting it takes work.** Installed as is, it could not see the enemies, so an extra adapter was needed. The full setup changes 18 script files, about 66 lines.
- **Recording gets slower with many enemies:**

| Most enemies at once | Plugin off | Recording |
| --- | --- | --- |
| 6 | 3.61 ms per frame | 3.82 ms per frame |
| 77 | 6.01 ms per frame | 7.83 ms per frame (about 30% more) |

### In the end, the plugin was not installed

The game took only two ideas, **fixed seeds** and **a stuck check**, and built them into its own test bots. Fixed seeds needed changes in 6 files, a dozen or so lines. Recent work on this game is mostly visuals, interface and sound, which the plugin does not help with, so changing 18 files was not worth it.

Later, its own check found another problem: one kind of enemy ran straight at its target and kept pushing against a cliff. After the fix, in the same 7 runs, cases of not moving for more than 2 seconds went from 24 to 1. That is a result of the idea, not of the plugin.

**So if a project already has many tests, try "fixed seeds plus a stuck check" first. You may not need the whole plugin.**

### Not tested yet

Smoothness in a window, phones, large terrain, anything after night 7, and recordings of real players. Also, the first re-import after installing the plugin crashed once on exit. Later tries were fine, and the cause was not found.
