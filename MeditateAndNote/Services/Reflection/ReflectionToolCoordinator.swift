//
//  ReflectionToolCoordinator.swift
//  MeditateAndNote
//

import Foundation
import MeditateAndNoteCore

public protocol ReflectionToolExecuting: Sendable {
    func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult
}

public final class ReflectionToolCoordinator: ReflectionToolExecuting {
    private let practiceHistory: any PracticeHistoryProvidable
    private let reflectionHistory: any SavedReflectionHistoryProvidable
    private let sessionID: SessionID
    private let now: @Sendable () -> Date

    init(
        practiceHistory: any PracticeHistoryProvidable,
        reflectionHistory: any SavedReflectionHistoryProvidable,
        sessionID: SessionID,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.practiceHistory = practiceHistory
        self.reflectionHistory = reflectionHistory
        self.sessionID = sessionID
        self.now = now
    }

    public func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult {
        guard !request.callID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReflectionGenerationError.protocolInvalid("Tool call ID is empty")
        }

        switch (request.tool, request.arguments) {
        case (.practiceSummary, .practiceSummary):
            return .practiceSummary(try await practiceHistory.summary(
                excludingSessionID: sessionID,
                before: now(),
                daysBack: 30
            ))
        case let (.findReflections, .findReflections(arguments)):
            let query = SearchQuery(text: String((arguments.query ?? "").prefix(120)))
            let limit = min(max(arguments.limit, 1), 3)
            return .reflections(try await reflectionHistory.find(query: query, limit: limit))
        default:
            throw ReflectionGenerationError.protocolInvalid("Tool and arguments do not match")
        }
    }

    /// Decodes untrusted wire arguments without allowing fields the typed
    /// request would otherwise silently discard (including injected note IDs).
    static func decodeRequest(from data: Data) throws -> ReflectionToolRequest {
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ReflectionGenerationError.protocolInvalid("Tool request must be an object")
            }
            try rejectExtraFields(in: object, allowed: ["callID", "tool", "arguments"])
            guard object["callID"] is String,
                  let toolName = object["tool"] as? String,
                  let tool = ReflectionToolName(rawValue: toolName),
                  let argumentsObject = object["arguments"] as? [String: Any] else {
                throw ReflectionGenerationError.protocolInvalid("Malformed tool request")
            }

            switch tool {
            case .practiceSummary:
                try rejectExtraFields(in: argumentsObject, allowed: ["daysBack"])
            case .findReflections:
                try rejectExtraFields(in: argumentsObject, allowed: ["query", "limit"])
            }
            return try JSONDecoder().decode(ReflectionToolRequest.self, from: data)
        } catch let error as ReflectionGenerationError {
            throw error
        } catch {
            throw ReflectionGenerationError.protocolInvalid("Malformed tool request")
        }
    }

    private static func rejectExtraFields(in object: [String: Any], allowed: Set<String>) throws {
        guard object.keys.allSatisfy(allowed.contains) else {
            throw ReflectionGenerationError.protocolInvalid("Tool request contains extra fields")
        }
    }
}
