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
            try rejectExtraFields(in: object, allowed: ["callID", "tool", "arguments", "thoughtSignature"])
            guard let callID = object["callID"] as? String,
                  let toolName = object["tool"] as? String,
                  let tool = ReflectionToolName(rawValue: toolName),
                  let argumentsObject = object["arguments"] as? [String: Any] else {
                throw ReflectionGenerationError.protocolInvalid("Malformed tool request")
            }
            // Opaque provider token, bounded like every other wire field: it
            // is carried into the trace and handed back on the replayed call.
            let thoughtSignature: String?
            if let rawSignature = object["thoughtSignature"] {
                guard let signature = rawSignature as? String,
                      !signature.isEmpty,
                      signature.count <= 2048 else {
                    throw ReflectionGenerationError.protocolInvalid("Malformed thought signature")
                }
                thoughtSignature = signature
            } else {
                thoughtSignature = nil
            }

            let argumentsData = try JSONSerialization.data(withJSONObject: argumentsObject)
            let arguments: ReflectionToolArguments
            switch tool {
            case .practiceSummary:
                try rejectExtraFields(in: argumentsObject, allowed: ["daysBack"])
                if argumentsObject.isEmpty {
                    arguments = .practiceSummary(PracticeSummaryQuery(daysBack: 30))
                } else {
                    let query = try JSONDecoder().decode(PracticeSummaryQuery.self, from: argumentsData)
                    guard query.daysBack == 30 else {
                        throw ReflectionGenerationError.protocolInvalid("Practice summary window must be 30 days")
                    }
                    arguments = .practiceSummary(query)
                }
            case .findReflections:
                try rejectExtraFields(in: argumentsObject, allowed: ["query", "limit"])
                let query = try JSONDecoder().decode(FindReflectionsQuery.self, from: argumentsData)
                arguments = .findReflections(query)
            }
            return ReflectionToolRequest(
                callID: callID,
                tool: tool,
                arguments: arguments,
                thoughtSignature: thoughtSignature
            )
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
