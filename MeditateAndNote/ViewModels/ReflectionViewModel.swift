//
//  ReflectionViewModel.swift
//  MeditateAndNote
//
//  Drives one post-meditation reflection conversation: resume-or-start, the
//  local crisis gate, bounded cloud generation with streamed assistant text,
//  and saving the approved proposal as a Note.
//

import Foundation
import Observation
import MeditateAndNoteCore

@MainActor
@Observable
final class ReflectionViewModel {

    // MARK: - Phase

    enum Phase: Equatable {
        case loading
        case conversation(ReflectionConversation)
        case conflictingActive(ReflectionConversation)
        case crisis
        case failure(ReflectionGenerationError)
    }

    // MARK: - Observable state

    private(set) var phase: Phase = .loading
    var draftText = ""
    private(set) var isGenerating = false
    /// Single-flight guard for `saveProposal()`; also drives disabling Save.
    private(set) var isSaving = false
    /// Streamed assistant text while generating; it never enters the
    /// transcript — only the completed response does.
    private(set) var streamingText = ""
    /// Editable note-draft body, prefilled when the proposal arrives.
    var proposalBody = ""
    /// Settable by the view's alert binding: dismissal alone only clears the
    /// flag — the stashed action's fate belongs to Continue/Not-now.
    var showsConsentPrompt = false

    // MARK: - Dependencies

    private let meditation: Meditation?
    private let session: MeditationSession?
    private let conversationID: UUID?
    private let reflections: any ReflectionProvidable & ReflectionManageable
    private let generator: any ReflectionGenerating
    private let tools: any ReflectionToolExecuting
    private let noteWriter: any NoteProvidable & NoteManageable
    private let safetyGate: ReflectionSafetyGate
    private let consent: any ReflectionConsentStore

    // MARK: - Generation bookkeeping

    /// The ViewModel owns the generation task so the user can cancel it.
    private var generationTask: Task<Void, Never>?
    private var conversation: ReflectionConversation?
    private var pendingCloudAction: (@MainActor () async -> Void)?
    /// Synchronous re-entrancy guard, set before any await: overlapping
    /// sends (double-tap) are dropped, so one draft produces exactly one
    /// user message and one model request.
    private var isCloudActionInFlight = false
    private var retryMode: ReflectionGenerationMode?
    /// Up to two executed tool requests per model response; a third tool
    /// request in the same response is unexpected and fails it typed.
    private static let maxToolRequestsPerResponse = 2

    init(
        meditation: Meditation?,
        session: MeditationSession?,
        conversationID: UUID?,
        reflections: ReflectionProvidable & ReflectionManageable,
        generator: any ReflectionGenerating,
        tools: any ReflectionToolExecuting,
        noteWriter: any NoteProvidable & NoteManageable,
        safetyGate: ReflectionSafetyGate,
        consent: any ReflectionConsentStore
    ) {
        self.meditation = meditation
        self.session = session
        self.conversationID = conversationID
        self.reflections = reflections
        self.generator = generator
        self.tools = tools
        self.noteWriter = noteWriter
        self.safetyGate = safetyGate
        self.consent = consent
    }

    // MARK: - Load / resume

    /// Resumes by explicit ID, then the global active conversation, then
    /// starts from the supplied meditation/session.
    func load() async {
        phase = .loading
        if let conversationID {
            do {
                if let stored = try await reflections.conversation(id: conversationID) {
                    adopt(stored)
                    return
                }
                // Unknown ID: fall through to the global active conversation.
            } catch {
                // An explicit resume that throws must not silently resume a
                // different conversation or start over.
                phase = .failure(.unavailable)
                return
            }
        }
        if let active = try? await reflections.activeConversation() {
            // Opened without a new session (history/relaunch) resumes the
            // active conversation; a new session must decide explicitly.
            if session == nil || active.meditationSessionID == session?.id {
                adopt(active)
            } else {
                phase = .conflictingActive(active)
            }
            return
        }
        await startNewConversation()
    }

    private func startNewConversation() async {
        guard let meditation, let session else {
            phase = .failure(.unavailable)
            return
        }
        do {
            adopt(try await reflections.start(
                snapshot: Self.snapshot(from: meditation, session: session),
                sessionID: session.id
            ))
        } catch {
            phase = .failure(.unavailable)
        }
    }

    private func adopt(_ conversation: ReflectionConversation) {
        let previousProposalBody = self.conversation?.proposal?.body
        self.conversation = conversation
        // Prefill from the proposal, but never clobber user edits: an
        // adopted new proposal refreshes only an untouched body.
        if let proposal = conversation.proposal,
           proposalBody.isEmpty || proposalBody == previousProposalBody {
            proposalBody = proposal.body
        }
        phase = .conversation(conversation)
    }

    private static func snapshot(
        from meditation: Meditation,
        session: MeditationSession
    ) -> ReflectionMeditationSnapshot {
        ReflectionMeditationSnapshot(
            meditationID: meditation.id,
            title: meditation.title.rawValue,
            category: meditation.category.rawValue,
            completedAt: session.completedAt,
            durationSeconds: session.duration.seconds
        )
    }

    var canStartNewConversation: Bool {
        meditation != nil && session != nil
    }

    // MARK: - Conflicting active conversation

    func resumeConflicting() {
        guard case .conflictingActive(let existing) = phase else { return }
        adopt(existing)
    }

    /// Discards the conflicting active conversation and starts a new one from
    /// the supplied meditation/session.
    func discardExistingAndStart() async {
        guard case .conflictingActive(let existing) = phase else { return }
        do {
            try await reflections.discard(conversationID: existing.id)
        } catch {
            phase = .failure(.unavailable)
            return
        }
        conversation = nil
        await startNewConversation()
    }

    // MARK: - Consent gate

    private func runCloudAction(_ action: @MainActor @escaping () async -> Void) async {
        guard !isCloudActionInFlight else { return }
        isCloudActionInFlight = true
        defer { isCloudActionInFlight = false }
        if await consent.hasAcknowledgedCloudProcessing {
            await action()
        } else {
            pendingCloudAction = action
            showsConsentPrompt = true
        }
    }

    func acknowledgeConsentAndContinue() async {
        await consent.acknowledgeCloudProcessing()
        showsConsentPrompt = false
        if let action = pendingCloudAction {
            pendingCloudAction = nil
            isCloudActionInFlight = true
            defer { isCloudActionInFlight = false }
            await action()
        }
    }

    func declineConsent() {
        showsConsentPrompt = false
        pendingCloudAction = nil
    }

    // MARK: - Conversation turns

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Local, deterministic classification before anything is persisted
        // or sent — a crisis draft never reaches manager, generator, or note
        // writer.
        guard safetyGate.classify(trimmed) == .allow else {
            phase = .crisis
            return
        }
        await runCloudAction { await self.performSend(trimmed) }
    }

    private func performSend(_ text: String) async {
        guard let current = conversation, current.status == .active else { return }

        // The user message is persisted before the model request goes out.
        do {
            adopt(try await reflections.appendUserMessage(conversationID: current.id, text: text))
        } catch {
            // Retry must reload (re-reading the transcript), not regenerate
            // in a stale mode without the failed message.
            retryMode = nil
            phase = .failure(.unavailable)
            return
        }
        draftText = ""
        guard let updated = conversation else { return }
        await generate(in: updated, mode: mode(for: updated))
    }

    func requestProposal() async {
        guard let current = conversation, current.status == .active else { return }
        await runCloudAction { await self.generate(in: current, mode: .proposal) }
    }

    /// Follow-up mode until the aggregate's follow-up cap is reached; the
    /// next model response is then the note proposal.
    private func mode(for conversation: ReflectionConversation) -> ReflectionGenerationMode {
        let modelCount = conversation.messages.lazy.filter { $0.source == .model }.count
        return modelCount >= ReflectionConversation.maxModelFollowUps ? .proposal : .followUp
    }

    func cancel() {
        generationTask?.cancel()
    }

    func retryLastAction() async {
        guard case .failure = phase else { return }
        if let current = conversation, current.status == .active, let mode = retryMode {
            await generate(in: current, mode: mode)
        } else {
            await load()
        }
    }

    /// Discards the whole conversation (the proposal's Discard action); the
    /// view leaves the screen afterwards.
    func discardConversation() async {
        guard let current = conversation else { return }
        do {
            try await reflections.discard(conversationID: current.id)
        } catch {
            phase = .failure(.unavailable)
            return
        }
        conversation = nil
        phase = .loading
    }

    func dismissCrisis() {
        guard case .crisis = phase else { return }
        if let current = conversation {
            phase = .conversation(current)
        } else {
            phase = .loading
            Task { await load() }
        }
    }

    // MARK: - Saving the proposal

    /// Creates one Note keyed by the conversation ID (idempotent upsert on
    /// retry), then marks the conversation saved. A second save is a no-op.
    func saveProposal() async throws {
        // Synchronous single-flight: set before the first await, so a
        // concurrent double-tap (or a second call before this suspends)
        // returns immediately instead of racing to a second note/event.
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        guard case .conversation(let current) = phase, current.status == .active,
              current.proposal != nil else { return }
        let note = Note(
            id: NoteID(rawValue: current.id),
            title: NoteTitle("Reflection · \(current.meditationSnapshot.title)"),
            content: NoteContent(proposalBody),
            date: .now
        )
        // Crash/retry between note add and markSaved: the deterministic
        // note already exists in the store — do not add (or publish a
        // second `.noteCreated`) again; only link it to the conversation.
        if try await noteWriter.note(with: note.id) == nil {
            try await noteWriter.add(note)
        }
        adopt(try await reflections.markSaved(conversationID: current.id, noteID: note.id))
    }

    // MARK: - Generation

    private func generate(in conversation: ReflectionConversation, mode: ReflectionGenerationMode) async {
        isGenerating = true
        streamingText = ""
        defer {
            isGenerating = false
            streamingText = ""
        }
        retryMode = mode
        let request = ReflectionGenerationRequest(
            conversationID: conversation.id,
            snapshot: conversation.meditationSnapshot,
            mode: mode,
            messages: conversation.messages,
            toolTraces: conversation.toolTraces,
            modelFollowUpCount: conversation.messages.lazy.filter { $0.source == .model }.count
        )
        let task = Task { await self.consume(request) }
        generationTask = task
        await task.value
    }

    private func consume(_ initialRequest: ReflectionGenerationRequest) async {
        var toolRequestsSeen = 0
        var request = initialRequest
        do {
            // One logical model response may span several generator streams:
            // the cloud service ends its stream right after a tool request,
            // so a stream that handled tool requests but never completed is
            // continued with a rebuilt request carrying the recorded traces.
            while true {
                var completed: ReflectionResponse?
                var handledInStream = 0
                for try await event in generator.stream(request) {
                    switch event {
                    case .textDelta(let delta):
                        streamingText += delta
                    case .toolRequest(let toolRequest):
                        toolRequestsSeen += 1
                        guard toolRequestsSeen <= Self.maxToolRequestsPerResponse else {
                            throw ReflectionGenerationError.protocolInvalid("Unexpected third tool request in one response")
                        }
                        let result = try await tools.execute(toolRequest)
                        let trace = ReflectionToolTrace(
                            callID: toolRequest.callID,
                            tool: toolRequest.tool,
                            arguments: toolRequest.arguments,
                            result: result,
                            sourceNoteIDs: Self.sourceNoteIDs(in: result),
                            thoughtSignature: toolRequest.thoughtSignature
                        )
                        adopt(try await reflections.recordToolTrace(
                            conversationID: request.conversationID,
                            trace: trace
                        ))
                        handledInStream += 1
                    case .completed(let response):
                        completed = response
                    }
                }
                guard !Task.isCancelled else { return }
                if let completed {
                    // Only completed output is persisted.
                    if request.mode == .proposal {
                        adopt(try await reflections.setProposal(
                            conversationID: request.conversationID,
                            body: completed.text
                        ))
                    } else {
                        adopt(try await reflections.appendModelMessage(
                            conversationID: request.conversationID,
                            callID: completed.callID,
                            text: completed.text
                        ))
                    }
                    return
                }
                guard handledInStream > 0, let updated = conversation else {
                    phase = .failure(.protocolInvalid("Stream ended without a completed response"))
                    return
                }
                // Rebuild from the adopted conversation: same ID, snapshot
                // and mode; updated messages, tool traces, follow-up count.
                request = ReflectionGenerationRequest(
                    conversationID: updated.id,
                    snapshot: updated.meditationSnapshot,
                    mode: request.mode,
                    messages: updated.messages,
                    toolTraces: updated.toolTraces,
                    modelFollowUpCount: updated.messages.lazy.filter { $0.source == .model }.count
                )
            }
        } catch is CancellationError {
            // Cancelled mid-stream: no partial assistant output is persisted.
            return
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failure(Self.failure(from: error))
        }
    }

    private static func sourceNoteIDs(in result: ReflectionToolResult) -> [NoteID] {
        if case .reflections(let excerpts) = result {
            return excerpts.map(\.noteID)
        }
        return []
    }

    private static func failure(from error: Error) -> ReflectionGenerationError {
        (error as? ReflectionGenerationError) ?? .providerUnavailable
    }
}
