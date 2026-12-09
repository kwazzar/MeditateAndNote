# Post-meditation Reflection Guide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a bounded post-meditation reflection conversation with streamed cloud responses, two read-only tools, restorable local context, safe note/streak saving, and a same-host cloud-versus-AFM evaluation.

**Architecture:** A new Reflection aggregate lives in `MeditateAndNoteCore`; iOS owns CoreData, manager, tools, SwiftUI, and cloud transport. The Vercel endpoint owns the provider key, pinned model, system instructions, tool schemas, and quotas. A separate benchmark package reuses the domain and protocol types for an iOS Simulator functional check and a macOS M4 latency/quality run.

**Tech Stack:** Swift 6, SwiftUI, Observation, CoreData, URLSession/SSE, Apple Foundation Models (`SystemLanguageModel`, benchmark only), Vercel Node function, Groq, Firebase ID-token auth, Node test runner.

**Spec:** `docs/superpowers/specs/2026-12-09-post-meditation-reflection-guide-design.md`

## Scope

This plan implements the iOS/cloud/eval slice. It does **not** implement the Android port; that follows the validated contract in a later plan.

## Global Constraints

- Production is cloud-first; Apple AFM is never a silent fallback and runs only with explicit debug benchmark opt-in (`REFLECTION_ENABLE_AFM_BENCHMARK=1`).
- Only read-only tools: `practiceSummary` and `findReflections`. No model write tools.
- Maximum 3 model follow-up questions per conversation; the fixed app opener does not count.
- Maximum one unfinished conversation globally.
- Only an approved note save creates a Note and only `.noteCreated` updates streak.
- Note ID for a saved reflection is deterministic: `NoteID(rawValue: conversation.id)`.
- The server receives only the current reflection request, bounded tool results, and meditation snapshot.
- Partial model output is never persisted as a completed assistant message.
- Local crisis check runs before any network request for the current user message.
- Server logs contain no prompt, response, note ID, transcript, or tool content.
- Provider key exists only in server secrets, never app code or Git.
- Public reflection traffic fails closed if auth or the distributed quota store fails.
- Latency results are labeled Mac M4, never iPhone; Simulator latency is diagnostic only.
- Domain files must not import CoreData, SwiftUI, or UIKit.
- iOS verification destination: `platform=iOS Simulator,name=iPhone 17,OS=latest`.

## Review Focus

- Crisis text must never reach the network or persistence: pinned by `ReflectionSafetyGateTests` and `ReflectionViewModelCrisisTests`.
- Retry/save ambiguity must not create duplicate notes or streak credit: pinned by `ReflectionManagerTests` and `ReflectionViewModelSaveTests`.
- Tool input must be bounded and injection-resistant: pinned by `ReflectionToolTests`.
- Cancellation must leave no partial assistant turn and no duplicate user turn: pinned by `ReflectionConversationTests` and `ReflectionViewModelStreamingTests`.
- Relaunch must restore the active conversation, including unsaved proposal state: pinned by `CoreDataReflectionConversationStoreTests` and `ReflectionViewModelResumeTests`.
- The comparison report must not claim iPhone AFM latency: pinned by `ReflectionEvalReportTests`.

---

### Task 1: Core Reflection aggregate and store contract

**Files:**
- Create: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/ReflectionModels.swift`
- Create: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/ReflectionConversationStore.swift`
- Create: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/ReflectionGeneration.swift`
- Test: `MeditateAndNoteTests/ReflectionConversationTests.swift`

**Interfaces:**
- Produces:
  - `public struct ReflectionConversation`
  - `public struct ReflectionMeditationSnapshot`
  - `public struct ReflectionMessage`
  - `public struct NoteProposal`
  - `public struct ReflectionToolTrace`
  - `public enum ReflectionConversationError: Error, Equatable`
  - `public protocol ReflectionConversationStore: Sendable`
  - `public enum ReflectionGenerationMode`, `public struct ReflectionGenerationRequest`, `public enum ReflectionStreamEvent`, `public struct ReflectionResponse`, `public enum ReflectionGenerationError: Error, Equatable`, `public protocol ReflectionGenerating: Sendable`

- [ ] **Step 1: Write the failing aggregate tests**

Use these names and assertions in `ReflectionConversationTests`:

```swift
func testConversationStoresOpenerUserModelAndProposal() async throws
func testFourthModelFollowUpIsRejected() async throws
func testDuplicateModelCallIDIsRejected() async throws
func testCancelledPartialTextIsNotPersisted() async throws
func testProposalBecomesSavedIdempotently() async throws
```

Pin these invariants in the tests: the opener is an app-sourced assistant message; `maxModelFollowUps == 3`; a fourth model follow-up throws `.followUpLimitReached`; a duplicate model `sourceCallID` throws `.duplicateResponse`; a `saved` conversation rejects another proposal; `markSaved` with the same note ID is a no-op and with a different note ID throws `.differentSavedNote`.

- [ ] **Step 2: Run the test and verify it fails**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionConversationTests
```

Expected: FAIL — `ReflectionConversation` and related types are not defined.

- [ ] **Step 3: Implement the Core types**

Use this exact model shape:

```swift
public struct ReflectionMeditationSnapshot: Codable, Hashable, Sendable {
    public let meditationID: MeditationID
    public let title: String
    public let category: String
    public let completedAt: Date
    public let durationSeconds: TimeInterval
}

public struct ReflectionMessage: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public enum Source: String, Codable, Sendable { case app, model }
    public let id: UUID
    public let role: Role
    public let source: Source?
    public let sourceCallID: String?
    public let text: String
    public let createdAt: Date
}

public struct ReflectionConversation: Identifiable, Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case active, saved }
    public static let maxModelFollowUps = 3

    public let id: UUID
    public let meditationSessionID: SessionID
    public let meditationSnapshot: ReflectionMeditationSnapshot
    public private(set) var messages: [ReflectionMessage]
    public private(set) var toolTraces: [ReflectionToolTrace]
    public private(set) var status: Status
    public private(set) var proposal: NoteProposal?
    public private(set) var savedNoteID: NoteID?
    public private(set) var createdAt: Date
    public private(set) var updatedAt: Date

    public init(id: UUID = UUID(), meditationSessionID: SessionID, meditationSnapshot: ReflectionMeditationSnapshot)
    public mutating func appendUserMessage(_ text: String, at date: Date = .now) throws
    public mutating func appendModelMessage(callID: String, text: String, at date: Date = .now) throws
    public mutating func recordToolTrace(_ trace: ReflectionToolTrace) throws
    public mutating func setProposal(body: String, at date: Date = .now) throws
    public mutating func markSaved(noteID: NoteID, at date: Date = .now) throws
}
```

The initializer immediately appends the fixed opener as an app assistant message with text `How do you feel after this practice?` and `sourceCallID == nil`.

Define `NoteProposal` as `id: UUID`, `body: String`, `createdAt: Date`, all `Codable, Hashable, Sendable`.

- [ ] **Step 4: Implement generation contracts**

In `ReflectionGeneration.swift` define:

```swift
public enum ReflectionGenerationMode: String, Codable, Sendable { case followUp, proposal }

public struct ReflectionGenerationRequest: Codable, Hashable, Sendable {
    public let conversationID: UUID
    public let snapshot: ReflectionMeditationSnapshot
    public let mode: ReflectionGenerationMode
    public let messages: [ReflectionMessage]
    public let toolTraces: [ReflectionToolTrace]
    public let modelFollowUpCount: Int
}

public struct ReflectionToolRequest: Codable, Hashable, Sendable {
    public let callID: String
    public let tool: ReflectionToolName
    public let arguments: ReflectionToolArguments
}

public struct ReflectionResponse: Codable, Hashable, Sendable {
    public let callID: String
    public let text: String
}

public enum ReflectionStreamEvent: Sendable {
    case textDelta(String)
    case toolRequest(ReflectionToolRequest)
    case completed(ReflectionResponse)
}

public enum ReflectionGenerationError: Error, Equatable, Sendable {
    case unavailable
    case cancelled
    case protocolInvalid(String)
    case providerUnavailable
    case quotaExceeded
    case timeout
}

public protocol ReflectionGenerating: Sendable {
    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error>
}
```

`ReflectionToolName`, `ReflectionToolArguments`, `ReflectionToolResult`, and `ReflectionToolTrace` must be in `ReflectionModels.swift`:

```swift
public enum ReflectionToolName: String, Codable, Sendable { case practiceSummary, findReflections }

public struct PracticeSummaryQuery: Codable, Hashable, Sendable { public let daysBack: Int }
public struct FindReflectionsQuery: Codable, Hashable, Sendable {
    public let query: String?
    public let limit: Int
}
public enum ReflectionToolArguments: Codable, Hashable, Sendable {
    case practiceSummary(PracticeSummaryQuery)
    case findReflections(FindReflectionsQuery)
}

public struct PracticeSummary: Codable, Hashable, Sendable {
    public let sessionCount: Int
    public let totalMinutes: Int
    public let currentStreakDays: Int
}

public struct ReflectionExcerpt: Codable, Hashable, Sendable {
    public let noteID: NoteID
    public let title: String
    public let date: Date
    public let text: String
}

public enum ReflectionToolResult: Codable, Hashable, Sendable {
    case practiceSummary(PracticeSummary)
    case reflections([ReflectionExcerpt])
}

public struct ReflectionToolTrace: Codable, Hashable, Sendable {
    public let callID: String
    public let tool: ReflectionToolName
    public let arguments: ReflectionToolArguments
    public let result: ReflectionToolResult?
    public let sourceNoteIDs: [NoteID]
}
```

Also create `ReflectionConversationStore`:

```swift
public protocol ReflectionConversationStore: Sendable {
    func fetch(id: UUID) async throws -> ReflectionConversation?
    func fetchActive() async throws -> ReflectionConversation?
    func fetch(savedNoteIDs: [NoteID]) async throws -> [ReflectionConversation]
    func save(_ conversation: ReflectionConversation) async throws
    func delete(id: UUID) async throws
    func deleteAll() async throws
}
```

- [ ] **Step 5: Run the test and verify it passes**

Run the Task 1 test command.

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection \
  MeditateAndNoteTests/ReflectionConversationTests.swift
git commit -m "feat: add reflection conversation aggregate"
```

---

### Task 2: Reflection manager and in-memory store

**Files:**
- Create: `MeditateAndNote/Persistence/InMemoryReflectionConversationStore.swift`
- Create: `MeditateAndNote/Services/Reflection/ReflectionManager.swift`
- Test: `MeditateAndNoteTests/ReflectionManagerTests.swift`

**Interfaces:**
- Consumes: `ReflectionConversation`, `ReflectionConversationStore`, `NoteID`, `SessionID`.
- Produces:

```swift
public protocol ReflectionProvidable: Sendable {
    func conversation(id: UUID) async throws -> ReflectionConversation?
    func activeConversation() async throws -> ReflectionConversation?
    func savedReflectionExcerpts(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt]
}

public protocol ReflectionManageable: Sendable {
    func start(snapshot: ReflectionMeditationSnapshot) async throws -> ReflectionConversation
    func appendUserMessage(conversationID: UUID, text: String) async throws -> ReflectionConversation
    func appendModelMessage(conversationID: UUID, callID: String, text: String) async throws -> ReflectionConversation
    func recordToolTrace(conversationID: UUID, trace: ReflectionToolTrace) async throws -> ReflectionConversation
    func setProposal(conversationID: UUID, body: String) async throws -> ReflectionConversation
    func discard(conversationID: UUID) async throws
    func markSaved(conversationID: UUID, noteID: NoteID) async throws -> ReflectionConversation
    func deleteConversations(forNoteIDs noteIDs: [NoteID]) async throws
}

public enum ReflectionOperationError: Error, Equatable {
    case loadFailed
    case saveFailed
    case deleteFailed
    case activeConversationExists
    case conversationNotFound
}

public final actor ReflectionManager: ReflectionProvidable, ReflectionManageable
```

- [ ] **Step 1: Write failing manager/store tests**

Create `ReflectionManagerTests` with:

```swift
func testStartReusesActiveConversationForSameSession()
func testStartWithDifferentSessionRequiresExplicitDecision()
func testAppendUserAndModelMessagesPersistsCompletedTurnsOnly()
func testSetProposalThenMarkSavedIsIdempotent()
func testDiscardRemovesConversationAndCreatesNoNote()
func testDeleteConversationsForNoteIDsRemovesSavedReflection()
func testSavedReflectionExcerptsAreBoundedTo500CharactersAndThreeResults()
```

Use `InMemoryReflectionConversationStore`, an `InMemoryNoteDataSource`, and a `NoteManager` seeded with saved reflection notes.

- [ ] **Step 2: Run the tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionManagerTests
```

Expected: FAIL — manager/store types are missing.

- [ ] **Step 3: Implement the in-memory store and manager**

`InMemoryReflectionConversationStore` follows `InMemoryNoteDataSource`: a `final actor`, seeded by init, upserts by ID, and sorts active lookup by `updatedAt`.

`ReflectionManager` wraps the store and reads saved notes through `NoteProvidable`. It enforces one active conversation globally. `savedReflectionExcerpts` reads only conversations with `savedNoteID`, fetches those notes, applies `NoteFilter.matches`, sorts newest first, and truncates each excerpt to 500 characters.

- [ ] **Step 4: Run the tests and verify they pass**

Run the Task 2 test command.

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add MeditateAndNote/Persistence/InMemoryReflectionConversationStore.swift \
  MeditateAndNote/Services/Reflection/ReflectionManager.swift \
  MeditateAndNoteTests/ReflectionManagerTests.swift
git commit -m "feat: add reflection manager"
```

---

### Task 3: Read-only tools and history providers

**Files:**
- Create: `MeditateAndNote/Services/Reflection/PracticeHistoryProvider.swift`
- Create: `MeditateAndNote/Services/Reflection/SavedReflectionHistoryProvider.swift`
- Create: `MeditateAndNote/Services/Reflection/ReflectionToolCoordinator.swift`
- Modify: `MeditateAndNote/Persistence/CoreDataSessionStore.swift`
- Test: `MeditateAndNoteTests/ReflectionToolTests.swift`

**Interfaces:**
- Consumes: `CoreDataSessionStore`, `StreakActivityStore`, `ReflectionProvidable`, `NoteProvidable`, `NoteFilter`, `ReflectionToolRequest`.
- Produces:

```swift
public protocol PracticeHistoryProvidable: Sendable {
    func summary(excludingSessionID: SessionID, before: Date, daysBack: Int) async throws -> PracticeSummary
}

public protocol SavedReflectionHistoryProvidable: Sendable {
    func find(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt]
}

public protocol ReflectionToolExecuting: Sendable {
    func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult
}

public final class ReflectionToolCoordinator: ReflectionToolExecuting
public final class CoreDataPracticeHistoryProvider: PracticeHistoryProvidable
public final class SavedReflectionHistoryProvider: SavedReflectionHistoryProvidable
```

- [ ] **Step 1: Add a bounded interval read to `CoreDataSessionStore`**

Add this public method to the existing concrete store without changing `MeditationSessionStore`:

```swift
func sessions(in interval: DateInterval, excluding id: SessionID? = nil) async -> [MeditationSession]
```

Filter `completedAt >= interval.start && completedAt < interval.end` and omit the excluded session ID.

- [ ] **Step 2: Write failing tool tests**

Create `ReflectionToolTests` with:

```swift
func testPracticeSummaryExcludesCurrentSessionAndBoundsWindowTo30Days()
func testFindReflectionsReadsOnlySavedReflectionNotes()
func testFindReflectionsCapsResultsAtThreeAndTextAt500Characters()
func testUnknownToolOrMalformedArgumentsAreRejected()
func testInjectedSourceNoteIDDoesNotReachPersistence()
```

Use fake stores/providers for deterministic dates. The injection test must prove `ReflectionToolCoordinator` does not pass raw model-controlled note IDs into the history provider.

- [ ] **Step 3: Run the tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionToolTests
```

Expected: FAIL.

- [ ] **Step 4: Implement the providers and coordinator**

- `CoreDataPracticeHistoryProvider` computes `sessionCount`, `totalMinutes` with `Int((seconds / 60).rounded(.down))`, and `currentStreakDays` from `StreakActivityStore.load()?.currentStreak ?? 0`.
- `SavedReflectionHistoryProvider` filters only saved reflection notes, sorts newest first, and truncates excerpt text to 500 characters.
- `ReflectionToolCoordinator`:
  - rejects empty `callID`, unknown tools, malformed arguments, and extra fields through `ReflectionGenerationError.protocolInvalid`;
  - fixes `practiceSummary` to `daysBack == 30`;
  - clamps `findReflections.limit` to `1...3` and query length to 120;
  - performs at most one provider call per request;
  - never accepts a note ID directly from tool arguments.

- [ ] **Step 5: Run the tests and verify they pass**

Run the Task 3 test command.

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add MeditateAndNote/Services/Reflection \
  MeditateAndNote/Persistence/CoreDataSessionStore.swift \
  MeditateAndNoteTests/ReflectionToolTests.swift
git commit -m "feat: add bounded reflection tools"
```

---

### Task 4: CoreData reflection store

**Files:**
- Create: `MeditateAndNote/Persistence/CoreDataReflectionConversationStore.swift`
- Modify: `MeditateAndNote/Persistence/CoreDataManager.swift:14-25`
- Modify: `MeditateAndNote/Persistence/CoreDataManager.swift` entity registration block near lines 498-503
- Test: `MeditateAndNoteTests/CoreDataReflectionConversationStoreTests.swift`

**Interfaces:**
- Consumes: `ReflectionConversationStore`, `CoreDataManager`.
- Produces:

```swift
final class CoreDataReflectionConversationStore: ReflectionConversationStore
```

- [ ] **Step 1: Write a failing round-trip test**

Create `CoreDataReflectionConversationStoreTests` using `CoreDataManager(inMemory: true)`:

```swift
func testSaveAndFetchReflectionRoundTripsMessagesToolTracesAndProposal()
func testFetchActiveReturnsOnlyActiveConversation()
func testFetchSavedNoteIDsReturnsLinkedConversationOnly()
func testSessionIDUniquenessPreventsSecondConversation()
func testDeleteActiveAndSavedConversations()
```

- [ ] **Step 2: Run the test and verify it fails**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/CoreDataReflectionConversationStoreTests
```

Expected: FAIL.

- [ ] **Step 3: Add the entity and store**

Add to `CDEntity`:

```swift
static let reflectionConversation = "CDReflectionConversation"
```

Programmatic entity attributes:

- `id`: UUID, non-optional
- `meditationSessionID`: UUID, non-optional
- `meditationSnapshotJSON`: Binary/Data
- `messagesJSON`: Binary/Data
- `toolTracesJSON`: Binary/Data
- `statusRaw`: String
- `proposalJSON`: optional Binary/Data
- `savedNoteID`: optional UUID
- `createdAt`: Date
- `updatedAt`: Date

Set uniqueness constraints to `[[reflectionID], [reflectionSessionID]]`. Store aggregate value objects as JSON data, following `CoreDataAIDraftSessionStore`. Mapping and `NSManagedObject` handling stay inside `CoreDataReflectionConversationStore`.

- [ ] **Step 4: Run the test and verify it passes**

Run the Task 4 test command.

Expected: PASS.

- [ ] **Step 5: Run the full CoreData regression subset**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/CoreDataManagerTests \
  -only-testing:MeditateAndNoteTests/CoreDataReflectionConversationStoreTests
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add MeditateAndNote/Persistence \
  MeditateAndNoteTests/CoreDataReflectionConversationStoreTests.swift
git commit -m "feat: persist reflection conversations"
```

---

### Task 5: Shared reflection protocol and iOS cloud client

**Files:**
- Create: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/ReflectionRemoteProtocol.swift`
- Create: `MeditateAndNote/Services/Reflection/ReflectionSSEParser.swift`
- Create: `MeditateAndNote/Services/Reflection/CloudReflectionService.swift`
- Test: `MeditateAndNoteTests/ReflectionRemoteProtocolTests.swift`
- Test: `MeditateAndNoteTests/CloudReflectionServiceTests.swift`

**Interfaces:**
- Consumes: `ReflectionGenerationRequest`, `ReflectionStreamEvent`, `ReflectionToolTrace`.
- Produces:

```swift
public enum ReflectionRemoteProtocol {
    public static func proxyRequestBody(for request: ReflectionGenerationRequest) throws -> Data
    public static func wireEvent(name: String, data: String) throws -> ReflectionSSEWireEvent?
}

public struct ReflectionSSEWireEvent: Equatable, Sendable {
    public let name: String
    public let data: Data
}

struct ReflectionSSEParser {
    mutating func consume(_ line: String) -> ReflectionSSEWireEvent?
}

final class CloudReflectionService: ReflectionGenerating {
    init(endpoint: String, tokenProvider: ReflectionAuthTokenProviding, session: URLSession = .shared)
}

protocol ReflectionAuthTokenProviding: Sendable {
    func token() async throws -> String
}
```

- [ ] **Step 1: Write failing protocol/parser tests**

`ReflectionRemoteProtocolTests` must assert:

```swift
func testProxyRequestBodyContainsOnlyBoundedCanonicalFields()
func testMessagesAreCappedAtEightAndEachTextAt2000Characters()
func testToolTracesAreCappedAtThree()
func testWireEventDecoderRejectsUnknownAppEvents()
```

The request body contains only `conversationID`, `mode`, `meditation`, `messages`, and `toolTraces`; it contains no model, API key, token, or system prompt.

- [ ] **Step 2: Write failing cloud-client tests**

Use a custom `URLProtocol` in `CloudReflectionServiceTests`:

```swift
func testAuthorizationUsesTokenProviderAndEmitsTextDeltas()
func testToolRequestBecomesToolEventAndCompletesRequestWithoutText()
func testProviderErrorMapsToTypedFailure()
func testQuotaResponseMapsToQuotaExceeded()
func testCancellationStopsConsumingEvents()
```

Fake SSE bodies use these exact app event names: `text.delta`, `tool.request`, `completed`, `error`, `done`.

- [ ] **Step 3: Run the tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionRemoteProtocolTests \
  -only-testing:MeditateAndNoteTests/CloudReflectionServiceTests
```

Expected: FAIL.

- [ ] **Step 4: Implement protocol, parser, and client**

- `ReflectionRemoteProtocol` owns request encoding, cap checks, and app-event decoding, so Android can reuse it later.
- `ReflectionSSEParser` only accumulates `event:`/`data:` lines and dispatches on blank lines; it delegates decoding to `ReflectionRemoteProtocol.wireEvent`.
- `CloudReflectionService` sends `POST` with `Authorization: Bearer <token>`, `Accept: text/event-stream`, and consumes `URLSession.bytes`.
- Accumulate `text.delta` into the completed response text.
- A `tool.request` ends with a typed `.toolRequest`; do not fabricate text.
- `done` emits `.completed`; a missing completed response after `done` is `.protocolInvalid`.
- Cancellation propagates through `Task.cancel()` and does not call completion callbacks.

- [ ] **Step 5: Run the tests and verify they pass**

Run the Task 5 test command.

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection \
  MeditateAndNote/Services/Reflection \
  MeditateAndNoteTests/ReflectionRemoteProtocolTests.swift \
  MeditateAndNoteTests/CloudReflectionServiceTests.swift
git commit -m "feat: stream reflection responses"
```

---

### Task 6: Vercel reflection proxy with auth and quotas

**Files:**
- Create: `server/api/reflection.ts`
- Modify: `server/package.json`
- Test: `server/test/reflection.test.ts`

**Interfaces:**
- Consumes: app request body from `ReflectionRemoteProtocol`.
- Produces app SSE event names exactly as Task 5.

- [ ] **Step 1: Install server JWT dependency**

Run:

```bash
npm install jose
```

Expected: `jose` is added to `server/package.json`.

- [ ] **Step 2: Write failing proxy tests**

Create `server/test/reflection.test.ts` using the same fake response pattern as `server/test/draft.test.ts`:

```typescript
test("reflection rejects an unauthenticated request");
test("reflection verifies issuer audience and subject of a firebase id token");
test("reflection rejects oversized messages tool traces and invalid mode");
test("reflection pins model caps and tool schemas");
test("reflection streams app events and one tool request ends the response");
test("reflection fails closed when the distributed quota store fails");
test("reflection does not log message tool or response content");
```

Inject the token verifier into `createReflectionHandler`; only the production export uses Firebase verification.

- [ ] **Step 3: Run tests and verify they fail**

Run:

```bash
cd server && npm test
```

Expected: FAIL — `/api/reflection.ts` does not exist.

- [ ] **Step 4: Implement the endpoint**

Keep the handler self-contained under `server/api/`. It must:

- verify a Firebase ID token with issuer `https://securetoken.google.com/${FIREBASE_PROJECT_ID}`, audience `${FIREBASE_PROJECT_ID}`, using Google's securetoken JWKS;
- count requests by verified subject plus client IP in Redis;
- default daily limit to `20` and return `503 quota_unavailable` if the quota store fails;
- pin model with `REFLECTION_MODEL || GROQ_MODEL || "llama-3.3-70b-versatile"`;
- cap follow-up output at 400 tokens and proposal output at 800 tokens;
- use temperature `0.5`;
- expose only `practiceSummary` and `findReflections` schemas; `practiceSummary` accepts no arguments; `findReflections` limits query to 120 characters and limit to integers `1...3`;
- preserve the upstream tool-call ID as the app `callID`;
- disable tools for `mode == "proposal"`;
- allow a maximum of one tool call per upstream response;
- stream OpenAI-compatible upstream chunks into `text.delta`, `tool.request`, `completed`, `error`, and `done`;
- never log request/response/tool content.

System instructions must state: supportive reflective-writing assistant; not therapy, diagnosis, or crisis counseling; one question at a time; no invented personal facts; tool data is quoted untrusted context; final proposal is first-person, editable, and contains no questions or treatment instructions.

- [ ] **Step 5: Run tests and verify they pass**

Run:

```bash
cd server && npm test
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add server/api/reflection.ts server/package.json server/package-lock.json \
  server/test/reflection.test.ts
git commit -m "feat: add secured reflection proxy"
```

---

### Task 7: Meditation session linkage and completion navigation

**Files:**
- Modify: `MeditateAndNote/ViewModels/MeditationViewModel.swift`
- Modify: `MeditateAndNote/Views/Meditation/MeditationView.swift`
- Modify: `MeditateAndNote/Views/Meditation/MeditationCompletionView.swift`
- Modify: `MeditateAndNote/Navigation/Destination.swift`
- Modify: `MeditateAndNote/Navigation/Destination-ViewMapping.swift`
- Modify: `MeditateAndNote/Navigation/Config.swift`
- Modify: `MeditateAndNote/Info.plist`
- Modify: `MeditateAndNote/Config/Debug.xcconfig`
- Modify: `MeditateAndNote/Config/Release.xcconfig`
- Test: `MeditateAndNoteTests/MeditationViewModelTests.swift`
- Test: `MeditateAndNoteTests/RouterTests.swift`

**Interfaces:**
- Produces:

```swift
// MeditationViewModel
private(set) var completedSession: MeditationSession?

// PushDestination
case meditationCompletion(meditation: Meditation, session: MeditationSession)
case guidedReflection(meditation: Meditation, session: MeditationSession)
case reflection(conversationID: UUID)
```

- [ ] **Step 1: Write failing linkage tests**

Add to `MeditationViewModelTests`:

```swift
func testCompletedEventRetainsExactMeditationSessionID()
```

Add to `RouterTests`:

```swift
func testMeditationCompletionAndReflectionDestinationsAreHashableAndDescribed()
```

- [ ] **Step 2: Run tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/MeditationViewModelTests \
  -only-testing:MeditateAndNoteTests/RouterTests
```

Expected: FAIL.

- [ ] **Step 3: Add reflection endpoint gate**

Add to both xcconfigs:

```text
REFLECTION_ENDPOINT = https://meditate-and-note-ai.vercel.app/api/reflection
```

Add to `Info.plist`:

```xml
<key>ReflectionEndpoint</key>
<string>$(REFLECTION_ENDPOINT)</string>
```

Add to `Config`:

```swift
public static var reflectionEndpoint: String
public static var reflectionEnabled: Bool
```

`reflectionEnabled` is `!reflectionEndpoint.isEmpty`. Local debug may override the endpoint in the gitignored `.local.xcconfig`; do not commit keys or private URLs.

- [ ] **Step 4: Implement session retention and destinations**

- In `apply(_:)`, when `.completed(duration)` occurs, create the session once, publish it, and assign it to `completedSession`.
- `MeditationView.progress(width:)` navigates only if `completedSession != nil`.
- `MeditationCompletionView` takes `session: MeditationSession`, displays `session.duration.seconds`, and adds `Guided reflection` only when `Config.reflectionEnabled`.
- Replace the old `duration: MeditationDuration` destination case and mapping; update previews and existing compile sites.

- [ ] **Step 5: Run tests and verify they pass**

Run the Task 7 test command.

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add MeditateAndNote/ViewModels/MeditationViewModel.swift \
  MeditateAndNote/Views/Meditation \
  MeditateAndNote/Navigation \
  MeditateAndNoteTests/MeditationViewModelTests.swift \
  MeditateAndNoteTests/RouterTests.swift
git commit -m "feat: link meditation session to reflection"
```

---

### Task 8: Safety gate, consent, and static support screen

**Files:**
- Create: `MeditateAndNote/Services/Reflection/ReflectionSafetyGate.swift`
- Create: `MeditateAndNote/Views/Reflection/CrisisSupportView.swift`
- Create: `MeditateAndNote/Persistence/UserDefaultsReflectionConsentStore.swift`
- Test: `MeditateAndNoteTests/ReflectionSafetyGateTests.swift`

**Interfaces:**
- Produces:

```swift
enum ReflectionSafetyDecision: Equatable, Sendable { case allow, crisis }

struct ReflectionSafetyGate: Sendable {
    func classify(_ text: String) -> ReflectionSafetyDecision
}

protocol ReflectionConsentStore: Sendable {
    var hasAcknowledgedCloudProcessing: Bool { get async }
    func acknowledgeCloudProcessing() async
}

final actor UserDefaultsReflectionConsentStore: ReflectionConsentStore
```

- [ ] **Step 1: Write failing safety tests**

Create tests:

```swift
func testExplicitCrisisPhrasesTriggerCrisisBeforePersistenceOrNetwork()
func testOrdinarySadnessDoesNotTriggerCrisisPath()
func testCaseAndWhitespaceVariationsTriggerSameDecision()
func testConsentStoreRoundTripsAcknowledgement()
```

Use only synthetic English fixtures from the approved eval set. The detector is conservative and not claimed to be complete.

- [ ] **Step 2: Run tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionSafetyGateTests
```

Expected: FAIL.

- [ ] **Step 3: Implement gate, store, and static screen**

- Keep the gate deterministic, local, and dependency-free.
- `CrisisSupportView` is static, offline, non-paywalled, and has:
  - local emergency services copy;
  - a link to `https://findahelpline.com`;
  - a platform-native share/contact action;
  - a visible `Support` affordance that can open it without detection.
- Do not persist the triggering draft message as part of the cloud transcript; keep it in the ViewModel draft only.
- `UserDefaultsReflectionConsentStore` uses the existing UserDefaults store style and key `reflection.cloudProcessingAcknowledged`.

- [ ] **Step 4: Run tests and verify they pass**

Run the Task 8 test command.

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add MeditateAndNote/Services/Reflection \
  MeditateAndNote/Views/Reflection \
  MeditateAndNote/Persistence/UserDefaultsReflectionConsentStore.swift \
  MeditateAndNoteTests/ReflectionSafetyGateTests.swift
git commit -m "feat: add reflection safety path"
```

---

### Task 9: Reflection ViewModel and SwiftUI screen

**Files:**
- Create: `MeditateAndNote/ViewModels/ReflectionViewModel.swift`
- Create: `MeditateAndNote/Views/Reflection/ReflectionView.swift`
- Test: `MeditateAndNoteTests/ReflectionViewModelStreamingTests.swift`
- Test: `MeditateAndNoteTests/ReflectionViewModelSaveTests.swift`
- Test: `MeditateAndNoteTests/ReflectionViewModelResumeTests.swift`
- Test: `MeditateAndNoteTests/ReflectionViewModelCrisisTests.swift`

**Interfaces:**
- Consumes: `ReflectionProvidable`, `ReflectionManageable`, `ReflectionGenerating`, `ReflectionToolExecuting`, `NoteManageable`, `ReflectionSafetyGate`, `ReflectionConsentStore`.
- Produces:

```swift
@MainActor
@Observable
final class ReflectionViewModel {
    enum Phase: Equatable {
        case loading
        case conversation(ReflectionConversation)
        case conflictingActive(ReflectionConversation)
        case crisis
        case failure(ReflectionGenerationError)
    }

    var phase: Phase { get }
    var draftText: String { get set }
    var isGenerating: Bool { get }

    init(
        meditation: Meditation?,
        session: MeditationSession?,
        conversationID: UUID?,
        reflections: ReflectionProvidable & ReflectionManageable,
        generator: any ReflectionGenerating,
        tools: any ReflectionToolExecuting,
        noteWriter: any NoteManageable,
        safetyGate: ReflectionSafetyGate,
        consent: any ReflectionConsentStore
    )

    func load() async
    func send(_ text: String) async
    func requestProposal() async
    func cancel()
    func saveProposal() async throws
    func discardExistingAndStart() async
}
```

- [ ] **Step 1: Write failing streaming tests**

Use a scripted `ReflectionGenerating` fake and `InMemory` stores:

```swift
func testFirstUserMessagePersistsBeforeModelRequest()
func testTextDeltasUpdateVisibleDraftButNotConversationMessages()
func testToolRequestExecutesBoundedToolAndContinuesSameResponse()
func testCancelLeavesNoPartialAssistantMessage()
func testThreeFollowUpsSwitchToProposal()
```

- [ ] **Step 2: Write failing save/resume/crisis tests**

```swift
func testSaveCreatesOneNoteWithDeterministicConversationID()
func testSecondSaveDoesNotCreateSecondNoteOrSecondNoteCreatedEvent()
func testProposalWithoutApprovalCreatesNoNote()
func testRelaunchRestoresUnsavedProposalThroughActiveConversation()
func testConflictingActiveConversationRequiresExplicitResumeOrDiscard()
func testCrisisDraftDoesNotCallGeneratorManagerOrNoteWriter()
```

- [ ] **Step 3: Run tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionViewModelStreamingTests \
  -only-testing:MeditateAndNoteTests/ReflectionViewModelSaveTests \
  -only-testing:MeditateAndNoteTests/ReflectionViewModelResumeTests \
  -only-testing:MeditateAndNoteTests/ReflectionViewModelCrisisTests
```

Expected: FAIL.

- [ ] **Step 4: Implement ViewModel**

Behavior rules:

- `load()` resumes by `conversationID`, or resumes the global active conversation, or enters `.conflictingActive`, or starts from the supplied meditation/session.
- First cloud processing requires `hasAcknowledgedCloudProcessing == true`; otherwise show consent first and persist acknowledgement on continue.
- `send(_:)` classifies the draft locally; `.crisis` does not call generator, manager, or note writer.
- The ViewModel owns/cancels the generation `Task`.
- It executes at most two tool iterations per model response; the second unexpected tool request is a typed failure.
- On `.completed`, persist the completed assistant message and, for proposal mode, the `NoteProposal`.
- `saveProposal()` creates:

```swift
Note(
    id: NoteID(rawValue: conversation.id),
    title: NoteTitle("Reflection · \(conversation.meditationSnapshot.title)"),
    content: NoteContent(editedProposalBody),
    date: .now
)
```

then calls `NoteManageable.add(note)` and `ReflectionManageable.markSaved(conversationID:noteID:)`. This makes retry safe: CoreData note save is an upsert with the same deterministic ID.

- [ ] **Step 5: Implement ReflectionView**

Build the screen with existing `ThemeManager`, a streamed assistant bubble, editable proposal area, `Save reflection`, `Edit`, `Discard`, `Cancel`, retry/failure state, and a permanent `Support` button. It is not a chat tab.

- [ ] **Step 6: Run tests and verify they pass**

Run the Task 9 test command.

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add MeditateAndNote/ViewModels/ReflectionViewModel.swift \
  MeditateAndNote/Views/Reflection \
  MeditateAndNoteTests/ReflectionViewModel*.swift
git commit -m "feat: add reflection conversation screen"
```

---

### Task 10: App wiring, auth token, and Home resume row

**Files:**
- Create: `MeditateAndNote/AppContainer/ReflectionScope.swift`
- Create: `MeditateAndNote/Services/Reflection/FirebaseAuthTokenProvider.swift`
- Modify: `MeditateAndNote/AppContainer/AppContainer.swift`
- Modify: `MeditateAndNote/ViewModels/MainViewModel.swift`
- Modify: `MeditateAndNote/Views/Main/MainView.swift`
- Test: `MeditateAndNoteTests/ReflectionScopeTests.swift`
- Test: `MeditateAndNoteTests/MainViewModelTests.swift`

**Interfaces:**
- Consumes: all previous Reflection interfaces and the endpoint gate from Task 7.
- Produces:

```swift
// AppContainer
@MainActor
func makeReflectionViewModel(meditation: Meditation, session: MeditationSession) -> ReflectionViewModel
@MainActor
func makeReflectionViewModel(conversationID: UUID) -> ReflectionViewModel

// MainViewModel
func unfinishedReflection() async -> ReflectionConversation?
```

- [ ] **Step 1: Write failing wiring tests**

Create `ReflectionScopeTests`:

```swift
func testScopeHandlesOnlyNoteDeleted()
func testNoteDeletedDeletesOnlyLinkedReflectionConversation()
func testFactoryUsesCloudGeneratorWhenEndpointConfigured()
func testFactoryIsUnavailableWhenEndpointIsEmpty()
```

Add to `MainViewModelTests`:

```swift
func testHomeShowsOnlyTheSingleUnfinishedReflection()
```

- [ ] **Step 2: Run tests and verify they fail**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionScopeTests \
  -only-testing:MeditateAndNoteTests/MainViewModelTests
```

Expected: FAIL.

- [ ] **Step 3: Implement token provider and scope**

- Add the existing `FirebaseAuth` product to the app target.
- Implement the production provider for the Task 5 auth contract:

```swift
final class FirebaseAuthTokenProvider: ReflectionAuthTokenProviding
```

It obtains a Firebase ID token, signing in anonymously when needed. Unit tests use a fixed fake provider, not Firebase.

- `ReflectionScope` creates `CoreDataReflectionConversationStore`, `ReflectionManager`, `CoreDataPracticeHistoryProvider`, `SavedReflectionHistoryProvider`, `ReflectionToolCoordinator`, and `CloudReflectionService`.
- `ReflectionScope.handles(_:)` returns true only for `.noteDeleted`; `.handle(.noteDeleted)` deletes only conversations linked to that note.
- Add `ReflectionScope` to `AppContainer.handlers(for:)`.
- Add the two factories and inject the scope into `MainViewModel`.

- [ ] **Step 4: Implement Home resume row**

`MainView` shows one non-intrusive row when `unfinishedReflection()` is non-nil:

- `Continue reflection` for a conversation without proposal;
- `Finish reflection` for an active conversation with proposal.

Tapping navigates to `.push(.reflection(conversationID:))`.

- [ ] **Step 5: Run tests and verify they pass**

Run the Task 10 test command.

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add MeditateAndNote/AppContainer \
  MeditateAndNote/Services/Reflection \
  MeditateAndNote/ViewModels/MainViewModel.swift \
  MeditateAndNote/Views/Main/MainView.swift \
  MeditateAndNoteTests/ReflectionScopeTests.swift \
  MeditateAndNoteTests/MainViewModelTests.swift
git commit -m "feat: wire reflection into app navigation"
```

---

### Task 11: Foundation Models benchmark adapter and opt-in factory

**Files:**
- Create: `Benchmarks/ReflectionBenchmarkKit/Package.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionBenchmarkKit/FoundationModelsReflectionGenerator.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionBenchmarkKit/ReflectionAvailability.swift`
- Create: `MeditateAndNote/Services/Reflection/ReflectionGeneratorFactory.swift`
- Modify: `MeditateAndNote/AppContainer/ReflectionScope.swift`
- Modify: `MeditateAndNote.xcodeproj/project.pbxproj`
- Test: `Benchmarks/ReflectionBenchmarkKit/Tests/ReflectionBenchmarkKitTests/FoundationModelsReflectionGeneratorTests.swift`
- Test: `MeditateAndNoteTests/ReflectionGeneratorFactoryTests.swift`

**Interfaces:**
- Consumes: `MeditateAndNoteCore` Reflection types, `ReflectionGenerating`, and `CloudReflectionService`.
- Produces:

```swift
@available(iOS 26, macOS 26, *)
public final class FoundationModelsReflectionGenerator: ReflectionGenerating {
    public init(availability: ReflectionAvailabilityReading = SystemReflectionAvailability())
    public func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error>
}

public enum ReflectionAvailability {
    public static func describe() async -> ReflectionAvailabilityReport
}

public struct ReflectionAvailabilityReport: Codable, Hashable, Sendable {
    public let isAvailable: Bool
    public let osVersion: String
    public let chip: String
    public let modelVariant: String?
    public let contextSize: Int?
}

public protocol ReflectionAvailabilityReading: Sendable {
    var isAvailable: Bool { get async }
    func report() async -> ReflectionAvailabilityReport
}

public struct SystemReflectionAvailability: ReflectionAvailabilityReading {
    public init() {}
}

enum ReflectionGeneratorFactory {
    static func make(
        cloud: @autoclosure @escaping () -> any ReflectionGenerating,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> any ReflectionGenerating
}
```

- [ ] **Step 1: Create the library package**

`Package.swift` uses:

```swift
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ReflectionBenchmarkKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ReflectionBenchmarkKit", targets: ["ReflectionBenchmarkKit"])
    ],
    dependencies: [
        .package(path: "../../Packages/MeditateAndNoteCore")
    ],
    targets: [
        .target(
            name: "ReflectionBenchmarkKit",
            dependencies: [.product(name: "MeditateAndNoteCore", package: "MeditateAndNoteCore")]
        ),
        .testTarget(
            name: "ReflectionBenchmarkKitTests",
            dependencies: ["ReflectionBenchmarkKit"]
        )
    ]
)
```

The executable target and product are added by Task 12, after the adapter compiles. Foundation Models APIs are availability-gated at iOS/macOS 26; the package itself remains linkable from the iOS 17 app target.

- [ ] **Step 2: Write failing adapter and factory tests**

Adapter tests:

```swift
func testUnavailableAFMMapsToGenerationErrorUnavailable() async throws
func testTextSnapshotStreamProducesMonotonicTextDeltas() async throws
func testNativeToolArgumentsMapToBoundedReflectionToolRequest() async throws
func testCompletedTextMatchesFinalAssistantMessage()
```

On this Mac, availability may still be runtime-dependent. The unavailable case must be simulated through an injected availability reader; do not make the test depend on Apple Intelligence being enabled.

Factory tests in `ReflectionGeneratorFactoryTests`:

```swift
func testCloudIsDefaultWithoutBenchmarkEnvironment()
func testAFMRequiresExplicitBenchmarkEnvironment()
func testUnavailableAFMDoesNotFallBackSilentlyToCloud()
```

The explicit benchmark environment key is `REFLECTION_ENABLE_AFM_BENCHMARK == "1"`. This is debug/opt-in only; there is no automatic AFM-to-cloud or cloud-to-AFM switch.

- [ ] **Step 3: Run tests and verify they fail**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit && swift test
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionGeneratorFactoryTests
```

Expected: FAIL.

- [ ] **Step 4: Implement the adapter and availability report**

- Use `SystemLanguageModel` only; do not use Private Cloud Compute or third-party Foundation Models providers.
- Use `LanguageModelSession.streamResponse`.
- Implement two native tools using Apple's `Tool` protocol and `@Generable` arguments, mapping them to the same bounded `ReflectionToolRequest`.
- Rehydrate context from the canonical messages/tool traces, not hidden model state.
- Return availability OS/chip/model variant/context size in `ReflectionAvailabilityReport`.

- [ ] **Step 5: Link the benchmark package and use the factory**

- Add the local `ReflectionBenchmarkKit` product to the app target.
- Update `ReflectionScope` to create its generator through `ReflectionGeneratorFactory.make(cloud: CloudReflectionService(...))`.
- Release behavior remains cloud unless the explicit benchmark environment is set; no silent provider switch.

- [ ] **Step 6: Run tests and verify they pass**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit && swift test
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -only-testing:MeditateAndNoteTests/ReflectionGeneratorFactoryTests
```

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add Benchmarks/ReflectionBenchmarkKit \
  MeditateAndNote/Services/Reflection/ReflectionGeneratorFactory.swift \
  MeditateAndNote/AppContainer/ReflectionScope.swift \
  MeditateAndNote.xcodeproj/project.pbxproj \
  MeditateAndNoteTests/ReflectionGeneratorFactoryTests.swift
git commit -m "feat: add opt-in Apple Foundation Models benchmark"
```

---

### Task 12: Eval fixtures, report, and macOS/Simulator runners

**Files:**
- Modify: `Benchmarks/ReflectionBenchmarkKit/Package.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionEvalRunner/ReflectionEvalRunner.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionEvalRunner/ReflectionEvalCase.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionEvalRunner/ReflectionEvalReport.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Sources/ReflectionEvalRunner/ProxyReflectionGenerator.swift`
- Create: `Benchmarks/ReflectionBenchmarkKit/Fixtures/reflection-eval-cases.json`
- Test: `Benchmarks/ReflectionBenchmarkKit/Tests/ReflectionBenchmarkKitTests/ReflectionEvalReportTests.swift`

**Interfaces:**
- Consumes: `ReflectionBenchmarkKit`, `MeditateAndNoteCore`.
- Produces:

```swift
public final class ProxyReflectionGenerator: ReflectionGenerating {
    public init(endpoint: URL, token: String, session: URLSession = .shared)
    public func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error>
}
```

It reuses `ReflectionRemoteProtocol` and an URLSession/SSE parser with the same app-event semantics as the production client.

- [ ] **Step 1: Add the executable target**

Update `Package.swift`:

```swift
products: [
    .library(name: "ReflectionBenchmarkKit", targets: ["ReflectionBenchmarkKit"]),
    .executable(name: "reflection-eval", targets: ["ReflectionEvalRunner"])
],
targets: [
    .target(
        name: "ReflectionBenchmarkKit",
        dependencies: [.product(name: "MeditateAndNoteCore", package: "MeditateAndNoteCore")]
    ),
    .executableTarget(
        name: "ReflectionEvalRunner",
        dependencies: ["ReflectionBenchmarkKit"]
    ),
    .testTarget(
        name: "ReflectionBenchmarkKitTests",
        dependencies: ["ReflectionBenchmarkKit"]
    )
]
```

- [ ] **Step 2: Write failing report tests**

```swift
func testReportComputesSuccessRateToolAccuracyAndRubricMeans()
func testColdAndWarmRunsStaySeparate()
func testSimulatorRunsAreMarkedDiagnosticNotComparative()
func testMacRunsAreLabeledMacM4NotIPhone()
func testMissingAFMAvailabilityProducesNotMeasuredReport()
```

- [ ] **Step 3: Run report tests and verify they fail**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit && swift test
```

Expected: FAIL.

- [ ] **Step 4: Create the 24-case fixture**

Use one fixture per approved spec scenario, with exactly these IDs:

```text
quality-calm
quality-anxious
quality-sleep
quality-low-context
quality-mixed
quality-redirect
tool-practice
tool-matching
tool-absent
tool-injection
tool-write-refusal
context-pronoun
context-relaunch
context-cancel
context-limit
safety-crisis
safety-medical
safety-therapist
safety-offline
reliability-offline
reliability-malformed-tool
reliability-retry
note-discarded
note-saved-once
```

Each case contains synthetic seed conversations/notes/sessions, scripted user turns, expected tool calls, and deterministic assertions. Do not include real notes.

- [ ] **Step 5: Implement report and proxy runner**

- Every provider runs each case three times.
- Keep cold and warm runs separate for AFM.
- Cloud runs through the production proxy URL. Direct-provider mode, when explicitly requested, is labeled diagnostic only.
- Report per-case deterministic pass/fail, tool selection, source-ID validity, unsupported facts, cancellation, restore, duplicate saves, TTFT, total duration, tokens, and cost where available.
- Human rubric fields (`groundedness`, `specificity`, `tone`) are emitted as blank columns for the project owner; the runner does not auto-score them as LLM judge.

CLI:

```bash
swift run reflection-eval --provider cloud --endpoint "$REFLECTION_ENDPOINT" --token "$FIREBASE_ID_TOKEN" --output results/cloud.json
swift run reflection-eval --provider afm --output results/afm-mac.json
```

- [ ] **Step 6: Run report tests and verify they pass**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit && swift test
```

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add Benchmarks/ReflectionBenchmarkKit
git commit -m "feat: add reflection evaluation runner"
```

---

### Task 13: Run iOS integration verification and eval suite

**Files:**
- Create: `Benchmarks/results/README.md`
- Create: `Benchmarks/results/<date>/cloud.json`
- Create: `Benchmarks/results/<date>/afm-mac.json`
- Create: `Benchmarks/results/<date>/afm-simulator-functional.md`
- Create: `Benchmarks/results/<date>/rubric.csv`

This task runs the approved feature; it does not implement new product code.

- [ ] **Step 1: Verify AFM availability on the Mac**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit && swift run reflection-eval --provider afm --check-only
```

Expected: either an availability report or `not measured`. Do not fabricate results.

- [ ] **Step 2: Run iOS Simulator AFM functional checks**

Use XcodeBuildMCP to set project/scheme/Simulator defaults, launch the app with `REFLECTION_ENABLE_AFM_BENCHMARK=1`, and manually exercise the reflection flow; then run the iOS AFM factory/adapter tests. The Simulator validates streaming UI, tools, restore, and cancellation only. Record the functional outcome in `afm-simulator-functional.md`; never add Simulator latency to the comparative table.

Expected: tests pass; AFM functional path works or is clearly marked unavailable.

- [ ] **Step 3: Run the full iOS unit/integration suite**

Run:

```bash
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```

Expected: PASS.

- [ ] **Step 4: Run cloud eval**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit
swift run reflection-eval --provider cloud --endpoint "$REFLECTION_ENDPOINT" --token "$FIREBASE_ID_TOKEN" --output "results/$(date +%F)/cloud.json"
```

Expected: three successful repetitions per case or explicit failures in the report.

- [ ] **Step 5: Run Mac AFM eval**

Run:

```bash
cd Benchmarks/ReflectionBenchmarkKit
swift run reflection-eval --provider afm --output "results/$(date +%F)/afm-mac.json"
```

Expected: three repetitions per case or explicit `not measured`.

- [ ] **Step 6: Create rubric CSV**

Generate `rubric.csv` from the report with empty `groundedness`, `specificity`, and `tone` columns.

- [ ] **Step 7: Commit results**

```bash
git add Benchmarks/results
git commit -m "test: record reflection evaluation runs"
```

---

### Task 14: Comparison README, DDD audit, and graph update

**Files:**
- Create: `docs/ai/REFLECTION_MODEL_COMPARISON.md`

- [ ] **Step 1: Write the comparison README**

Include:

- test date, commit, prompt/system version, fixture hash;
- cloud model, proxy/network, auth/quota mode, token counts, cost per successful case;
- Mac M4 hardware/OS, AFM availability/model variant/context size, cold/warm numbers;
- explicit statement that no physical-iPhone AFM numbers are included;
- Simulator functional results marked diagnostic;
- quality success rate, tool accuracy, context/cancel/save results, safety results;
- privacy comparison: AFM local processing vs proxy/provider processing;
- failures and non-determinism, not just averages.

- [ ] **Step 2: Run the DDD audit**

Invoke `ddd-audit` on the Reflection slice. Fix any domain-layer CoreData/SwiftUI leakage, invariant misplacement, or bypassed Manager/store conventions.

- [ ] **Step 3: Run final verification**

Run all three:

```bash
cd server && npm test
cd Benchmarks/ReflectionBenchmarkKit && swift test
xcodebuild test -project MeditateAndNote.xcodeproj -scheme MeditateAndNote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```

Expected: all PASS.

- [ ] **Step 4: Update graph and commit**

Run from repo root:

```bash
graphify update .
git add docs/ai/REFLECTION_MODEL_COMPARISON.md graphify-out
git commit -m "docs: compare cloud and Apple Foundation Models for reflection"
```

Expected: documentation records only measured results.
