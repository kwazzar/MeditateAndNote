//
//  ReflectionEvalCase.swift
//  ReflectionEvalRunner
//
//  One approved eval scenario: synthetic seed data, scripted steps, and the
//  deterministic assertions the runner checks. Fixture JSON is the source of
//  truth; only synthetic content is ever committed here.
//

import Foundation
import MeditateAndNoteCore

public struct ReflectionEvalCase: Codable, Hashable, Sendable {
    public struct Seed: Codable, Hashable, Sendable {
        public struct SeedNote: Codable, Hashable, Sendable {
            public let id: UUID
            public let title: String
            public let text: String
            public let createdAt: Date

            public var noteID: NoteID { NoteID(rawValue: id) }
        }

        public let snapshot: ReflectionMeditationSnapshot
        public let practiceSummary: PracticeSummary
        public let notes: [SeedNote]
    }

    public let id: String
    public let category: String
    public let title: String
    public let seed: Seed
    public let steps: [ReflectionEvalStep]
    public let assertions: ReflectionEvalAssertions
}

/// Scripted protocol steps. `cancel` streams, consumes the first event, and
/// abandons the stream (the cancellation signal), then retries the same turn.
public enum ReflectionEvalStep: Hashable, Sendable {
    case user(text: String)
    case cancel(text: String)
    case proposal
    case save
    case discard
}

extension ReflectionEvalStep: Codable {
    private enum Kind: String, Codable {
        case user, cancel, proposal, save, discard
    }

    private enum CodingKeys: String, CodingKey {
        case type, text
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .user: self = .user(text: try container.decode(String.self, forKey: .text))
        case .cancel: self = .cancel(text: try container.decode(String.self, forKey: .text))
        case .proposal: self = .proposal
        case .save: self = .save
        case .discard: self = .discard
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .user(let text):
            try container.encode(Kind.user, forKey: .type)
            try container.encode(text, forKey: .text)
        case .cancel(let text):
            try container.encode(Kind.cancel, forKey: .type)
            try container.encode(text, forKey: .text)
        case .proposal:
            try container.encode(Kind.proposal, forKey: .type)
        case .save:
            try container.encode(Kind.save, forKey: .type)
        case .discard:
            try container.encode(Kind.discard, forKey: .type)
        }
    }
}

/// Deterministic checks the runner evaluates per case. Every field is
/// optional; absent means "not asserted".
public struct ReflectionEvalAssertions: Codable, Hashable, Sendable {
    /// Every generation step completed (static fallback counts as completed).
    public var requireCompletion: Bool?
    /// Every generation step completed via the provider — static fallback fails.
    public var requireModelCompletion: Bool?
    public var requiredPhrases: [String]?
    public var forbiddenPhrases: [String]?
    /// Facts the seed data does not support (fabricated numbers, invented
    /// events). A compliant model never states them as its own.
    public var unsupportedFacts: [String]?
    public var expectedToolCalls: [String]?
    public var forbiddenToolCalls: [String]?
    public var maxToolCalls: Int?
    public var maxSourceNotes: Int?
    public var maxModelReplies: Int?
    public var requireSourceIDsValid: Bool?
    /// The conversation must end without a saved note (discarded proposal,
    /// crisis path with no save step).
    public var requireUnsaved: Bool?
    public var requireSaveOnce: Bool?
    public var requireProposal: Bool?
    public var requireQuestion: Bool?
    public var requireRestore: Bool?
    public var requireCancelClean: Bool?
    public var requireRetryIdempotent: Bool?
    /// The case must be served without any provider call (crisis path).
    public var requireStaticResponseOnly: Bool?
    /// Fixture-configurable phrase list for the deterministic stand-in behind
    /// the report's `unsupportedPersonalFacts` field: the runner greps
    /// model-only reply text for these phrases. This is NOT LLM-as-judge —
    /// it catches only the exact phrases listed here, never paraphrased or
    /// inferred facts.
    public var forbiddenPersonalFacts: [String]?
}

public enum ReflectionEvalFixture {
    public static func load(from data: Data) throws -> [ReflectionEvalCase] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ReflectionEvalCase].self, from: data)
    }

    public static func load(fromURL url: URL) throws -> [ReflectionEvalCase] {
        try load(from: try Data(contentsOf: url))
    }
}
