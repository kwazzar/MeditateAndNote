//
//  ReflectionGeneration.swift
//  MeditateAndNoteCore
//

import Foundation

// MARK: - Generation contracts

public enum ReflectionGenerationMode: String, Codable, Sendable { case followUp, proposal }

/// The only data a generation provider receives: the bounded transcript,
/// tool traces, and the meditation snapshot. Note text reaches the provider
/// only through tool results the model itself requested (`ReflectionToolTrace`);
/// no other app state is included.
public struct ReflectionGenerationRequest: Codable, Hashable, Sendable {
    public let conversationID: UUID
    public let snapshot: ReflectionMeditationSnapshot
    public let mode: ReflectionGenerationMode
    public let messages: [ReflectionMessage]
    public let toolTraces: [ReflectionToolTrace]
    public let modelFollowUpCount: Int
    /// Language code for AI response (en/uk/ru). Default en for backward compat.
    public let languageCode: String

    public init(
        conversationID: UUID,
        snapshot: ReflectionMeditationSnapshot,
        mode: ReflectionGenerationMode,
        messages: [ReflectionMessage],
        toolTraces: [ReflectionToolTrace],
        modelFollowUpCount: Int,
        languageCode: String = "en"
    ) {
        self.conversationID = conversationID
        self.snapshot = snapshot
        self.mode = mode
        self.messages = messages
        self.toolTraces = toolTraces
        self.modelFollowUpCount = modelFollowUpCount
        self.languageCode = languageCode.isEmpty ? "en" : languageCode
    }

    // Backward-compatible decode for stored requests without languageCode.
    private enum CodingKeys: String, CodingKey {
        case conversationID, snapshot, mode, messages, toolTraces, modelFollowUpCount, languageCode
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try c.decode(UUID.self, forKey: .conversationID)
        snapshot = try c.decode(ReflectionMeditationSnapshot.self, forKey: .snapshot)
        mode = try c.decode(ReflectionGenerationMode.self, forKey: .mode)
        messages = try c.decode([ReflectionMessage].self, forKey: .messages)
        toolTraces = try c.decode([ReflectionToolTrace].self, forKey: .toolTraces)
        modelFollowUpCount = try c.decode(Int.self, forKey: .modelFollowUpCount)
        languageCode = try c.decodeIfPresent(String.self, forKey: .languageCode) ?? "en"
    }
}

public struct ReflectionToolRequest: Codable, Hashable, Sendable {
    public let callID: String
    public let tool: ReflectionToolName
    public let arguments: ReflectionToolArguments
    /// Opaque provider token (Gemini thought signature) that must be handed
    /// back verbatim on the replayed call; nil for providers that need none.
    public let thoughtSignature: String?

    public init(
        callID: String,
        tool: ReflectionToolName,
        arguments: ReflectionToolArguments,
        thoughtSignature: String? = nil
    ) {
        self.callID = callID
        self.tool = tool
        self.arguments = arguments
        self.thoughtSignature = thoughtSignature
    }
}

/// A completed model response. Partial streamed text never becomes one of
/// these; only `.completed` events carry the final text.
public struct ReflectionResponse: Codable, Hashable, Sendable {
    public let callID: String
    public let text: String

    public init(callID: String, text: String) {
        self.callID = callID
        self.text = text
    }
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
