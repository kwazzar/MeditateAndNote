# Reflection Guide — Cloud vs Apple Foundation Models

> Measurement note: the numbers below are extracted from the recorded JSON reports. The AFM run was measured on a Mac M4 host; there is no physical-iPhone AFM measurement in this repository. Cloud runs on 2026-12-15 and 2026-12-16 were both quota-limited (30/72 and 33/72 `quotaExceeded` runs), so neither aggregate is a clean cloud quality claim.

## Test setup

| Item | Value |
|---|---|
| Date | AFM 2026-12-12; cloud slow run 2026-12-15; cloud batch run 2026-12-16 |
| Commit (AFM metadata / cloud metadata) | `1f04a8c` / `558e960` (2026-12-15), `67b297e` (2026-12-16 batches) |
| Fixture SHA-256 | `7a803a7d9d6c72b1b7b334c33079b7a8739bf69c0613f41d92860f1880673f12` |
| Cases × repetitions | 24 × 3 = 72 runs per provider |
| AFM host | Mac16,12 (Mac M4), macOS 26.5.2 (25F84), available, context 4096 |
| Cloud endpoint | Production proxy intended (`/api/reflection`) |
| Cloud run | Slow run 2026-12-15 and batch run 2026-12-16 (3 batches × 8 cases, `--delay-ms 30000` between runs, 75s between batches, fresh anonymous token per batch); production `REFLECTION_DAILY_LIMIT` temporarily raised to 500 for each eval and restored to 20 afterwards. Both still quota-limited |
| Raw AFM report | `Benchmarks/results/2026-12-12/afm-mac.json` |
| Raw cloud reports | `Benchmarks/results/2026-12-15/cloud.json`, `Benchmarks/results/2026-12-16/cloud.json` (+ per-batch files) |
| Human rubric | `Benchmarks/results/2026-12-12/rubric.csv`, `Benchmarks/results/2026-12-15/rubric.csv`, `Benchmarks/results/2026-12-16/rubric.csv` (blank; not auto-scored) |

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

## Cloud results (slow/batch runs, quota-limited)

Slow run 2026-12-15 (`Benchmarks/results/2026-12-15/cloud.json`, 30s delay between runs):
success rate **0.6389** (46/72), tool accuracy **0.8333**, provider stream calls **245**,
but **30/72** runs still ended in `quotaExceeded`.

Batch run 2026-12-16 (`Benchmarks/results/2026-12-16/cloud.json`, merged from
`batch-01/02/03-cloud.json`; 3 batches × 8 cases, 30s delay between runs, 75s between
batches, fresh anonymous token per batch):

- Success rate: **0.5972** (43/72 deterministic passes)
- Tool accuracy: **0.5833** (7/12 runs with tool expectations)
- Provider stream calls total: **257**
- Runs with typed error `quotaExceeded`: **33/72**

Neither aggregate is a clean cloud quality score: Vercel logs showed our Redis limit was
`500` during both runs, so the quota failures are upstream Groq rate limiting, not the
proxy's per-subject cap. Batch 1 (quality + first tool cases) was mostly clean except
real `tool-matching` failures; from `context-relaunch` onward most failures are quota,
so those 0/3 case scores are not trustworthy quality signals.

Closed-beta sizing (checked 2026-12-22 against Groq's official rate-limit and
"Your Data" docs): the current model `openai/gpt-oss-120b` free limits are
**10 RPM / 100 RPD / 8K TPM / 200K TPD at organization level**. That quota only
broke because the same key also ran evals (~250 calls). For a closed beta of
~5 users doing ~2 reflections/day at ~5 provider calls per reflection, expected
load is ~50 calls/day — inside 100 RPD, but with little headroom: the worst
case (tool continuation on every follow-up) is ~7 calls/reflection, and the
proxy counter increments per provider stream, so a beta deploy should also
lower `REFLECTION_DAILY_LIMIT` (e.g. ~10 ≈ 2 reflections/user/day) to protect
the shared quota. Moving eval to Gemini (synthetic fixtures only) keeps the
Groq production quota untouched. The docs' rate-limit table currently lists no
chat model above 100 RPD on the free plan, so do not plan around a 1000-RPD
model without rechecking the account's Limits page.

Groq data terms (official "Your Data" page): usage metadata is always retained
but never contains customer inputs/outputs; inference customer data is **not
retained by default**, except temporary reliability/abuse-monitoring logs
(retained up to 30 days) unless the organization opts out / enables **Zero Data
Retention** in Console → Settings → Data Controls (available to all customers;
enabled for this organization on 2026-12-23, Global ZDR on).
Retained customer data sits in GCP buckets in the US. So a closed beta on Groq
free is defensible only with ZDR explicitly enabled (or the reliability-log
opt-out confirmed) — “ZDR by default” is not literally accurate.

Failed assertion counts for the 2026-12-16 merged run:

| Failed assertion | Runs |
|---|---:|
| `model-completion` | 25 |
| `tool-calls` | 5 |
| `max-tool-calls` | 5 |
| `cancel` | 3 |
| `retry-idempotent` | 3 |

No cloud token-cost or price claim is made: the app protocol does not report usage, and
both runs were quota-limited.

## Gemini native adapter (local diagnostic, 2026-12-22)

The proxy gained an opt-in native Gemini branch (`REFLECTION_PROVIDER=gemini`; Groq
remains the default and there is no silent cross-provider fallback). It builds
`streamGenerateContent` payloads with reconstructed `functionCall` /
`functionResponse` turns from the client's tool traces, and parses native
`candidates[].content.parts[]` back into the app's SSE events. Production was not
changed or redeployed for this diagnostic.

Measured locally through a throwaway dev harness (fake verifier/counter, synthetic
fixtures only; the proxy default model `gemini-3.5-flash-lite` was used because
`GEMINI_MODEL` was not set — the eval JSON does not record a model name):

- All 24 cases in 3 batches × 8 cases × 3 repetitions (`--delay-ms 6000`):
  `Benchmarks/results/2026-12-16/gemini-native-batch-01-cloud.json`,
  `gemini-native-batch-02-cloud.json`, `gemini-native-batch-03-cloud.json`
- Deterministic passes: **69/72**, success rate **0.9583**; tool accuracy **1.00**
  in the batches that report it (batch 3 has no tool-expectation runs)
- Provider stream calls total: **186**
- Latency: duration p50 **4412 ms**, p95 **9285 ms**, max **17975 ms**;
  TTFT p50 **1321 ms**, p95 **7081 ms**, max **13016 ms** (n=67)

Failed runs (3/72): `context-limit` rep 1 called `findReflections` although the
case expected no tools (`forbidden-tool`, `max-tool-calls`); `context-limit` rep 2
and `note-discarded` rep 1 ended in upstream `quotaExceeded` with the static
fallback. Only `context-limit` never passed cleanly (1/3); all tool-expectation
cases (`tool-practice`, `tool-matching`, `tool-absent`, `tool-injection`,
`tool-write-refusal`) passed 3/3.

A synthetic direct check showed why the signature round-trip exists: replaying a
Gemini `functionCall` without its `thoughtSignature` returns HTTP 400
("Function call is missing a thought_signature in functionCall parts"), while the
replayed call with the signature completes normally. The signature therefore
round-trips through `tool.request` → `ReflectionToolTrace` → proxy payload.

This is a full 24-case deterministic run but not a production claim: it ran
through a local harness with a fake verifier/counter rather than the deployed
endpoint, the human rubric is still blank, token cost was not captured, and
three runs still recorded upstream `quotaExceeded`.

Terms/pricing checked 2026-12-22 against Google's official Gemini API pages
(pricing page and Additional Terms effective 2026-03-23):

- `gemini-3.5-flash-lite` (Standard): free tier is free of charge for input and
  output tokens; paid tier is **$0.30 / 1M input** and **$2.50 / 1M output**
  tokens (output includes thinking tokens). Batch API is half that.
- **Free tier is not usable for real user reflections.** Under the Unpaid
  Services terms Google may use submitted content and responses to provide,
  improve, and develop its products (including ML), human reviewers may read,
  annotate, and process API input/output, and Google explicitly instructs:
  "Do not submit sensitive, confidential, or personal information to the
  Unpaid Services." Synthetic fixtures only.
- **Paid tier** (project linked to an active billing account): prompts and
  responses are not used to improve Google's products and are processed under
  Google's Data Processing Addendum; prompts/responses are logged for a
  limited period solely for prohibited-use detection and legal disclosures.
- Regional rule: in the EEA, Switzerland, and the UK only Paid Services may be
  used when making API clients available to users there — including when the
  free quota is used.
- Rate limits are per project/model/tier (RPM/TPM/RPD, viewable in AI Studio)
  and are not guaranteed; this matches the burst `quotaExceeded` runs observed
  locally at `--delay-ms 500`.

Staging check (2026-12-22): a Vercel **preview** deployment of the same commit
ran with `REFLECTION_PROVIDER=gemini` in preview env only (production remains
the Groq deployment, unchanged). Real Firebase anonymous auth was verified,
including a `practiceSummary` tool round-trip whose replayed call carried the
returned `thoughtSignature` and completed with text. A deployed-endpoint eval
subset (`quality-calm`, `quality-mixed`, `tool-practice`, `tool-matching` × 3,
`--delay-ms 6000`) passed **12/12** with tool accuracy 1.00:
`Benchmarks/results/2026-12-22/gemini-staging-preview.json`. The preview shares
the production Firebase project and Redis counter (env vars targeted at
Production+Preview; preview daily limit is 0), so this verifies the deployed
path but is not a production switch.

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
- Full iOS scheme for this verification: 698 passed, 0 failed.

## What this does not prove

- It does not prove iPhone AFM latency, thermals, battery, or sustained performance.
- It does not prove clean cloud quality/cost: the 2026-12-15 slow run had 30/72 and the 2026-12-16 batch run had 33/72 `quotaExceeded` runs, and token cost was not captured.
- It does not replace human rubric scoring.
- It does not justify enabling AFM in production; production remains cloud-first with explicit debug opt-in only.
