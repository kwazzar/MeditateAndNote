//
//  ReflectionManager.swift
//  MeditateAndNote
//
//  Application Service: orchestrates reflection conversations
//

import Foundation
import MeditateAndNoteCore

// MARK: - Protocols for ViewModels

protocol ReflectionProvidable: Sendable {
    func conversation(id: UUID) async throws -> ReflectionConversation?
    func activeConversation() async throws -> ReflectionConversation?
    func savedReflectionExcerpts(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt]
}

protocol ReflectionManageable: Sendable {
    func start(snapshot: ReflectionMeditationSnapshot, sessionID: SessionID) async throws -> ReflectionConversation
    func appendUserMessage(conversationID: UUID, text: String) async throws -> ReflectionConversation
    func appendModelMessage(conversationID: UUID, callID: String, text: String) async throws -> ReflectionConversation
    func recordToolTrace(conversationID: UUID, trace: ReflectionToolTrace) async throws -> ReflectionConversation
    func setProposal(conversationID: UUID, body: String) async throws -> ReflectionConversation
    func discard(conversationID: UUID) async throws
    func markSaved(conversationID: UUID, noteID: NoteID) async throws -> ReflectionConversation
    func deleteConversations(forNoteIDs noteIDs: [NoteID]) async throws
}

// MARK: - Reflection Operation Error

enum ReflectionOperationError: Error, Equatable {
    case loadFailed
    case saveFailed
    case deleteFailed
    case activeConversationExists
    case conversationNotFound
}

// MARK: - Reflection Manager (Application Service)

final actor ReflectionManager: ReflectionProvidable, ReflectionManageable {
    private let store: any ReflectionConversationStore
    private let notes: any NoteProvidable

    // Reentrancy gate: `start`'s check-then-act spans two store hops, so two
    // overlapping starts could both observe "no active conversation" and both
    // save. Starts are serialized; a waiter then runs the normal rules against
    // the first start's outcome (same session resumes, different session
    // throws `.activeConversationExists`).
    private var startInFlight = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    init(store: any ReflectionConversationStore, notes: any NoteProvidable) {
        self.store = store
        self.notes = notes
    }

    // MARK: - ReflectionProvidable

    func conversation(id: UUID) async throws -> ReflectionConversation? {
        do {
            return try await store.fetch(id: id)
        } catch {
            throw ReflectionOperationError.loadFailed
        }
    }

    func activeConversation() async throws -> ReflectionConversation? {
        do {
            return try await store.fetchActive()
        } catch {
            throw ReflectionOperationError.loadFailed
        }
    }

    func savedReflectionExcerpts(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt] {
        let allNotes = await notes.currentNotes
        let conversations: [ReflectionConversation]
        do {
            conversations = try await store.fetch(savedNoteIDs: allNotes.map(\.id))
        } catch {
            throw ReflectionOperationError.loadFailed
        }
        let noteByID = Dictionary(allNotes.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        let excerpts = conversations.compactMap { conversation -> ReflectionExcerpt? in
            guard let savedNoteID = conversation.savedNoteID,
                  let note = noteByID[savedNoteID],
                  NoteFilter.matches(note, query: query) else { return nil }
            return ReflectionExcerpt(
                noteID: note.id,
                title: note.title.rawValue,
                date: note.date,
                text: String(note.content.rawValue.prefix(500))
            )
        }
        return Array(excerpts.sorted { $0.date > $1.date }.prefix(max(limit, 0)))
    }

    // MARK: - ReflectionManageable

    func start(snapshot: ReflectionMeditationSnapshot, sessionID: SessionID) async throws -> ReflectionConversation {
        while startInFlight {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                startWaiters.append(continuation)
            }
        }
        startInFlight = true
        defer { finishStart() }
        return try await performStart(snapshot: snapshot, sessionID: sessionID)
    }

    func appendUserMessage(conversationID: UUID, text: String) async throws -> ReflectionConversation {
        try await mutate(conversationID) { try $0.appendUserMessage(text) }
    }

    func appendModelMessage(conversationID: UUID, callID: String, text: String) async throws -> ReflectionConversation {
        try await mutate(conversationID) { try $0.appendModelMessage(callID: callID, text: text) }
    }

    func recordToolTrace(conversationID: UUID, trace: ReflectionToolTrace) async throws -> ReflectionConversation {
        try await mutate(conversationID) { try $0.recordToolTrace(trace) }
    }

    func setProposal(conversationID: UUID, body: String) async throws -> ReflectionConversation {
        try await mutate(conversationID) { try $0.setProposal(body: body) }
    }

    func discard(conversationID: UUID) async throws {
        // Idempotent: an already-discarded or unknown ID is a no-op, so a
        // stale "discard and start" flow cannot fail on a second tap.
        do {
            try await store.delete(id: conversationID)
        } catch {
            throw ReflectionOperationError.deleteFailed
        }
    }

    func markSaved(conversationID: UUID, noteID: NoteID) async throws -> ReflectionConversation {
        try await mutate(conversationID) { try $0.markSaved(noteID: noteID) }
    }

    func deleteConversations(forNoteIDs noteIDs: [NoteID]) async throws {
        let conversations: [ReflectionConversation]
        do {
            conversations = try await store.fetch(savedNoteIDs: noteIDs)
        } catch {
            throw ReflectionOperationError.loadFailed
        }
        do {
            for conversation in conversations {
                try await store.delete(id: conversation.id)
            }
        } catch {
            throw ReflectionOperationError.deleteFailed
        }
    }

    // MARK: - Private

    /// Releases the start slot and wakes every queued start; each re-checks
    /// the gate and re-queues if another start claimed the slot first.
    private func finishStart() {
        startInFlight = false
        let waiters = startWaiters
        startWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func performStart(snapshot: ReflectionMeditationSnapshot, sessionID: SessionID) async throws -> ReflectionConversation {
        if let active = try await activeConversation() {
            // Keyed by the exact completed meditation session, not snapshot
            // equality: only the same session resumes, any other session must
            // go through the explicit resume-or-discard decision.
            guard active.meditationSessionID == sessionID else {
                throw ReflectionOperationError.activeConversationExists
            }
            return active
        }
        let conversation = ReflectionConversation(
            meditationSessionID: sessionID,
            meditationSnapshot: snapshot
        )
        do {
            try await store.save(conversation)
        } catch {
            throw ReflectionOperationError.saveFailed
        }
        return conversation
    }

    /// Loads, mutates through the aggregate (which owns all invariants), and
    /// persists. Aggregate errors (`ReflectionConversationError`) propagate
    /// as-is; store failures become `ReflectionOperationError`.
    private func mutate(
        _ id: UUID,
        _ change: (inout ReflectionConversation) throws -> Void
    ) async throws -> ReflectionConversation {
        guard var conversation = try await conversation(id: id) else {
            throw ReflectionOperationError.conversationNotFound
        }
        try change(&conversation)
        do {
            try await store.save(conversation)
        } catch {
            throw ReflectionOperationError.saveFailed
        }
        return conversation
    }
}
