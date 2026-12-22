//
//  ProxyReflectionGenerator.swift
//  ReflectionEvalRunner
//
//  Eval-side client for the production reflection proxy. It reuses
//  `ReflectionRemoteProtocol` and an SSE parser with the same app-event
//  semantics as the app's CloudReflectionService — the benchmark goes through
//  the production proxy, never a second provider. Direct-provider comparisons
//  are outside this runner; when a mode is labeled diagnostic it is excluded
//  from comparative reporting.
//

import Foundation
import MeditateAndNoteCore

public final class ProxyReflectionGenerator: ReflectionGenerating {
    private struct TextDelta: Decodable { let text: String }
    private struct Completed: Decodable { let callID: String }
    private struct ProviderError: Decodable { let error: String }

    private let endpoint: URL
    private let token: String
    private let session: URLSession

    public init(endpoint: URL, token: String, session: URLSession = .shared) {
        self.endpoint = endpoint
        self.token = token
        self.session = session
    }

    public func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    var urlRequest = URLRequest(url: self.endpoint)
                    urlRequest.httpMethod = "POST"
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    urlRequest.setValue("Bearer \(self.token)", forHTTPHeaderField: "Authorization")
                    urlRequest.httpBody = try ReflectionRemoteProtocol.proxyRequestBody(for: request)

                    let (bytes, response) = try await self.session.bytes(for: urlRequest)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw ReflectionGenerationError.providerUnavailable
                    }
                    if httpResponse.statusCode == 429 {
                        throw ReflectionGenerationError.quotaExceeded
                    }
                    guard (200...299).contains(httpResponse.statusCode) else {
                        throw ReflectionGenerationError.providerUnavailable
                    }

                    try await Self.consume(bytes: bytes, continuation: continuation)
                } catch let error as ReflectionGenerationError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: Self.generationError(forTransportError: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Same app-event semantics as the production client: `done` requires a
    /// completed response, `tool.request` ends the reply (the caller re-streams
    /// with the resolved tool trace), and a stream ending before `done` fails
    /// typed. Lines are split manually — `bytes.lines` drops the blank lines
    /// SSE events are dispatched on.
    static func consume(
        bytes: URLSession.AsyncBytes,
        continuation: AsyncThrowingStream<ReflectionStreamEvent, Error>.Continuation
    ) async throws {
        var parser = ReflectionSSEParser()
        var responseText = ""
        var completedCallID: String?
        var finished = false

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
                let toolRequest = try decodeToolRequest(from: event.data)
                continuation.yield(.toolRequest(toolRequest))
                continuation.finish()
                finished = true
            case "completed":
                completedCallID = try decode(Completed.self, from: event.data).callID
            case "error":
                let providerError = try decode(ProviderError.self, from: event.data).error
                throw generationError(forProviderError: providerError)
            case "done":
                guard let completedCallID else {
                    throw ReflectionGenerationError.protocolInvalid("Done arrived without a completed response")
                }
                continuation.yield(.completed(ReflectionResponse(callID: completedCallID, text: responseText)))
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
                if finished { return }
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
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ReflectionGenerationError.protocolInvalid("Malformed app event payload")
        }
    }

    /// Same bounded decode as the app's ReflectionToolCoordinator: known tool
    /// names only, no extra fields, practice summary window fixed at 30 days.
    static func decodeToolRequest(from data: Data) throws -> ReflectionToolRequest {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ReflectionGenerationError.protocolInvalid("Tool request must be an object")
        }
        try rejectExtraFields(in: object, allowed: ["callID", "tool", "arguments", "thoughtSignature"])
        guard let callID = object["callID"] as? String,
              let toolName = object["tool"] as? String,
              let tool = ReflectionToolName(rawValue: toolName),
              let argumentsObject = object["arguments"] as? [String: Any] else {
            throw ReflectionGenerationError.protocolInvalid("Malformed tool request")
        }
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
                let query = try decode(PracticeSummaryQuery.self, from: argumentsData)
                guard query.daysBack == 30 else {
                    throw ReflectionGenerationError.protocolInvalid("Practice summary window must be 30 days")
                }
                arguments = .practiceSummary(query)
            }
        case .findReflections:
            try rejectExtraFields(in: argumentsObject, allowed: ["query", "limit"])
            arguments = .findReflections(try decode(FindReflectionsQuery.self, from: argumentsData))
        }
        return ReflectionToolRequest(
            callID: callID,
            tool: tool,
            arguments: arguments,
            thoughtSignature: thoughtSignature
        )
    }

    private static func rejectExtraFields(
        in object: [String: Any],
        allowed: Set<String>
    ) throws {
        let extra = Set(object.keys).subtracting(allowed)
        guard extra.isEmpty else {
            throw ReflectionGenerationError.protocolInvalid("Unexpected fields in tool request: \(extra.sorted().joined(separator: ", "))")
        }
    }

    private static func generationError(forProviderError error: String) -> ReflectionGenerationError {
        switch error {
        case "quota_exceeded": .quotaExceeded
        case "timeout": .timeout
        default: .providerUnavailable
        }
    }

    private static func generationError(forTransportError error: Error) -> ReflectionGenerationError {
        if Task.isCancelled { return .cancelled }
        guard let urlError = error as? URLError else { return .providerUnavailable }
        return switch urlError.code {
        case .cancelled: .cancelled
        case .timedOut: .timeout
        default: .providerUnavailable
        }
    }
}

// MARK: - SSE parser

/// Benchmark-side copy of the app's ReflectionSSEParser (same app-event
/// semantics); the app target is not importable from the package.
struct ReflectionSSEParser {
    private(set) var failure: ReflectionGenerationError?
    private var eventName = ""
    private var dataLines: [String] = []

    mutating func consume(_ line: String) -> ReflectionSSEWireEvent? {
        guard failure == nil else { return nil }

        if line.isEmpty || line == "\r" {
            defer { reset() }
            guard !eventName.isEmpty else { return nil }
            do {
                return try ReflectionRemoteProtocol.wireEvent(
                    name: eventName,
                    data: dataLines.joined(separator: "\n")
                )
            } catch let error as ReflectionGenerationError {
                failure = error
            } catch {
                failure = .protocolInvalid("Malformed app event")
            }
            return nil
        }

        if line.hasPrefix("event:") {
            eventName = Self.value(from: String(line.dropFirst(6)))
        } else if line.hasPrefix("data:") {
            dataLines.append(Self.value(from: String(line.dropFirst(5))))
        }
        return nil
    }

    private static func value(from field: String) -> String {
        field.first == " " ? String(field.dropFirst()) : field
    }

    private mutating func reset() {
        eventName = ""
        dataLines = []
    }
}
