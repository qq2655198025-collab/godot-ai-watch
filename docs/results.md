# Measured results (2026-12-23)

English | [繁體中文](results.zh-TW.md)

This page only contains things that were measured. The data comes from one 3D game in development ("Test game A", not public) and one small test arena. The game code, full logs and benchmark cases are not in this repository, so outsiders **cannot rerun** most of these numbers yet. The exception is the overhead test: [tests/overhead.tscn](../tests/overhead.tscn).

## Conclusions

- **What holds up: catching moving problems that raise no error, and leaving a record you can query.** Some of them can also be reproduced frame by frame.
- **We do not see evidence files raising the AI's fix rate.** Blind test on real bugs: 10/18 without evidence, 11/18 with evidence.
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

### The scoring changed twice along the way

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

- Each cell has only 2 runs. A difference of one or two answers can easily be luck.
- Only two models were tried, both from the same company.
- All real bugs come from one game, and the same people made the cases, the scoring and the plugin.
- The game developer chooses which fields are recorded, and that choice can affect the result.
