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

    /// Yields one snapshot and then never finishes — a stalled model.
    private struct StalledStreamingSession: ReflectionStreamingSession {
        func streamResponse(to prompt: String) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                continuation.yield("partial")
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

    func testGraphemeSplitAcrossSnapshotsKeepsFullText() async throws {
        // 👨‍👩‍👧 is one Character composed of several scalars; AFM may split it
        // across snapshots. A Character-prefix comparison would treat every
        // later snapshot as a rewrite and drop the whole rest of the
        // response, so the accumulator must compare UTF-8 code units.
        let family = "👨‍👩‍👧"
        let full = "Meditating with my family \(family) tonight."
        let split = "Meditating with my family 👨"   // byte-prefix of `full`
        XCTAssertTrue(full.utf8.starts(with: split.utf8), "the first snapshot really is a byte-prefix of the full text")

        let adapter = generator(parts: [split, full])

        let (events, thrown) = await collectEvents(from: adapter.stream(request))

        XCTAssertNil(thrown)
        let deltas = events.compactMap { event -> String? in
            if case .textDelta(let delta) = event { return delta }
            return nil
        }
        XCTAssertEqual(deltas.joined(), full, "the split grapheme's deltas concatenate back to the full text")
        guard case .completed(let response)? = events.last else {
            return XCTFail("expected a completed response")
        }
        XCTAssertEqual(response.text, full, "the completed text is the full response, not just the first snapshot")
    }

    func testStalledResponseFailsTypedAsTimeout() async throws {
        let adapter = FoundationModelsReflectionGenerator(
            availability: StaticAvailability(available: true),
            sessionFactory: { _, _ in StalledStreamingSession() },
            watchdogTimeout: .milliseconds(50)
        )

        let (events, thrown) = await collectEvents(from: adapter.stream(request))

        XCTAssertEqual(thrown as? ReflectionGenerationError, .timeout, "a stalled response fails typed instead of hanging")
        XCTAssertFalse(events.contains { event in
            if case .completed = event { return true }
            return false
        }, "a stalled response never completes")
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
        let findTool = FindReflectionsNativeTool(continuation: continuation)
        let summaryTool = PracticeSummaryNativeTool(continuation: continuation)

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

    func testTranscriptRehydratesCanonicalMessagesAndToolTraces() throws {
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
        let findTrace = ReflectionToolTrace(
            callID: "tool-2",
            tool: .findReflections,
            arguments: .findReflections(FindReflectionsQuery(query: nil, limit: 2)),
            result: .reflections([ReflectionExcerpt(
                noteID: NoteID(),
                title: "Body Scan",
                date: .now,
                text: "Felt the tension leave my shoulders."
            )]),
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
            toolTraces: [trace, findTrace],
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
                if calls.first?.toolName == "practiceSummary" {
                    XCTAssertEqual(calls.first?.id, "tool-1")
                }
            case .toolOutput(let output):
                kinds.append("toolOutput")
                if output.toolName == "practiceSummary" {
                    XCTAssertEqual(output.id, "tool-1")
                }
            @unknown default:
                kinds.append("unknown")
            }
        }
        XCTAssertEqual(kinds, [
            "instructions", "toolCalls", "toolOutput", "toolCalls", "toolOutput", "prompt", "response"
        ])

        // The findReflections trace rehydrates with its nil query mapped to
        // an empty string and the limit preserved.
        let findCall = transcript.compactMap { entry -> Transcript.ToolCall? in
            if case .toolCalls(let calls) = entry, calls.first?.toolName == "findReflections" {
                return calls.first
            }
            return nil
        }.first
        let arguments = try XCTUnwrap(findCall?.arguments, "the findReflections tool call rehydrates")
        XCTAssertEqual(try arguments.value(String.self, forProperty: "query"), "", "nil query maps to an empty string")
        XCTAssertEqual(try arguments.value(Int.self, forProperty: "limit"), 2)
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
