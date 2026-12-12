//
//  FoundationModelsReflectionGenerator.swift
//  ReflectionBenchmarkKit
//
//  Benchmark adapter from the canonical reflection contracts onto Apple's
//  Foundation Models framework (iOS/macOS 26). Uses SystemLanguageModel only
//  — no Private Cloud Compute, no third-party providers. The whole surface is
//  unavailable below 26; the iOS 17 app target links the package and gates
//  construction behind #available (see ReflectionGeneratorFactory).
//
//  The adapter never substitutes a provider: an unavailable model fails typed
//  with `ReflectionGenerationError.unavailable`. Every `stream` call builds a
//  fresh session whose context is rehydrated from the canonical messages and
//  tool traces — nothing rides on hidden model state.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
import MeditateAndNoteCore
#endif

#if canImport(FoundationModels)

// MARK: - Session seam

@available(iOS 26.0, macOS 26.0, *)
/// Internal seam for deterministic tests: production binds
/// `LanguageModelSession.streamResponse`, tests replay canned snapshots.
protocol ReflectionStreamingSession: Sendable {
    /// Yields accumulated partial-text snapshots, like `ResponseStream<String>`.
    func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error>
}

@available(iOS 26.0, macOS 26.0, *)
private struct FoundationModelsStreamingSession: ReflectionStreamingSession {
    private let session: LanguageModelSession

    init(session: LanguageModelSession) {
        self.session = session
    }

    func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in session.streamResponse(to: prompt) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Delta accumulation

@available(iOS 26.0, macOS 26.0, *)
/// Tracks the text emitted so far and derives the uncaptured suffix. Compares
/// UTF-8 code units, not Characters: AFM may split a composed grapheme across
/// snapshots, and a Character-prefix comparison would then treat every later
/// snapshot as a rewrite and drop the whole rest of the response.
struct TextDeltaAccumulator {
    private(set) var text = ""

    /// The suffix of `partial` not yet emitted, or nil when the snapshot did
    /// not grow monotonically (repeated or rewritten text is dropped).
    mutating func append(_ partial: String) -> String? {
        guard partial.utf8.count > text.utf8.count, partial.utf8.starts(with: text.utf8) else { return nil }
        let delta = String(decoding: partial.utf8.dropFirst(text.utf8.count), as: UTF8.self)
        text = partial
        return delta
    }
}

// MARK: - Watchdog

/// The response produced no completion within the watchdog deadline.
private struct StalledResponseError: Error {}

// MARK: - Native tools

@available(iOS 26.0, macOS 26.0, *)
enum ReflectionToolAcknowledgment {
    /// What a native tool returns into the session: the real result is
    /// attached to the conversation trace by the app, so the model must not
    /// quote data it never received.
    static let text =
        "Tool call accepted. The app attaches the result to the conversation trace. Never quote practice data you have not received."
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
struct PracticeSummaryArguments {
    @Guide(description: "Lookback window in days. The app fixes it at 30.")
    var daysBack: Int
}

@available(iOS 26.0, macOS 26.0, *)
struct PracticeSummaryNativeTool: Tool {
    /// Mirrors ReflectionToolCoordinator's fixed 30-day window.
    static let windowDays = 30

    let continuation: AsyncThrowingStream<ReflectionStreamEvent, Error>.Continuation

    var name: String { ReflectionToolName.practiceSummary.rawValue }
    var description: String {
        "Returns the user's 30-day practice summary: session count, total minutes, current streak."
    }

    func call(arguments: PracticeSummaryArguments) async throws -> String {
        continuation.yield(.toolRequest(ReflectionToolRequest(
            callID: UUID().uuidString,
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: Self.windowDays))
        )))
        return ReflectionToolAcknowledgment.text
    }
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
struct FindReflectionsArguments {
    @Guide(description: "Free text matched against past reflections; empty matches all.")
    var query: String
    @Guide(description: "How many reflections to return, between 1 and 3.")
    var limit: Int
}

@available(iOS 26.0, macOS 26.0, *)
struct FindReflectionsNativeTool: Tool {
    /// Mirrors ReflectionToolCoordinator's bounds: query at most 120 chars,
    /// limit clamped to 1...3.
    static let maxQueryLength = 120
    static let minLimit = 1
    static let maxLimit = 3

    let continuation: AsyncThrowingStream<ReflectionStreamEvent, Error>.Continuation

    var name: String { ReflectionToolName.findReflections.rawValue }
    var description: String {
        "Searches the user's saved reflections and returns matching excerpts."
    }

    func call(arguments: FindReflectionsArguments) async throws -> String {
        continuation.yield(.toolRequest(ReflectionToolRequest(
            callID: UUID().uuidString,
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(
                query: String(arguments.query.prefix(Self.maxQueryLength)),
                limit: min(max(arguments.limit, Self.minLimit), Self.maxLimit)
            ))
        )))
        return ReflectionToolAcknowledgment.text
    }
}

// MARK: - Adapter

@available(iOS 26.0, macOS 26.0, *)
public final class FoundationModelsReflectionGenerator: ReflectionGenerating {

    /// Bounds one streamed response: a model that never finishes fails typed
    /// instead of hanging the benchmark.
    static let defaultWatchdogTimeout: Duration = .seconds(60)

    private let availability: any ReflectionAvailabilityReading
    private let watchdogTimeout: Duration
    private let sessionFactory: @Sendable (
        _ tools: [any Tool],
        _ transcript: Transcript
    ) -> any ReflectionStreamingSession

    public convenience init(availability: ReflectionAvailabilityReading = SystemReflectionAvailability()) {
        self.init(
            availability: availability,
            sessionFactory: { tools, transcript in
                FoundationModelsStreamingSession(session: LanguageModelSession(
                    model: .default,
                    tools: tools,
                    transcript: transcript
                ))
            }
        )
    }

    init(
        availability: ReflectionAvailabilityReading = SystemReflectionAvailability(),
        sessionFactory: @escaping @Sendable ([any Tool], Transcript) -> any ReflectionStreamingSession,
        watchdogTimeout: Duration = FoundationModelsReflectionGenerator.defaultWatchdogTimeout
    ) {
        self.availability = availability
        self.watchdogTimeout = watchdogTimeout
        self.sessionFactory = sessionFactory
    }

    public func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                // Typed gate: an unavailable model never silently switches
                // providers — cloud remains the app default.
                guard await availability.isAvailable else {
                    continuation.finish(throwing: ReflectionGenerationError.unavailable)
                    return
                }
                let session = sessionFactory(
                    [
                        PracticeSummaryNativeTool(continuation: continuation),
                        FindReflectionsNativeTool(continuation: continuation)
                    ],
                    Self.transcript(for: request)
                )
                await Self.emit(
                    partials: session.streamResponse(to: Self.prompt(for: request)),
                    callID: UUID().uuidString,
                    watchdogTimeout: watchdogTimeout,
                    into: continuation
                )
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Pipeline (internal for tests)

    /// Consumes accumulated-text snapshots, forwards monotonic text deltas,
    /// and ends with exactly one completed response carrying the full text.
    /// A watchdog bounds the whole consumption: if the response does not
    /// finish within `watchdogTimeout`, the stream fails typed instead of
    /// hanging. The deadline sleep is cancelled as soon as the response
    /// completes, so the success path waits for nothing.
    static func emit(
        partials: some AsyncSequence<String, Error> & Sendable,
        callID: String,
        watchdogTimeout: Duration,
        into continuation: AsyncThrowingStream<ReflectionStreamEvent, Error>.Continuation
    ) async {
        do {
            let text = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    var accumulator = TextDeltaAccumulator()
                    for try await partial in partials {
                        if let delta = accumulator.append(partial) {
                            continuation.yield(.textDelta(delta))
                        }
                    }
                    return accumulator.text
                }
                group.addTask {
                    try await Task.sleep(for: watchdogTimeout)
                    throw StalledResponseError()
                }
                do {
                    let text = try await group.next() ?? ""
                    group.cancelAll()
                    // Drain the cancelled loser so its cancellation error
                    // cannot surface when the group scope exits.
                    _ = try? await group.next()
                    return text
                } catch {
                    group.cancelAll()
                    _ = try? await group.next()
                    throw error
                }
            }
            continuation.yield(.completed(ReflectionResponse(callID: callID, text: text)))
            continuation.finish()
        } catch {
            continuation.finish(throwing: generationError(for: error))
        }
    }

    static func generationError(for error: any Error) -> ReflectionGenerationError {
        if let domainError = error as? ReflectionGenerationError { return domainError }
        if error is StalledResponseError { return .timeout }
        if error is CancellationError { return .cancelled }
        guard let generationError = error as? LanguageModelSession.GenerationError else {
            return .providerUnavailable
        }
        switch generationError {
        case .rateLimited:
            return .quotaExceeded
        case .exceededContextWindowSize:
            return .protocolInvalid("Reflection context exceeds the on-device model window")
        default:
            // Refusals, guardrails, missing assets or languages: the
            // benchmark only needs to know the model didn't deliver.
            return .providerUnavailable
        }
    }

    // MARK: Context rehydration

    /// Rebuilds the prior conversation from the canonical request — tool
    /// traces first (only completed ones pair call and output), then messages
    /// in order. Traces without a result would dangle in the transcript, so
    /// they are dropped.
    static func transcript(for request: ReflectionGenerationRequest) -> Transcript {
        var entries: [Transcript.Entry] = [
            .instructions(Transcript.Instructions(segments: [
                .text(Transcript.TextSegment(content: instructions))
            ], toolDefinitions: []))
        ]
        for trace in request.toolTraces where trace.result != nil {
            let toolName = trace.tool.rawValue
            entries.append(.toolCalls(Transcript.ToolCalls([
                Transcript.ToolCall(id: trace.callID, toolName: toolName, arguments: argumentsContent(for: trace.arguments))
            ])))
            entries.append(.toolOutput(Transcript.ToolOutput(
                id: trace.callID,
                toolName: toolName,
                segments: [.text(Transcript.TextSegment(content: resultJSON(trace.result)))]
            )))
        }
        for message in request.messages {
            switch message.role {
            case .user:
                entries.append(.prompt(Transcript.Prompt(segments: [
                    .text(Transcript.TextSegment(content: message.text))
                ])))
            case .assistant:
                entries.append(.response(Transcript.Response(assetIDs: [], segments: [
                    .text(Transcript.TextSegment(content: message.text))
                ])))
            }
        }
        return Transcript(entries: entries)
    }

    static func argumentsContent(for arguments: ReflectionToolArguments) -> GeneratedContent {
        switch arguments {
        case .practiceSummary(let query):
            return GeneratedContent(properties: ["daysBack": query.daysBack])
        case .findReflections(let query):
            return GeneratedContent(properties: ["query": query.query ?? "", "limit": query.limit])
        }
    }

    static func resultJSON(_ result: ReflectionToolResult?) -> String {
        guard let result, let data = try? JSONEncoder().encode(result) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func prompt(for request: ReflectionGenerationRequest) -> String {
        let snapshot = request.snapshot
        let context = "Meditation: \"\(snapshot.title)\" (\(snapshot.category), \(Int(snapshot.durationSeconds)) s)."
        switch request.mode {
        case .followUp:
            return "\(context) Continue the reflection: respond briefly and warmly to the user's latest message."
        case .proposal:
            return "\(context) Offer to save a short note capturing this reflection in a few sentences."
        }
    }

    static let instructions =
        "You are the post-meditation reflection companion in MeditateAndNote. Be brief, warm and concrete. You may call the practice summary and reflection search tools when the user asks about their practice history, at most two calls per reply. Never invent practice data you have not received."
}

#endif
