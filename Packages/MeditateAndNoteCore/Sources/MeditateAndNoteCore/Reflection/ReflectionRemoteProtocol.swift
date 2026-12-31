//
//  ReflectionRemoteProtocol.swift
//  MeditateAndNoteCore
//

import Foundation

public struct ReflectionSSEWireEvent: Equatable, Sendable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public enum ReflectionRemoteProtocol {
    private struct ProxyRequest: Encodable {
        let conversationID: UUID
        let mode: ReflectionGenerationMode
        let meditation: ReflectionMeditationSnapshot
        let messages: [ReflectionMessage]
        let toolTraces: [ReflectionToolTrace]
        let language: String
    }

    private static let appEventNames: Set<String> = [
        "text.delta", "tool.request", "completed", "error", "done"
    ]

    public static func proxyRequestBody(for request: ReflectionGenerationRequest) throws -> Data {
        let messages = request.messages.suffix(8).map { message in
            ReflectionMessage(
                id: message.id,
                role: message.role,
                source: message.source,
                sourceCallID: message.sourceCallID,
                text: String(message.text.prefix(2_000)),
                createdAt: message.createdAt
            )
        }
        let body = ProxyRequest(
            conversationID: request.conversationID,
            mode: request.mode,
            meditation: request.snapshot,
            messages: messages,
            toolTraces: Array(request.toolTraces.suffix(3)),
            language: request.languageCode
        )
        return try JSONEncoder().encode(body)
    }

    public static func wireEvent(name: String, data: String) throws -> ReflectionSSEWireEvent? {
        guard !name.isEmpty else { return nil }
        guard appEventNames.contains(name) else {
            throw ReflectionGenerationError.protocolInvalid("Unknown app event: \(name)")
        }
        return ReflectionSSEWireEvent(name: name, data: Data(data.utf8))
    }
}
