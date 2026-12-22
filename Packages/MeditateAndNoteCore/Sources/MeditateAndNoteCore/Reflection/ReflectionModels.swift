//
//  ReflectionModels.swift
//  MeditateAndNoteCore
//

import Foundation

// MARK: - ReflectionMeditationSnapshot

/// Bounded snapshot of the meditation that preceded the reflection. This is
/// the only meditation context that ever leaves the device.
public struct ReflectionMeditationSnapshot: Codable, Hashable, Sendable {
    public let meditationID: MeditationID
    public let title: String
    public let category: String
    public let completedAt: Date
    public let durationSeconds: TimeInterval

    public init(
        meditationID: MeditationID,
        title: String,
        category: String,
        completedAt: Date,
        durationSeconds: TimeInterval
    ) {
        self.meditationID = meditationID
        self.title = title
        self.category = category
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
    }
}

// MARK: - ReflectionMessage

public struct ReflectionMessage: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public enum Source: String, Codable, Sendable { case app, model }

    public let id: UUID
    public let role: Role
    public let source: Source?
    public let sourceCallID: String?
    public let text: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        source: Source?,
        sourceCallID: String?,
        text: String,
        createdAt: Date
    ) {
        self.id = id
        self.role = role
        self.source = source
        self.sourceCallID = sourceCallID
        self.text = text
        self.createdAt = createdAt
    }
}

// MARK: - NoteProposal

public struct NoteProposal: Codable, Hashable, Sendable {
    public let id: UUID
    public let body: String
    public let createdAt: Date

    public init(id: UUID = UUID(), body: String, createdAt: Date) {
        self.id = id
        self.body = body
        self.createdAt = createdAt
    }
}

// MARK: - ReflectionConversationError

public enum ReflectionConversationError: Error, Equatable, Sendable {
    /// A saved conversation is immutable.
    case conversationSaved
    /// More than `ReflectionConversation.maxModelFollowUps` model messages.
    case followUpLimitReached
    /// A model response with this `sourceCallID` was already persisted.
    case duplicateResponse
    /// The conversation is already saved with a different note ID.
    case differentSavedNote
    /// `markSaved` on the active path without a proposal to save.
    case missingProposal
    /// A tool trace with this `callID` was already recorded.
    case duplicateToolTrace
}

// MARK: - ReflectionConversation

/// Aggregate for one post-meditation reflection conversation.
///
/// Owns its invariants: the fixed app opener, at most `maxModelFollowUps`
/// model messages, unique model call IDs, and immutability once saved. Only
/// completed model responses enter through `appendModelMessage(callID:text:)`,
/// so partial streamed output has no path into the transcript.
public struct ReflectionConversation: Identifiable, Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case active, saved }

    public static let maxModelFollowUps = 3
    static let openerText = "How do you feel after this practice?"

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

    public init(id: UUID = UUID(), meditationSessionID: SessionID, meditationSnapshot: ReflectionMeditationSnapshot) {
        self.id = id
        self.meditationSessionID = meditationSessionID
        self.meditationSnapshot = meditationSnapshot
        self.createdAt = .now
        self.updatedAt = createdAt
        self.messages = []
        self.toolTraces = []
        self.status = .active
        self.proposal = nil
        self.savedNoteID = nil
        appendOpener()
    }

    private mutating func appendOpener() {
        messages.append(
            ReflectionMessage(
                role: .assistant,
                source: .app,
                sourceCallID: nil,
                text: Self.openerText,
                createdAt: createdAt
            )
        )
    }

    public mutating func appendUserMessage(_ text: String, at date: Date = .now) throws {
        guard status == .active else { throw ReflectionConversationError.conversationSaved }
        messages.append(
            ReflectionMessage(role: .user, source: nil, sourceCallID: nil, text: text, createdAt: date)
        )
        updatedAt = date
    }

    public mutating func appendModelMessage(callID: String, text: String, at date: Date = .now) throws {
        guard status == .active else { throw ReflectionConversationError.conversationSaved }
        guard !messages.contains(where: { $0.source == .model && $0.sourceCallID == callID }) else {
            throw ReflectionConversationError.duplicateResponse
        }
        let modelCount = messages.lazy.filter { $0.source == .model }.count
        guard modelCount < Self.maxModelFollowUps else {
            throw ReflectionConversationError.followUpLimitReached
        }
        messages.append(
            ReflectionMessage(role: .assistant, source: .model, sourceCallID: callID, text: text, createdAt: date)
        )
        updatedAt = date
    }

    public mutating func recordToolTrace(_ trace: ReflectionToolTrace, at date: Date = .now) throws {
        guard status == .active else { throw ReflectionConversationError.conversationSaved }
        guard !toolTraces.contains(where: { $0.callID == trace.callID }) else {
            throw ReflectionConversationError.duplicateToolTrace
        }
        toolTraces.append(trace)
        updatedAt = date
    }

    public mutating func setProposal(body: String, at date: Date = .now) throws {
        guard status == .active else { throw ReflectionConversationError.conversationSaved }
        proposal = NoteProposal(body: body, createdAt: date)
        updatedAt = date
    }

    public mutating func markSaved(noteID: NoteID, at date: Date = .now) throws {
        guard status == .active else {
            guard savedNoteID == noteID else { throw ReflectionConversationError.differentSavedNote }
            return
        }
        guard proposal != nil else { throw ReflectionConversationError.missingProposal }
        status = .saved
        savedNoteID = noteID
        updatedAt = date
    }
}

// MARK: - Tool contracts

public enum ReflectionToolName: String, Codable, Sendable { case practiceSummary, findReflections }

public struct PracticeSummaryQuery: Codable, Hashable, Sendable {
    public let daysBack: Int

    public init(daysBack: Int) {
        self.daysBack = daysBack
    }
}

public struct FindReflectionsQuery: Codable, Hashable, Sendable {
    public let query: String?
    public let limit: Int

    public init(query: String?, limit: Int) {
        self.query = query
        self.limit = limit
    }
}

public enum ReflectionToolArguments: Codable, Hashable, Sendable {
    case practiceSummary(PracticeSummaryQuery)
    case findReflections(FindReflectionsQuery)
}

public struct PracticeSummary: Codable, Hashable, Sendable {
    public let sessionCount: Int
    public let totalMinutes: Int
    public let currentStreakDays: Int

    public init(sessionCount: Int, totalMinutes: Int, currentStreakDays: Int) {
        self.sessionCount = sessionCount
        self.totalMinutes = totalMinutes
        self.currentStreakDays = currentStreakDays
    }
}

public struct ReflectionExcerpt: Codable, Hashable, Sendable {
    public let noteID: NoteID
    public let title: String
    public let date: Date
    public let text: String

    public init(noteID: NoteID, title: String, date: Date, text: String) {
        self.noteID = noteID
        self.title = title
        self.date = date
        self.text = text
    }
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
    /// Carried from the tool request so the proxy can replay the call with
    /// the provider's thought signature attached (Gemini); nil otherwise.
    public let thoughtSignature: String?

    public init(
        callID: String,
        tool: ReflectionToolName,
        arguments: ReflectionToolArguments,
        result: ReflectionToolResult?,
        sourceNoteIDs: [NoteID],
        thoughtSignature: String? = nil
    ) {
        self.callID = callID
        self.tool = tool
        self.arguments = arguments
        self.result = result
        self.sourceNoteIDs = sourceNoteIDs
        self.thoughtSignature = thoughtSignature
    }
}
