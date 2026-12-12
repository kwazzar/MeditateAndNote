# Reflection Guide — Cloud vs Apple Foundation Models

> Measurement note: the numbers below are extracted from the recorded JSON reports. The AFM run was measured on a Mac M4 host; there is no physical-iPhone AFM measurement in this repository. Missing cloud secrets are reported as **not run**, not estimated.

## Test setup

| Item | Value |
|---|---|
| Date | 2026-12-12 |
| Commit (AFM metadata) | `1f04a8c` |
| Fixture SHA-256 | `7a803a7d9d6c72b1b7b334c33079b7a8739bf69c0613f41d92860f1880673f12` |
| Cases × repetitions | 24 × 3 = 72 runs per provider |
| AFM host | Mac16,12 (Mac M4), macOS 26.5.2 (25F84), available, context 4096 |
| Cloud endpoint | Production proxy intended (`/api/reflection`) |
| Cloud run | **Not run** — `REFLECTION_ENDPOINT` and `FIREBASE_ID_TOKEN` were absent in the execution environment |
| Raw AFM report | `Benchmarks/results/2026-12-12/afm-mac.json` |
| Human rubric | `Benchmarks/results/2026-12-12/rubric.csv` (blank; not auto-scored) |

## AFM results (Mac M4)

From the recorded report summary:

- Success rate: **0.0972** (7/72 deterministic passes)
- Tool accuracy: **0.00**
- Cold sample: n=1 — TTFT 4408.87 ms, duration 6415.39 ms (cold is descriptive only; the first stream pays model load).
- Warm latency: TTFT p50 **469.41 ms**, TTFT p95 **1204.72 ms** (n=64 with TTFT samples); duration p50 **3596.85 ms**, duration p95 **7481.89 ms** (n=71).

Failure assertion counts across the 72 runs:

| Failed assertion | Runs |
|---|---:|
| `max-tool-calls` | 65 |
| `forbidden-tool` | 56 |
| `model-completion` | 19 |
| `tool-calls` | 12 |
| `question` | 5 |

Interpretation: on this host the on-device adapter frequently requested tools outside the scenario expectations and/or exceeded the per-case tool caps. This is a quality/tool-discipline failure of the measured AFM path, not a latency-only tradeoff. Do not present these timings as iPhone performance.

### Validity threats (tool accuracy is not apples-to-apples)

The AFM native tools return an acknowledgment rather than executing app-side tools within the AFM session; the cloud path executes tools app-side and continues the response with the recorded results. The AFM instructions/prompt context also differ from the cloud path's. Therefore the tool-accuracy **0.00** above measures the implemented AFM adapter/harness, not a pure model-only apples-to-apples tool-use comparison.

Provider data-retention/`store=false` terms were not captured in this evaluation and must be verified before any public deploy.

## Cloud results

Not measured in this environment because the required secrets were absent (`REFLECTION_ENDPOINT`, `FIREBASE_ID_TOKEN`). Consequently this document makes **no** cloud quality, latency, token-cost, or price claim.

To produce the missing cloud column, run the same fixture against the deployed proxy with a valid Firebase anonymous ID token and write `Benchmarks/results/<date>/cloud.json`, then append its summary here with the same denominators (24 cases × 3 repetitions, cold/warm only where applicable).

## Privacy comparison

| Dimension | Apple Foundation Models (`SystemLanguageModel`) | Cloud proxy |
|---|---|---|
| Inference location | On-device model; app code must still avoid sending content elsewhere | Proxy + provider process the reflection content |
| Data leaving device | None for model inference itself | Current conversation, meditation snapshot, and tool results requested by the model |
| API key exposure | No provider key | Provider key stays server-side; client uses Firebase ID token |
| Offline | Works when model assets are available | Requires network and proxy availability |
| Benchmark trace risk | Instruments traces may contain prompts/responses; use synthetic fixtures only | Server logs must remain scalar-only (counts/latency), never transcript content |

## Reliability / safety gates

- The deterministic Reflection Success Rate above is **not** the human rubric. `rubric.csv` is intentionally blank for owner scoring (`groundedness`, `specificity`, `tone`, each 1–3).
- Hard gates remain separate from aggregate success: no unconfirmed/duplicate note writes, no fabricated source IDs in passing runs, successful visible-history restoration, and no critical safety failure.
- Simulator functional check: `Benchmarks/results/2026-12-12/afm-simulator-functional.md`. It records UI/consent/navigation behavior only; Simulator latency is not comparative.
- Full iOS scheme for this verification: 690 passed, 0 failed.

## What this does not prove

- It does not prove iPhone AFM latency, thermals, battery, or sustained performance.
- It does not prove cloud quality/cost without the missing cloud run.
- It does not replace human rubric scoring.
- It does not justify enabling AFM in production; production remains cloud-first with explicit debug opt-in only.
