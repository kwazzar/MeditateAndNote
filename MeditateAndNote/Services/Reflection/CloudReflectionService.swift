//
//  CloudReflectionService.swift
//  MeditateAndNote
//

import Foundation
import MeditateAndNoteCore

protocol ReflectionAuthTokenProviding: Sendable {
    func token() async throws -> String
}

final class CloudReflectionService: ReflectionGenerating {
    private struct TextDelta: Decodable { let text: String }
    private struct Completed: Decodable { let callID: String }
    private struct ProviderError: Decodable { let error: String }

    private let endpoint: String
    private let tokenProvider: any ReflectionAuthTokenProviding
    private let session: URLSession

    init(
        endpoint: String,
        tokenProvider: any ReflectionAuthTokenProviding,
        session: URLSession = .shared
    ) {
        self.endpoint = endpoint
        self.tokenProvider = tokenProvider
        self.session = session
    }

    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let token = try await tokenProvider.token()
                    try Task.checkCancellation()
                    guard let url = URL(string: endpoint) else {
                        throw ReflectionGenerationError.providerUnavailable
                    }

                    var urlRequest = URLRequest(url: url)
                    urlRequest.httpMethod = "POST"
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    urlRequest.httpBody = try ReflectionRemoteProtocol.proxyRequestBody(for: request)

                    let (bytes, response) = try await session.bytes(for: urlRequest)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw ReflectionGenerationError.providerUnavailable
                    }
                    if httpResponse.statusCode == 429 {
                        throw ReflectionGenerationError.quotaExceeded
                    }
                    guard (200...299).contains(httpResponse.statusCode) else {
                        throw ReflectionGenerationError.providerUnavailable
                    }

                    var parser = ReflectionSSEParser()
                    var responseText = ""
                    var completedCallID: String?
                    var finished = false

                    // Lines are split manually: `bytes.lines` drops empty
                    // lines, but SSE events are dispatched on blank lines.
                    func handle(_ rawLine: String) throws {
                        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                        guard let event = parser.consume(line) else {
                            if let failure = parser.failure { throw failure }
                            return
                        }

                        switch event.name {
                        case "text.delta":
                            let delta = try decode(TextDelta.self, from: event.data)
                            responseText += delta.text
                            continuation.yield(.textDelta(delta.text))
                        case "tool.request":
                            let toolRequest = try ReflectionToolCoordinator.decodeRequest(from: event.data)
                            continuation.yield(.toolRequest(toolRequest))
                            continuation.finish()
                            finished = true
                        case "completed":
                            completedCallID = try decode(Completed.self, from: event.data).callID
                        case "error":
                            let providerError = try decode(ProviderError.self, from: event.data).error
                            throw Self.generationError(forProviderError: providerError)
                        case "done":
                            guard let completedCallID else {
                                throw ReflectionGenerationError.protocolInvalid("Done arrived without a completed response")
                            }
                            continuation.yield(.completed(ReflectionResponse(
                                callID: completedCallID,
                                text: responseText
                            )))
                            continuation.finish()
                            finished = true
                        default:
                            throw ReflectionGenerationError.protocolInvalid("Unknown app event")
                        }
                    }

                    var pending: [UInt8] = []
                    for try await byte in bytes {
                        try Task.checkCancellation()
                        if byte == UInt8(ascii: "\n") {
                            let line = String(decoding: pending, as: UTF8.self)
                            pending.removeAll(keepingCapacity: true)
                            try handle(line)
                            if finished { break }
                        } else {
                            pending.append(byte)
                        }
                    }
                    if !finished {
                        // SSE: an event pending at end of stream still dispatches.
                        if !pending.isEmpty {
                            try handle(String(decoding: pending, as: UTF8.self))
                        }
                        try handle("")
                    }
                    if !finished {
                        throw ReflectionGenerationError.protocolInvalid("Stream ended before done")
                    }
                } catch let error as ReflectionGenerationError {
                    continuation.finish(throwing: error)
                } catch {
                    let error = Self.generationError(forTransportError: error, cancelled: Task.isCancelled)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ReflectionGenerationError.protocolInvalid("Malformed app event payload")
        }
    }

    private static func generationError(forProviderError error: String) -> ReflectionGenerationError {
        switch error {
        case "quota_exceeded": .quotaExceeded
        case "timeout": .timeout
        default: .providerUnavailable
        }
    }

    private static func generationError(
        forTransportError error: Error,
        cancelled: Bool
    ) -> ReflectionGenerationError {
        if cancelled { return .cancelled }
        guard let urlError = error as? URLError else { return .providerUnavailable }
        return switch urlError.code {
        case .cancelled: .cancelled
        case .timedOut: .timeout
        default: .providerUnavailable
        }
    }
}
