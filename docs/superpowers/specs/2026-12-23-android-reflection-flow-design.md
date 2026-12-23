# Android Reflection Flow — Design (JSON-bridge)

Date: 2026-12-23. Approved approach: **A — JSON `_cdecl` bridge in CoreJNI**
(the proven AIDraft pattern), not direct generated bindings and not a Kotlin
rewrite of the aggregate.

## Why

- Core already owns the domain: `ReflectionConversation` invariants (fixed
  opener, ≤3 model follow-ups, unique call/trace IDs, saved immutability),
  wire contract (`ReflectionRemoteProtocol`), and store/consent protocols.
- Android has zero Reflection code, but every building block exists:
  AIDraft bridge + provider transport, NoteEditor ViewModel pattern,
  AppContainer factories, opacity-blob persistence precedents.
- Generated `com.mn.core.Reflection*` bindings exist but are unproven from
  Kotlin (AsyncThrowingStream, Codable persistence, and a documented Swift 6.4
  optimizer crash on new async-protocol conformances in CoreJNI). The JSON
  bridge avoids all three: Swift exposes stateless commands over the encoded
  conversation JSON; Kotlin owns storage and orchestration.

## Design

### Swift bridge (`ReflectionBridge.swift`, CoreJNI)

Stateless commands, one JSON envelope out:
`{"ok":true,"conversation":{…}}` / `{"ok":false,"error":"<kind>"}`.

- `createConversation(...)` — snapshot scalars in (millis-based dates, no
  Codable-date ambiguity), returns encoded conversation.
- `conversationView(json)` — UI-friendly projection (millis dates, raw tool
  traces embedded verbatim for the wire body).
- `appendUser / appendModel / appendTrace / setProposal / markSaved` —
  decode aggregate, apply the Core mutator, re-encode. `appendTrace` takes
  Kotlin-friendly bare fields and builds the enum-wrapped `ReflectionToolTrace`
  (including optional `thoughtSignature`) in Swift.
- `practiceSummary(excludeSessionId, beforeMillis, daysBack, currentStreak)` —
  reads sessions via the existing synchronous `KotlinMediationSessionStore`
  core, so Kotlin never parses session payloads.

### Session identity

`SessionRecorder` gains `recordWithSession` returning
`{sessionId, completedAtMillis, durationSeconds}` JSON. The old `record`
(1/0) is unchanged. `MeditationRepository.recordSessionReturning` surfaces it;
Breathing's Finished state carries sessionId/completedAt into the guided
navigation args. This is required so `practiceSummary` can exclude the
just-recorded session, exactly like iOS.

### Kotlin

- `domain/reflection`: view/request/tool data classes, `ReflectionRepository`
  and `ReflectionGenerator` interfaces, safety gate (ported EN+UA phrases,
  normalized matching), strict tool-request codec.
- `data/reflection`: `ReflectionBridge` externals, SharedPrefs opaque
  conversation storage + consent flag, `CloudReflectionGenerator`
  (`HttpURLConnection` SSE line loop; terminal `tool.request`; 429→quota,
  timeouts typed), Firebase anonymous token provider (null → typed
  `unavailable`), tool executor (`practiceSummary` via bridge,
  `findReflections` over saved conversations only).
- `presentation/reflection`: StateFlow ViewModel mirroring iOS semantics
  (safety gate before persist/network, consent stash, ≤2 tool requests per
  response, proposal at follow-up cap, idempotent save keyed by conversation
  ID), Compose screen (chat, streaming, proposal edit/save/discard, consent,
  crisis support, conflict, failure/retry).
- Navigation: `reflection/{conversationId}` (resume), `reflectionNew/…`
  (guided, snapshot scalars as args), Guided button on Finished, resume row
  on Home. `REFLECTION_ENDPOINT` BuildConfig mirrors `AI_DRAFT_ENDPOINT`.

### Firebase prerequisite (manual, blocks live cloud only)

Android ships a dummy gitignored `google-services.json`
(`meditate-and-note-dev`); the proxy pins audience to `meditateandnote`.
Register `com.mn.android` in the `meditateandnote` project, enable Anonymous
sign-in, provide the real `google-services.json`. Until then the generator
returns typed `unavailable` and the full UI/logic still works and is testable.

## Non-goals

- No server changes (multi-project verifier is a separate decision).
- No AFM/on-device generator on Android.
- No Room migration; SharedPrefs opaque docs match the single-active scale.

## Verification

- JVM unit tests: safety gate, tool codec, ViewModel send/tool/save flow.
- `./gradlew assembleDebug` + install/launch on SM-A245F; guided entry opens
  the screen (typed `unavailable` until Firebase config lands).
