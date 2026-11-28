# Local AI testing on the gaming PC — results log

Hardware: RTX 4070 12 GB, Ryzen 7 5700X, 32 GB DDR4-2667 (4 × 8 GB), NVMe SSD. Test method: same prompt
("Write a short paragraph about the history of the bicycle."), 250 tokens max, thinking off, three runs; run 1 includes the
model load so compare runs 2–3 ([scripts/bench-ollama.ps1](scripts/bench-ollama.ps1)). Numbers are generation tokens per
second (tok/s) unless stated. Speed is not quality: judge answers separately.

## Ollama 0.40.19
| Model | Size | Placement | tok/s (warm) | Prompt tok/s | First load |
|---|---|---|---|---|---|
| qwen3:8b | 5.2 GB | all 5.2 GB in VRAM | **76** (76.2 / 76.0 / 75.8) | ~1,900 | ~33 s |
| qwen3:30b (MoE, ~3B active) | 18 GB | 9.7 GB VRAM + ~8 GB system RAM | **43** (43.0 / 42.9 / 43.0) | ~640 | ~35 s |
| qwen3:32b (**dense**) | 20 GB | 9.7 GB VRAM + ~10 GB system RAM | **2.1** (2.1 / 2.1 / 2.1) | ~57 | ~35 s |

Notes
- A cold first request on qwen3:8b gave 5.3 tok/s (model load plus GPU wake-up) — not representative.
- The 30B is a mixture-of-experts model: only a few billion parameters work per token, so the part in RAM costs little.
  A dense 30B would be much slower; this is not "any 30B runs at 43".
- **Dense vs MoE is the whole story:** the dense 32B runs at 2.1 tok/s, 20x slower than the 30B MoE, with about the same share in system RAM. Every token must read all ~10 GB held in RAM, so speed is bound by RAM bandwidth (4 x 8 GB DDR4-2667 gives roughly 40 GB/s at best), and prompt processing collapses too (57 tok/s). Dense models that do not fit in 12 GB are not practical on this box. I did not run the ten-task comparison on it (about an hour at that speed).
- Not tested yet: anything that spills past ~20 GB, answer quality of the dense 32B.

## Strata 0.2.23
Model: Qwen3.8-Flash-Next **Q2_0** (66 GB on disk; ~37.6 GB of RAM+VRAM for the hot parts), context 32K, vision off,
DFlash2 drafting, one request at a time. Launched with
`strata launch --family qwen --model q2_0 --context 32k --vision off --tune skip --access local --port 8080 --yes --no-tui`
(task: [scripts/strata-serve-task.ps1](scripts/strata-serve-task.ps1)). Download ~67 GB, model load ~45 s.
Strata's own pick for this machine (32 GB RAM + 12 GB VRAM = 44 GB, 5 GB reserved) was Swift 1.5 IQ2_XS (68 GB).

| Run | Tokens | Seconds (whole request) | tok/s |
|---|---|---|---|
| 1 | 192 | 6.8 | 28.4 |
| 2 | 131 | 3.8 | 34.8 |
| 3 | 169 | 4.4 | 38.2 |

- During the run: GPU 10.6 GB used at 92% utilisation, ~8.3 GB RAM free of 32 GB.
- **Caveat on the numbers:** these are wall-clock for the whole request (prompt processing and latency included) over a
  short 130-190 token answer, so they understate steady-state speed and are not strictly comparable with Ollama's
  engine-reported eval rate. Speed was still climbing across runs (expert cache warming).
- Sample answer (bicycle history): fluent and mostly right; it blurs the "Rational Bicycle" with the later safety bicycle
  (chain drive and pneumatic tyres arrived with the safety bicycle, 1880s). One short sample, not a quality verdict.
- Takeaway so far: a ~180B-parameter-class model (2-bit) runs at roughly 30-40 tok/s on a 12 GB card, close to the speed of
  Ollama's 30B MoE (43 tok/s), but it needs ~66 GB of disk and most of the 32 GB RAM.

## Answer-quality comparison (2026-11-28)
Harness: [bench/compare.py](bench/compare.py), ten tasks with automatic checks (logic puzzle, arithmetic, two coding tasks run
against tests, JSON extraction, strict instruction following, one-sentence summary, two facts, a code hidden in ~3,000 words,
table sort), temperature 0, one run each. Raw answers: `bench/results-*.json`.

| Model | Score | Failed | Total time | Tokens generated |
|---|---|---|---|---|
| Strata, Qwen3.8-Flash-Next Q2_0 (thinking off) | **9/10** | logic | 123 s | 884 |
| Ollama qwen3:30b (thinking on) | **10/10** | none | 374 s | 9,226 |
| Ollama qwen3:8b (thinking off) | **7/10** | code_parse, summary (33 words, limit 25), table_sort | 28 s | 775 |

Read it carefully:
- **Ten easy-to-moderate tasks, one run each.** It separates "clearly broken" from "fine"; it cannot rank 9 vs 10. Do not
  conclude the 30B is better than Strata from one task.
- **Thinking changes everything.** `qwen3:30b` is a thinking model and **ignores `think:false`** (the reasoning leaks into the
  answer). My first run capped tokens, so it "scored" 1/10: a harness error, not the model. With thinking on it needed
  ~1,000 tokens per task and got 10/10 — but 374 s in total, three times Strata's time, because it thinks.
- **Strata ran with thinking off** and its only miss was the logic puzzle: it answered "Alice" instantly (2 tokens, no
  reasoning). Its thinking mode was not tested; it may well pass that with it on.
- **Checker bug found along the way:** the logic check demanded the answer *start* with the name, which wrongly failed the
  30B's correct "...so he must own the dog. **Bob**". I fixed the check and re-scored that one saved answer (30B: 9 → 10).
  Strata's and the 8B's logic results were unaffected (a bare wrong/right name).
- **Latency, not just tokens/s:** Strata's 3K-token needle task took 26.6 s (prompt processing of a long input is its slow
  spot: ~100 tok/s read in the log); the 8B did it in 1 s.
- **Takeaway:** all three are usable for everyday tasks. The 8B is the fast helper (and fails some format-strict tasks), the
  30B thinking model is accurate but slow, and Strata gets near-top accuracy from a far larger model at 30-40 tok/s
  without needing to think. Next useful tests: Strata with thinking on, harder/longer tasks, a dense 30B.

## Test A: predicting Alan's TV ratings (2026-11-28)
Harness: [bench/taste_test.py](bench/taste_test.py). 21 rated shows held out (12 loved, 6 ok, 3 disliked); the model sees the other
57 ratings with Alan's notes (`taste-prompt.txt`) and predicts loved/ok/disliked for each. Scored against what he said.
"Clean 12" = the held-out shows Claude had no prior knowledge of (Claude's own blind answers were contaminated for 9 of 21
by earlier chats).

| Predictor | All 21 | Clean 12 | Notes |
|---|---|---|---|
| Always "loved" (baseline) | 12/21 (57%) | 7/12 (58%) | the majority class; **the bar to beat** |
| Claude, blind (contaminated) | 18/21 (86%) | 9/12 (75%) | written before scoring; the 86% is inflated by leakage |
| qwen3:30b, thinking | 11/21 (52%) | 6/12 (50%) | 106 s; balanced accuracy 0.50 |
| qwen3:8b, thinking | 10/21 (48%) | 6/12 (50%) | 209 s |
| qwen3:8b, no thinking | 10/21 (48%) | 7/12 (58%) | 17 s |
| Strata | pending | pending | |

Findings: the local Qwen models did **no better than guessing "loved" every time** (exact and loved-vs-not scores at or below
the baseline). They ignored his notes: the 30B called Severance and The Wire (notes: slow cerebral, "boring") loved, and
Game of Thrones disliked despite House of the Dragon being loved. Only 21 items, one run, and loved-vs-ok is a fuzzy
boundary, so this is a weak negative, not proof; but there is no sign the 8B/30B add taste signal over the prior.

Operational finding: **Windows went to sleep mid-test** (inference is not user activity for Windows' idle timer). The runs
finished first, but a longer run would be cut off. Needs a keep-awake while a job runs (e.g. `powercfg /requestsoverride
process ollama.exe system`, only while the server is running) or the job script should stop it from sleeping.

## RAM question (should we buy 2 × 32 GB?)
- Board supports up to 128 GB; four slots now full of 8 GB sticks. Replace them with one matched 2-stick kit (mixing is
  not advised; two sticks run faster and more reliably than four on AM4).
- More RAM raises what fits, not the speed of the offloaded part: the dense 32B test (2.1 tok/s) shows that part is bound by memory
  *bandwidth*, not capacity. Moving to 2 x 32 GB would help only models too big for 32 GB (MoE models in the 40-80 GB range) and
  would not speed anything up. **Verdict so far: not worth buying for speed.** XMP (DDR4-3200+) is the free first step: it raises bandwidth
  roughly 20% for the offloaded part.
- Cheap related tweak: enable XMP (RAM runs at 2667 MHz).

## Open
- Strata with thinking on; harder tasks; a dense ~30B for the worst case; wake→run→sleep helper ("play mode").
