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

Notes
- A cold first request on qwen3:8b gave 5.3 tok/s (model load plus GPU wake-up) — not representative.
- The 30B is a mixture-of-experts model: only a few billion parameters work per token, so the part in RAM costs little.
  A dense 30B would be much slower; this is not "any 30B runs at 43".
- Not tested yet: anything that spills past ~20 GB, dense models at 30B+, answer quality.

## Strata 0.2.23
Status: Qwen3.8-Flash-Next **Q2_0** (66 GB on disk, needs ~37.6 GB RAM+VRAM) downloading/launching on 2026-11-28 with
`strata launch --family qwen --model q2_0 --context 32k --vision off --tune skip --access local --port 8080 --yes --no-tui`.
Strata's own pick for this machine (32 GB RAM + 12 GB VRAM = 44 GB, 5 GB reserved) was Swift 1.5 IQ2_XS (68 GB).
Results: _pending_.

## RAM question (should we buy 2 × 32 GB?)
- Board supports up to 128 GB; four slots now full of 8 GB sticks. Replace them with one matched 2-stick kit (mixing is
  not advised; two sticks run faster and more reliably than four on AM4).
- More RAM raises what fits, not the speed of the offloaded part (that is bound by memory bandwidth). Decide after the
  Strata and large-model tests.
- Cheap related tweak: enable XMP (RAM runs at 2667 MHz).

## Open
- Strata benchmark and answer-quality check; a dense ~30B for the worst case; wake→run→sleep helper ("play mode").
