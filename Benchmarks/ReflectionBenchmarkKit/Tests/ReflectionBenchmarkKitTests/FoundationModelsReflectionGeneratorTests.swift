//
//  FoundationModelsReflectionGeneratorTests.swift
//  ReflectionBenchmarkKitTests
//
//  Deterministic adapter tests: availability is injected through the reading
//  protocol, streaming is bound through the internal session seam, and the
//  native tools are invoked directly — no live model call, so these run fast
//  on any machine regardless of Apple Intelligence state.
//

import XCTest
@testable import ReflectionBenchmarkKit
import MeditateAndNoteCore
#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
final class FoundationModelsReflectionGeneratorTests: XCTestCase {

    private let request = ReflectionGenerationRequest(
        conversationID: UUID(),
        snapshot: ReflectionMeditationSnapshot(
            meditationID: "body-scan",
            title: "Body Scan",
            category: "Mindfulness",
            completedAt: .now,
            durationSeconds: 600
        ),
        mode: .followUp,
        messages: [],
        toolTraces: [],
        modelFollowUpCount: 0
    )

    // MARK: - Doubles

    private struct StaticAvailability: ReflectionAvailabilityReading {
        let available: Bool
        var isAvailable: Bool { available }
        func report() async -> ReflectionAvailabilityReport {
            ReflectionAvailabilityReport(
                isAvailable: available,
                osVersion: "test",
                chip: "test",
                modelVariant: nil,
                contextSize: nil
            )
        }
    }

    /// Replays canned accumulated-text snapshots, like `ResponseStream<String>`.
    private struct FakeStreamingSession: ReflectionStreamingSession {
        let parts: [String]
        func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                for part in parts { continuation.yield(part) }
                continuation.finish()
            }
        }
    }

    private func generator(available: Bool = true, parts: [String]) -> FoundationModelsReflectionGenerator {
        FoundationModelsReflectionGenerator(
            availability: StaticAvailability(available: available),
            sessionFactory: { _, _ in FakeStreamingSession(parts: parts) }
        )
    }

    private func collectEvents(
        from stream: AsyncThrowingStream<ReflectionStreamEvent, Error>
    ) async -> (events: [ReflectionStreamEvent], thrown: (any Error)?) {
        var events: [ReflectionStreamEvent] = []
        var thrown: (any Error)?
        do {
            for try await event in stream { events.append(event) }
        } catch {
            thrown = error
        }
        return (events, thrown)
    }

    // MARK: - Availability gate

    func testUnavailableAFMMapsToGenerationErrorUnavailable() async throws {
        let adapter = generator(available: false, parts: ["never reached"])

        let (events, thrown) = await collectEvents(from: adapter.stream(request))

        XCTAssertEqual(thrown as? ReflectionGenerationError, .unavailable)
        XCTAssertTrue(events.isEmpty, "an unavailable model yields no events and never falls back to another provider")
    }

    // MARK: - Streaming pipeline

    func testTextSnapshotStreamProducesMonotonicTextDeltas() async throws {
        let adapter = generator(parts: ["Hello", "Hello wor", "Hello wor", "Hello world"])

        let (events, thrown) = await collectEvents(from: adapter.stream(request))

        XCTAssertNil(thrown)
        let deltas = events.compactMap { event -> String? in
            if case .textDelta(let delta) = event { return delta }
            return nil
        }
        // Each snapshot is the accumulated text so far: the delta is its
        // uncaptured suffix, and a repeated snapshot emits nothing.
        XCTAssertEqual(deltas, ["Hello", " wor", "ld"])

        var accumulator = TextDeltaAccumulator()
        XCTAssertEqual(accumulator.append("Hello"), "Hello")
        XCTAssertNil(accumulator.append("Something else"), "a rewritten snapshot is dropped")
        XCTAssertNil(accumulator.append("Hello"), "a repeated snapshot emits no delta")
        XCTAssertEqual(accumulator.append("Hello wor"), " wor")
    }

    func testCompletedTextMatchesFinalAssistantMessage() async throws {
        let adapter = generator(parts: ["Hello", "Hello wor", "Hello world"])

        let (events, thrown) = await collectEvents(from: adapter.stream(request))

        XCTAssertNil(thrown)
        let deltas = events.compactMap { event -> String? in
            if case .textDelta(let delta) = event { return delta }
            return nil
        }
        guard case .completed(let response)? = events.last else {
            return XCTFail("expected a completed response")
        }
        XCTAssertEqual(response.text, "Hello world")
        XCTAssertEqual(response.text, deltas.joined(), "completed text is exactly the streamed text")
        XCTAssertNotNil(UUID(uuidString: response.callID))
    }

    // MARK: - Native tools

    func testNativeToolArgumentsMapToBoundedReflectionToolRequest() async throws {
        let (stream, continuation) = AsyncThrowingStream<ReflectionStreamEvent, Error>.makeStream()
        let sink = ReflectionToolEventSink(continuation: continuation)
        let findTool = FindReflectionsNativeTool(sink: sink)
        let summaryTool = PracticeSummaryNativeTool(sink: sink)

        let output = try await findTool.call(arguments: FindReflectionsArguments(
            query: String(repeating: "c", count: 300),
            limit: 99
        ))
        _ = try await findTool.call(arguments: FindReflectionsArguments(query: "", limit: 0))
        _ = try await summaryTool.call(arguments: PracticeSummaryArguments(daysBack: 7))
        continuation.finish()

        let (events, _) = await collectEvents(from: stream)
        let requests = events.compactMap { event -> ReflectionToolRequest? in
            if case .toolRequest(let request) = event { return request }
            return nil
        }

        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[0].tool, .findReflections)
        XCTAssertEqual(requests[0].arguments, .findReflections(FindReflectionsQuery(
            query: String(repeating: "c", count: 120),
            limit: 3
        )))
        XCTAssertEqual(requests[1].arguments, .findReflections(FindReflectionsQuery(query: "", limit: 1)))
        XCTAssertEqual(requests[2].tool, .practiceSummary)
        XCTAssertEqual(requests[2].arguments, .practiceSummary(PracticeSummaryQuery(daysBack: 30)))
        for request in requests {
            XCTAssertFalse(request.callID.isEmpty)
        }
        XCTAssertEqual(output, ReflectionToolAcknowledgment.text)
    }

    // MARK: - Context rehydration

    func testTranscriptRehydratesCanonicalMessagesAndToolTraces() {
        let userMessage = ReflectionMessage(role: .user, source: nil, sourceCallID: nil, text: "I feel calmer", createdAt: .now)
        let modelMessage = ReflectionMessage(
            role: .assistant, source: .model, sourceCallID: "call-1", text: "That sounds restorative.", createdAt: .now
        )
        let trace = ReflectionToolTrace(
            callID: "tool-1",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30)),
            result: .practiceSummary(PracticeSummary(sessionCount: 4, totalMinutes: 90, currentStreakDays: 2)),
            sourceNoteIDs: []
        )
        let request = ReflectionGenerationRequest(
            conversationID: UUID(),
            snapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Body Scan",
                category: "Mindfulness",
                completedAt: .now,
                durationSeconds: 600
            ),
            mode: .followUp,
            messages: [userMessage, modelMessage],
            toolTraces: [trace],
            modelFollowUpCount: 1
        )

        let transcript = FoundationModelsReflectionGenerator.transcript(for: request)

        var kinds: [String] = []
        for entry in transcript {
            switch entry {
            case .instructions:
                kinds.append("instructions")
            case .prompt:
                kinds.append("prompt")
            case .response:
                kinds.append("response")
            case .toolCalls(let calls):
                kinds.append("toolCalls")
                XCTAssertEqual(calls.first?.toolName, "practiceSummary")
                XCTAssertEqual(calls.first?.id, "tool-1")
            case .toolOutput(let output):
                kinds.append("toolOutput")
                XCTAssertEqual(output.id, "tool-1")
            @unknown default:
                kinds.append("unknown")
            }
        }
        XCTAssertEqual(kinds, ["instructions", "toolCalls", "toolOutput", "prompt", "response"])
    }

    // MARK: - Error mapping

    func testGenerationErrorMapsRateLimitedToQuotaExceeded() {
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "test")
        XCTAssertEqual(
            FoundationModelsReflectionGenerator.generationError(for: LanguageModelSession.GenerationError.rateLimited(context)),
            .quotaExceeded
        )
        XCTAssertEqual(
            FoundationModelsReflectionGenerator.generationError(for: LanguageModelSession.GenerationError.assetsUnavailable(context)),
            .providerUnavailable
        )
        XCTAssertEqual(
            FoundationModelsReflectionGenerator.generationError(for: CancellationError()),
            .cancelled
        )
    }
}
#endif
