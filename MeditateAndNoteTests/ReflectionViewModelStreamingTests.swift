//
//  ReflectionViewModelStreamingTests.swift
//  MeditateAndNoteTests
//
//  Streaming behavior of the Reflection ViewModel: the user message persists
//  before the model request, text deltas stay out of the transcript, tool
//  requests execute (up to two per response) and continue the same response,
//  cancellation leaves no partial assistant message, and the third follow-up
//  switches the next request to proposal mode. Overlapping sends (double-tap)
//  are ignored: one user message, one model request. Alert dismissal never
//  drops the stashed consent action, and retry after a failed user-message
//  persistence reloads instead of regenerating in a stale mode.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

// MARK: - Scripted generator

/// Plays a list of steps per `stream(_:)` call. A `.pause` step blocks the
/// producer at a gate the test controls, so the test can observe mid-stream
/// ViewModel state deterministically (the event before the pause has been
/// consumed once the pause is reached and the main actor has been pumped).
final class ScriptedReflectionGenerator: ReflectionGenerating, @unchecked Sendable {
    enum Step: Sendable {
        case delta(String)
        case tool(ReflectionToolRequest)
        case completed(ReflectionResponse)
        case fail(ReflectionGenerationError)
        case pause
    }

    private let scripts: [[Step]]
    private let lock = NSLock()
    private var callIndex = 0
    private var requests: [ReflectionGenerationRequest] = []
    private var gateOpen = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var pauseReported = false

    init(_ scripts: [[Step]]) {
        self.scripts = scripts
    }

    convenience init(_ steps: [Step]) {
        self.init([steps])
    }

    var recordedRequests: [ReflectionGenerationRequest] {
        lock.withLock { requests }
    }

    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        let script = lock.withLock { () -> [Step] in
            requests.append(request)
            let script = scripts[min(callIndex, scripts.count - 1)]
            callIndex += 1
            pauseReported = false
            return script
        }
        return AsyncThrowingStream { continuation in
            let producer = Task {
                for step in script {
                    switch step {
                    case .delta(let text): continuation.yield(.textDelta(text))
                    case .tool(let toolRequest): continuation.yield(.toolRequest(toolRequest))
                    case .completed(let response): continuation.yield(.completed(response))
                    case .fail(let error): continuation.finish(throwing: error); return
                    case .pause: await self.waitAtGate()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in producer.cancel() }
        }
    }

    private func waitAtGate() async {
        let alreadyOpen = lock.withLock { () -> Bool in
            if !pauseReported {
                pauseReported = true
                pausedWaiter?.resume()
                pausedWaiter = nil
            }
            return gateOpen
        }
        if alreadyOpen { return }
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if gateOpen { return true }
                gateWaiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    /// Test-side: resumes once the producer reached the pause step.
    func waitUntilPaused() async {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool in
                if pauseReported { return true }
                pausedWaiter = continuation
                return false
            }
            if already { continuation.resume() }
        }
    }

    /// Test-side: releases the gate (idempotent; safe as cleanup).
    func openGate() {
        let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            gateOpen = true
            let waiters = gateWaiters
            gateWaiters = []
            return waiters
        }
        waiters.forEach { $0.resume() }
    }
}

// MARK: - Stubs

final class StubReflectionTools: ReflectionToolExecuting, @unchecked Sendable {
    private let lock = NSLock()
    private var executed: [ReflectionToolRequest] = []
    let result: ReflectionToolResult

    init(result: ReflectionToolResult = .practiceSummary(PracticeSummary(sessionCount: 4, totalMinutes: 90, currentStreakDays: 2))) {
        self.result = result
    }

    var executedRequests: [ReflectionToolRequest] {
        lock.withLock { executed }
    }

    func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult {
        lock.withLock { executed.append(request) }
        return result
    }
}

final class StubConsentStore: ReflectionConsentStore, @unchecked Sendable {
    private let lock = NSLock()
    private var acknowledged: Bool

    init(acknowledged: Bool = true) {
        self.acknowledged = acknowledged
    }

    var hasAcknowledgedCloudProcessing: Bool {
        lock.withLock { acknowledged }
    }

    func acknowledgeCloudProcessing() {
        lock.withLock { acknowledged = true }
    }
}

/// Delegates to the real in-memory store and fails selected operations, so
/// tests can drive the store-failure paths through the real manager.
final actor FailingReflectionStore: ReflectionConversationStore {
    struct Failure: Error {}

    private let base: InMemoryReflectionConversationStore
    /// `fetch(id:)` throws (explicit-ID resume failure).
    private var failFetchByID = false
    /// `save(_:)` throws (message/trace/proposal persistence failure).
    private var failSave = false

    init(seedConversations: [ReflectionConversation] = []) {
        self.base = InMemoryReflectionConversationStore(seedConversations: seedConversations)
    }

    func setFailFetchByID(_ value: Bool) { failFetchByID = value }
    func setFailSave(_ value: Bool) { failSave = value }

    func fetch(id: UUID) async throws -> ReflectionConversation? {
        if failFetchByID { throw Failure() }
        return try await base.fetch(id: id)
    }

    func fetchActive() async throws -> ReflectionConversation? {
        try await base.fetchActive()
    }

    func fetch(savedNoteIDs: [NoteID]) async throws -> [ReflectionConversation] {
        try await base.fetch(savedNoteIDs: savedNoteIDs)
    }

    func save(_ conversation: ReflectionConversation) async throws {
        if failSave { throw Failure() }
        try await base.save(conversation)
    }

    func delete(id: UUID) async throws {
        try await base.delete(id: id)
    }

    func deleteAll() async throws {
        try await base.deleteAll()
    }
}

/// Counts every manager call so tests can prove a code path touches nothing.
actor RecordingReflections: ReflectionProvidable, ReflectionManageable {
    private let manager: ReflectionManager
    private(set) var callCount = 0

    init(manager: ReflectionManager) {
        self.manager = manager
    }

    private func tally() { callCount += 1 }

    func conversation(id: UUID) async throws -> ReflectionConversation? {
        tally()
        return try await manager.conversation(id: id)
    }

    func activeConversation() async throws -> ReflectionConversation? {
        tally()
        return try await manager.activeConversation()
    }

    func savedReflectionExcerpts(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt] {
        tally()
        return try await manager.savedReflectionExcerpts(query: query, limit: limit)
    }

    func start(snapshot: ReflectionMeditationSnapshot, sessionID: SessionID) async throws -> ReflectionConversation {
        tally()
        return try await manager.start(snapshot: snapshot, sessionID: sessionID)
    }

    func appendUserMessage(conversationID: UUID, text: String) async throws -> ReflectionConversation {
        tally()
        return try await manager.appendUserMessage(conversationID: conversationID, text: text)
    }

    func appendModelMessage(conversationID: UUID, callID: String, text: String) async throws -> ReflectionConversation {
        tally()
        return try await manager.appendModelMessage(conversationID: conversationID, callID: callID, text: text)
    }

    func recordToolTrace(conversationID: UUID, trace: ReflectionToolTrace) async throws -> ReflectionConversation {
        tally()
        return try await manager.recordToolTrace(conversationID: conversationID, trace: trace)
    }

    func setProposal(conversationID: UUID, body: String) async throws -> ReflectionConversation {
        tally()
        return try await manager.setProposal(conversationID: conversationID, body: body)
    }

    func discard(conversationID: UUID) async throws {
        tally()
        try await manager.discard(conversationID: conversationID)
    }

    func markSaved(conversationID: UUID, noteID: NoteID) async throws -> ReflectionConversation {
        tally()
        return try await manager.markSaved(conversationID: conversationID, noteID: noteID)
    }

    func deleteConversations(forNoteIDs noteIDs: [NoteID]) async throws {
        tally()
        try await manager.deleteConversations(forNoteIDs: noteIDs)
    }
}

actor RecordingNoteWriter: NoteProvidable, NoteManageable {
    private(set) var added: [Note] = []
    private(set) var callCount = 0
    /// Notes the writer reports as already existing (crash-between saves).
    private var existing: [Note] = []

    func seedExisting(_ note: Note) { existing.append(note) }

    var currentNotes: [Note] { existing + added }

    func note(with id: NoteID) async throws -> Note? {
        existing.first { $0.id == id } ?? added.first { $0.id == id }
    }

    func notes(matching query: SearchQuery) async -> [Note] { currentNotes }

    func refresh() async {}

    func add(_ note: Note) async throws {
        callCount += 1
        added.append(note)
    }

    func update(_ note: Note) async throws { callCount += 1 }

    func delete(with id: NoteID) async throws { callCount += 1 }
}

// MARK: - Fixtures

@MainActor
enum ReflectionFixtures {
    static let completedAt = Date(timeIntervalSince1970: 1_760_000_000)
    static let meditation = Meditation(
        id: "body-scan",
        title: MeditationTitle("Body Scan"),
        breathingStyle: .fourSevenEight
    )
    static let session = MeditationSession(
        meditationId: "body-scan",
        completedAt: completedAt,
        duration: SessionDuration(seconds: 600)
    )

    static func snapshot(title: String = "Body Scan") -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: "body-scan",
            title: title,
            category: "Mindfulness",
            completedAt: completedAt,
            durationSeconds: 600
        )
    }
}

// MARK: - Harness

/// Shared harness factory: real manager + in-memory store, scripted generator.
@MainActor
struct ReflectionHarnessFactory {

    func makeHarness(
        generator: ScriptedReflectionGenerator,
        tools: StubReflectionTools = StubReflectionTools(),
        consent: StubConsentStore = StubConsentStore(acknowledged: true),
        reflections: (any ReflectionProvidable & ReflectionManageable)? = nil,
        noteWriter: any NoteProvidable & NoteManageable = RecordingNoteWriter(),
        seedConversations: [ReflectionConversation] = []
    ) async -> (vm: ReflectionViewModel, manager: ReflectionManager, store: InMemoryReflectionConversationStore, notes: NoteManager) {
        let store = InMemoryReflectionConversationStore(seedConversations: seedConversations)
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: reflections ?? manager,
            generator: generator,
            tools: tools,
            noteWriter: noteWriter,
            safetyGate: ReflectionSafetyGate(),
            consent: consent
        )
        return (vm, manager, store, notes)
    }

    /// Lets queued main-actor jobs (e.g. the consuming generation task) run to
    /// their next suspension point.
    func pumpMainActor(_ times: Int = 5) async {
        for _ in 0..<times { await Task.yield() }
    }
}

/// Shared harness failure signal.
struct ReflectionViewModelHarnessError: Error {}

/// Drives a fresh conversation to an unsaved proposal ("one"–"three"
/// follow-ups, then the proposal request). Shared by the save and resume
/// suites so the scripted drive lives in exactly one place.
@MainActor
func makeConversationWithProposal(
    store: InMemoryReflectionConversationStore,
    notes: NoteManager,
    extraProposalBodies: [String] = []
) async throws -> (vm: ReflectionViewModel, manager: ReflectionManager, conversationID: UUID, proposalBody: String) {
    let reflections = ReflectionManager(store: store, notes: notes)
    var scripts: [[ScriptedReflectionGenerator.Step]] = [
        [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))],
        [.completed(ReflectionResponse(callID: "call-2", text: "Second reflection."))],
        [.completed(ReflectionResponse(callID: "call-3", text: "Third reflection."))],
        [.completed(ReflectionResponse(callID: "call-4", text: "Calm body, quiet mind, easy breath."))],
    ]
    for (offset, body) in extraProposalBodies.enumerated() {
        scripts.append([.completed(ReflectionResponse(callID: "proposal-\(offset + 5)", text: body))])
    }
    let generator = ScriptedReflectionGenerator(scripts)
    let vm = ReflectionViewModel(
        meditation: ReflectionFixtures.meditation,
        session: ReflectionFixtures.session,
        conversationID: nil,
        reflections: reflections,
        generator: generator,
        tools: StubReflectionTools(),
        noteWriter: notes,
        safetyGate: ReflectionSafetyGate(),
        consent: StubConsentStore(acknowledged: true)
    )
    await vm.load()
    await vm.send("one")
    await vm.send("two")
    await vm.send("three")
    await vm.requestProposal()

    guard case .conversation(let conversation) = vm.phase, conversation.proposal != nil else {
        throw ReflectionViewModelHarnessError()
    }
    return (vm, reflections, conversation.id, "Calm body, quiet mind, easy breath.")
}

// MARK: - Tests

@MainActor
final class ReflectionViewModelStreamingTests: XCTestCase {

    private let harness = ReflectionHarnessFactory()

    // MARK: Named streaming tests

    func testFirstUserMessagePersistsBeforeModelRequest() async throws {
        let generator = ScriptedReflectionGenerator([
            .completed(ReflectionResponse(callID: "call-1", text: "That sounds grounding."))
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator)

        await vm.load()
        guard case .conversation = vm.phase else {
            return XCTFail("expected conversation after load, got \(vm.phase)")
        }

        await vm.send("I feel calm")

        XCTAssertEqual(generator.recordedRequests.count, 1)
        let request = try XCTUnwrap(generator.recordedRequests.first)
        // The model request already contained the persisted user message…
        XCTAssertEqual(request.messages.count, 2, "opener + user message at request time")
        XCTAssertEqual(request.messages.last?.role, .user)
        XCTAssertEqual(request.messages.last?.text, "I feel calm")

        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation after send, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.messages.count, 3)
        XCTAssertEqual(conversation.messages.last?.role, .assistant)
        XCTAssertEqual(conversation.messages.last?.text, "That sounds grounding.")

        // …and the store holds the same transcript.
        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.messages.count, 3)
        XCTAssertEqual(vm.draftText, "", "draft cleared after send")
    }

    func testTextDeltasUpdateVisibleDraftButNotConversationMessages() async throws {
        let generator = ScriptedReflectionGenerator([
            .delta("You sound "),
            .pause,
            .delta("at peace."),
            .completed(ReflectionResponse(callID: "call-1", text: "You sound at peace."))
        ])
        let (vm, _, _, _) = await harness.makeHarness(generator: generator)
        await vm.load()

        let sendTask = Task { await vm.send("I feel calm") }
        defer { generator.openGate() }
        await generator.waitUntilPaused()
        await harness.pumpMainActor()

        // Deltas are visible while streaming…
        XCTAssertEqual(vm.isGenerating, true)
        XCTAssertEqual(vm.streamingText, "You sound ")
        // …but no assistant message entered the conversation yet.
        guard case .conversation(let midStream) = vm.phase else {
            return XCTFail("expected conversation mid-stream, got \(vm.phase)")
        }
        XCTAssertEqual(midStream.messages.count, 2, "opener + user message only")

        generator.openGate()
        await sendTask.value

        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation after send, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.messages.count, 3)
        XCTAssertEqual(conversation.messages.last?.source, .model)
        XCTAssertEqual(conversation.messages.last?.text, "You sound at peace.")
        XCTAssertFalse(vm.isGenerating)
        XCTAssertEqual(vm.streamingText, "", "streaming draft cleared after completion")
    }

    func testToolRequestExecutesBoundedToolAndContinuesSameResponse() async throws {
        let summary = PracticeSummary(sessionCount: 4, totalMinutes: 90, currentStreakDays: 2)
        let tools = StubReflectionTools(result: .practiceSummary(summary))
        let toolRequest = ReflectionToolRequest(
            callID: "tool-1",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30))
        )
        let generator = ScriptedReflectionGenerator([
            .delta("Let me look at your practice."),
            .tool(toolRequest),
            .delta("You have kept a nice rhythm."),
            .completed(ReflectionResponse(callID: "call-1", text: "You have kept a nice rhythm."))
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, tools: tools)
        await vm.load()

        await vm.send("How consistent have I been?")

        // The tool executed and the response continued in the same stream.
        XCTAssertEqual(generator.recordedRequests.count, 1, "one model request for the whole response")
        XCTAssertEqual(tools.executedRequests, [toolRequest])

        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.toolTraces.count, 1)
        XCTAssertEqual(conversation.toolTraces.first?.callID, "tool-1")
        XCTAssertEqual(conversation.toolTraces.first?.result, .practiceSummary(summary))
        XCTAssertEqual(conversation.messages.count, 3, "opener + user + completed assistant message")
        XCTAssertEqual(conversation.messages.last?.text, "You have kept a nice rhythm.")
        XCTAssertFalse(vm.isGenerating)

        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.toolTraces.count, 1, "trace persisted")
    }

    func testTwoToolRequestsExecuteAndContinueSameResponse() async throws {
        let summary = PracticeSummary(sessionCount: 4, totalMinutes: 90, currentStreakDays: 2)
        let tools = StubReflectionTools(result: .practiceSummary(summary))
        let first = ReflectionToolRequest(
            callID: "tool-1",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30))
        )
        let second = ReflectionToolRequest(
            callID: "tool-2",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: "calm", limit: 2))
        )
        let generator = ScriptedReflectionGenerator([
            .tool(first),
            .tool(second),
            .delta("Both tools came back."),
            .completed(ReflectionResponse(callID: "call-1", text: "Both tools came back."))
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, tools: tools)
        await vm.load()

        await vm.send("What have I noticed?")

        // Both tool requests executed and the response continued in one stream.
        XCTAssertEqual(generator.recordedRequests.count, 1, "one model request for the whole response")
        XCTAssertEqual(tools.executedRequests, [first, second])

        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.toolTraces.map(\.callID), ["tool-1", "tool-2"])
        XCTAssertEqual(conversation.messages.count, 3, "opener + user + completed assistant message")
        XCTAssertEqual(conversation.messages.last?.text, "Both tools came back.")
        XCTAssertFalse(vm.isGenerating)

        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.toolTraces.count, 2, "both traces persisted")
    }

    func testToolRequestEndingStreamContinuesWithSecondGeneratorStream() async throws {
        // Production cloud shape: the first stream yields only `.toolRequest`
        // and finishes; the logical response must continue on a second
        // stream carrying the recorded trace.
        let summary = PracticeSummary(sessionCount: 4, totalMinutes: 90, currentStreakDays: 2)
        let tools = StubReflectionTools(result: .practiceSummary(summary))
        let toolRequest = ReflectionToolRequest(
            callID: "tool-1",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30))
        )
        let generator = ScriptedReflectionGenerator([
            [.tool(toolRequest)],
            [.completed(ReflectionResponse(callID: "call-1", text: "You have kept a nice rhythm."))],
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, tools: tools)
        await vm.load()

        await vm.send("How consistent have I been?")

        XCTAssertEqual(generator.recordedRequests.count, 2, "exactly two generator streams for one logical response")
        let second = try XCTUnwrap(generator.recordedRequests.last)
        XCTAssertEqual(second.conversationID, generator.recordedRequests[0].conversationID)
        XCTAssertEqual(second.snapshot, generator.recordedRequests[0].snapshot)
        XCTAssertEqual(second.mode, generator.recordedRequests[0].mode)
        XCTAssertEqual(second.toolTraces.count, 1)
        XCTAssertEqual(second.toolTraces.first?.callID, "tool-1")
        XCTAssertEqual(second.toolTraces.first?.result, .practiceSummary(summary))
        XCTAssertEqual(tools.executedRequests, [toolRequest], "exactly one tool execution")

        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.toolTraces.count, 1)
        let modelMessages = conversation.messages.filter { $0.source == .model }
        XCTAssertEqual(modelMessages.count, 1, "exactly one completed assistant message")
        XCTAssertEqual(modelMessages.first?.text, "You have kept a nice rhythm.")
        XCTAssertNil(conversation.proposal)
        XCTAssertFalse(vm.isGenerating)

        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.toolTraces.count, 1)
        XCTAssertEqual(stored?.messages.filter { $0.source == .model }.count, 1)
    }

    func testCancelLeavesNoPartialAssistantMessage() async throws {
        let generator = ScriptedReflectionGenerator([
            .delta("You sound"),
            .pause
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator)
        await vm.load()

        let sendTask = Task { await vm.send("I feel calm") }
        defer { generator.openGate() }
        await generator.waitUntilPaused()
        await harness.pumpMainActor()
        XCTAssertTrue(vm.isGenerating)

        vm.cancel()
        await sendTask.value
        generator.openGate()

        XCTAssertFalse(vm.isGenerating)
        XCTAssertEqual(vm.streamingText, "", "streaming draft cleared on cancel")
        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("cancellation must keep the conversation phase, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.messages.count, 2, "opener + user message; no partial assistant message")
        let stored = try await store.fetch(id: conversation.id)
        XCTAssertEqual(stored?.messages.count, 2)
    }

    func testThreeFollowUpsSwitchToProposal() async throws {
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))],
            [.completed(ReflectionResponse(callID: "call-2", text: "Second reflection."))],
            [.completed(ReflectionResponse(callID: "call-3", text: "Third reflection."))],
            [.completed(ReflectionResponse(callID: "call-4", text: "Calm body, quiet mind, easy breath."))],
        ])
        let (vm, _, _, _) = await harness.makeHarness(generator: generator)
        await vm.load()

        await vm.send("one")
        await vm.send("two")
        await vm.send("three")

        guard case .conversation(let afterThree) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(afterThree.messages.filter { $0.source == .model }.count, 3)
        XCTAssertNil(afterThree.proposal)

        await vm.send("four")

        XCTAssertEqual(generator.recordedRequests.map(\.mode), [.followUp, .followUp, .followUp, .proposal])
        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(
            conversation.messages.filter { $0.source == .model }.count,
            3,
            "proposal mode persists no fourth model message"
        )
        XCTAssertEqual(conversation.proposal?.body, "Calm body, quiet mind, easy breath.")
        XCTAssertEqual(vm.proposalBody, "Calm body, quiet mind, easy breath.")
    }

    // MARK: Supporting behavior

    func testThirdToolRequestInOneResponseFailsTyped() async throws {
        let tools = StubReflectionTools()
        let first = ReflectionToolRequest(
            callID: "tool-1",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30))
        )
        let second = ReflectionToolRequest(
            callID: "tool-2",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: "calm", limit: 2))
        )
        let third = ReflectionToolRequest(
            callID: "tool-3",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 7))
        )
        let generator = ScriptedReflectionGenerator([
            [.tool(first), .tool(second), .tool(third), .completed(ReflectionResponse(callID: "call-1", text: "done"))]
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, tools: tools)
        await vm.load()

        await vm.send("How have I been?")

        XCTAssertEqual(tools.executedRequests, [first, second], "only the first two tool requests execute")
        XCTAssertEqual(generator.recordedRequests.count, 1)
        guard case .failure(.protocolInvalid) = vm.phase else {
            return XCTFail("expected a typed protocol failure, got \(vm.phase)")
        }
        guard let conversation = try await store.fetchActive() else {
            return XCTFail("expected the persisted conversation")
        }
        XCTAssertEqual(conversation.messages.count, 2, "opener + user; no completed assistant message persisted")
    }

    func testFirstCloudActionWaitsForConsentAcknowledgement() async throws {
        let consent = StubConsentStore(acknowledged: false)
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "Hi there."))]
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, consent: consent)
        await vm.load()

        let sendTask = Task { await vm.send("I feel calm") }
        await harness.pumpMainActor(10)

        XCTAssertTrue(vm.showsConsentPrompt, "consent shown before first cloud processing")
        XCTAssertEqual(generator.recordedRequests.count, 0, "no model request before acknowledgement")
        let beforeAck = try await store.fetchActive()
        XCTAssertEqual(beforeAck?.messages.count, 1, "draft not persisted before acknowledgement")

        await vm.acknowledgeConsentAndContinue()
        await sendTask.value

        XCTAssertTrue(consent.hasAcknowledgedCloudProcessing, "acknowledgement persisted")
        XCTAssertFalse(vm.showsConsentPrompt)
        XCTAssertEqual(generator.recordedRequests.count, 1, "the held action ran after continue")
        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.messages.count, 3)
    }

    // MARK: Consent alert dismissal ownership

    func testAlertDismissalBeforeContinueKeepsStashedAction() async throws {
        let consent = StubConsentStore(acknowledged: false)
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "Hi there."))]
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, consent: consent)
        await vm.load()

        let sendTask = Task { await vm.send("I feel calm") }
        await harness.pumpMainActor(10)
        XCTAssertTrue(vm.showsConsentPrompt, "consent shown before first cloud processing")

        // SwiftUI dismissal sequence: the alert's isPresented binding is set
        // to false before the Continue action runs. Dismissal alone must not
        // drop the stashed action — only Continue/Not-now decide its fate.
        vm.showsConsentPrompt = false
        await vm.acknowledgeConsentAndContinue()
        await sendTask.value

        XCTAssertFalse(vm.showsConsentPrompt)
        XCTAssertTrue(consent.hasAcknowledgedCloudProcessing, "acknowledgement persisted")
        XCTAssertEqual(generator.recordedRequests.count, 1, "the stashed send survived dismissal + continue")
        let stored = try await store.fetchActive()
        XCTAssertEqual(stored?.messages.filter { $0.role == .user }.count, 1, "the first message persisted exactly once")
    }

    func testNotNowDropsStashedActionWithoutRequest() async throws {
        let consent = StubConsentStore(acknowledged: false)
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "Hi there."))]
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator, consent: consent)
        await vm.load()

        let sendTask = Task { await vm.send("I feel calm") }
        await harness.pumpMainActor(10)
        XCTAssertTrue(vm.showsConsentPrompt)

        vm.showsConsentPrompt = false // alert dismissal
        vm.declineConsent()           // "Not now"
        await sendTask.value

        XCTAssertFalse(vm.showsConsentPrompt)
        XCTAssertFalse(consent.hasAcknowledgedCloudProcessing, "Not now does not acknowledge")
        XCTAssertEqual(generator.recordedRequests.count, 0, "no model request after decline")
        let stored = try await store.fetchActive()
        XCTAssertEqual(stored?.messages.count, 1, "opener only; the draft was not persisted")
    }

    // MARK: Retry after persistence failure

    func testRetryAfterUserMessagePersistenceFailureReloads() async throws {
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "That sounds grounding."))]
        ])
        let store = FailingReflectionStore()
        let notes = NoteManager(local: InMemoryNoteDataSource(), eventBus: DomainEventBus())
        await notes.refresh()
        let manager = ReflectionManager(store: store, notes: notes)
        let vm = ReflectionViewModel(
            meditation: ReflectionFixtures.meditation,
            session: ReflectionFixtures.session,
            conversationID: nil,
            reflections: manager,
            generator: generator,
            tools: StubReflectionTools(),
            noteWriter: RecordingNoteWriter(),
            safetyGate: ReflectionSafetyGate(),
            consent: StubConsentStore(acknowledged: true)
        )
        await vm.load()

        await vm.send("first")
        XCTAssertEqual(generator.recordedRequests.count, 1)

        // The next send's user message fails to persist (draft set first,
        // as the composer binding would).
        await store.setFailSave(true)
        vm.draftText = "second"
        await vm.send(vm.draftText)
        guard case .failure(.unavailable) = vm.phase else {
            return XCTFail("expected typed failure, got \(vm.phase)")
        }
        XCTAssertEqual(generator.recordedRequests.count, 1, "no additional model request when the user message failed to persist")
        XCTAssertEqual(vm.draftText, "second", "the draft survives the failed send")

        await store.setFailSave(false)
        await vm.retryLastAction()

        // Retry fell back to load(): no regeneration over a stale mode, so
        // the transcript never gains a model message without its user message.
        XCTAssertEqual(generator.recordedRequests.count, 1, "retry reloaded instead of regenerating")
        guard case .conversation(let conversation) = vm.phase else {
            return XCTFail("expected conversation after retry, got \(vm.phase)")
        }
        XCTAssertEqual(conversation.messages.count, 3, "opener + first user + first assistant")
        let stored = try await store.fetchActive()
        XCTAssertEqual(stored?.messages.count, 3)
    }

    // MARK: Double-tap guards

    func testOverlappingSendsPersistOneUserMessageAndOneRequest() async throws {
        let generator = ScriptedReflectionGenerator([
            .completed(ReflectionResponse(callID: "call-1", text: "That sounds grounding."))
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator)
        await vm.load()

        // Two rapid taps: both land before isGenerating flips.
        async let first: Void = vm.send("I feel calm")
        async let second: Void = vm.send("I feel calm")
        _ = await (first, second)

        XCTAssertEqual(generator.recordedRequests.count, 1, "one model request for the double-tap")
        let stored = try await store.fetchActive()
        let userMessages = stored?.messages.filter { $0.role == .user } ?? []
        XCTAssertEqual(userMessages.count, 1, "the user message is persisted exactly once")
        XCTAssertEqual(userMessages.first?.text, "I feel calm")
        XCTAssertEqual(stored?.messages.count, 3, "opener + one user + one assistant")
    }

    func testOverlappingDraftNoteRequestsGenerateOneProposal() async throws {
        let generator = ScriptedReflectionGenerator([
            [.completed(ReflectionResponse(callID: "call-1", text: "First reflection."))],
            [.completed(ReflectionResponse(callID: "call-2", text: "Second reflection."))],
            [.completed(ReflectionResponse(callID: "call-3", text: "Third reflection."))],
            [.completed(ReflectionResponse(callID: "call-4", text: "Calm body, quiet mind, easy breath."))],
        ])
        let (vm, _, store, _) = await harness.makeHarness(generator: generator)
        await vm.load()
        await vm.send("one")
        await vm.send("two")
        await vm.send("three")

        // Two rapid taps on "Draft a note from this reflection".
        async let first: Void = vm.requestProposal()
        async let second: Void = vm.requestProposal()
        _ = await (first, second)

        XCTAssertEqual(
            generator.recordedRequests.map(\.mode),
            [.followUp, .followUp, .followUp, .proposal],
            "exactly one proposal request for the double-tap"
        )
        let stored = try await store.fetchActive()
        XCTAssertNotNil(stored?.proposal)
        XCTAssertEqual(vm.proposalBody, "Calm body, quiet mind, easy breath.")
    }
}
