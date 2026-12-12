//
//  ReflectionGeneratorFactoryTests.swift
//  MeditateAndNoteTests
//
//  Locks the provider-selection contract: cloud is the default, the Apple
//  Foundation Models adapter is opt-in only via
//  REFLECTION_ENABLE_AFM_BENCHMARK == "1", and an unavailable AFM fails typed
//  — never a silent provider switch. Availability is injected, so no test
//  depends on Apple Intelligence being enabled; the cloud stub announces
//  itself with a marker delta and is identifiable as a type, so the tests can
//  tell the selected generator apart from the cloud proxy.
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore
import ReflectionBenchmarkKit

final class ReflectionGeneratorFactoryTests: XCTestCase {

    private static let environmentKey = "REFLECTION_ENABLE_AFM_BENCHMARK"

    private final class CloudStub: ReflectionGenerating {
        static let marker = "cloud-stub"

        func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.textDelta(Self.marker))
                continuation.finish()
            }
        }
    }

    private struct UnavailableAvailability: ReflectionAvailabilityReading {
        var isAvailable: Bool { false }
        func report() async -> ReflectionAvailabilityReport {
            ReflectionAvailabilityReport(
                isAvailable: false,
                osVersion: "test",
                chip: "test",
                modelVariant: nil,
                contextSize: nil
            )
        }
    }

    private func makeRequest() -> ReflectionGenerationRequest {
        ReflectionGenerationRequest(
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
    }

    private func collectEvents(
        from generator: any ReflectionGenerating
    ) async -> (events: [ReflectionStreamEvent], thrown: (any Error)?) {
        var events: [ReflectionStreamEvent] = []
        var thrown: (any Error)?
        do {
            for try await event in generator.stream(makeRequest()) { events.append(event) }
        } catch {
            thrown = error
        }
        return (events, thrown)
    }

    private func assertCloud(
        _ generator: any ReflectionGenerating,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let (events, thrown) = await collectEvents(from: generator)
        XCTAssertNil(thrown, file: file, line: line)
        guard case .textDelta(let delta)? = events.first else {
            return XCTFail("expected the cloud stub marker event", file: file, line: line)
        }
        XCTAssertEqual(delta, CloudStub.marker, file: file, line: line)
    }

    // MARK: - Cloud default

    func testCloudIsDefaultWithoutBenchmarkEnvironment() async {
        let unavailable = UnavailableAvailability()
        // Cloud is returned even when the on-device model is unavailable:
        // only the explicit environment opts into AFM.
        await assertCloud(ReflectionGeneratorFactory.make(
            cloud: CloudStub(), environment: [:], availability: unavailable
        ))
        await assertCloud(ReflectionGeneratorFactory.make(
            cloud: CloudStub(), environment: ["UNRELATED": "1"], availability: unavailable
        ))
        await assertCloud(ReflectionGeneratorFactory.make(
            cloud: CloudStub(), environment: [Self.environmentKey: "0"], availability: unavailable
        ))
        await assertCloud(ReflectionGeneratorFactory.make(
            cloud: CloudStub(), environment: [Self.environmentKey: "true"], availability: unavailable
        ))
    }

    func testAFMRequiresExplicitBenchmarkEnvironment() async {
        let selected = ReflectionGeneratorFactory.make(
            cloud: CloudStub(),
            environment: [Self.environmentKey: "1"],
            availability: UnavailableAvailability()
        )

        // The cloud stub is identifiable as a type, so the selection itself —
        // not just its stream behavior — proves the AFM path was chosen, even
        // with AFM unavailable.
        XCTAssertFalse(
            selected is CloudStub,
            "the explicit opt-in selects the AFM path, never the identifiable cloud stub"
        )

        let (events, thrown) = await collectEvents(from: selected)

        XCTAssertEqual(thrown as? ReflectionGenerationError, .unavailable, "the opted-in AFM path fails typed when unavailable")
        XCTAssertTrue(events.isEmpty, "an unavailable AFM adapter yields no events — never the cloud stub marker")
    }

    func testCloudStaysUnconstructedWhenAFMIsSelected() {
        final class ConstructionProbe { var built = false }
        let probe = ConstructionProbe()

        let selected = ReflectionGeneratorFactory.make(
            cloud: { probe.built = true; return CloudStub() }(),
            environment: [Self.environmentKey: "1"],
            availability: UnavailableAvailability()
        )

        XCTAssertFalse(selected is CloudStub)
        XCTAssertFalse(probe.built, "the cloud autoclosure is evaluated only when cloud is actually selected")
    }

    func testUnavailableAFMDoesNotFallBackSilentlyToCloud() async {
        let (events, thrown) = await collectEvents(from: ReflectionGeneratorFactory.make(
            cloud: CloudStub(),
            environment: [Self.environmentKey: "1"],
            availability: UnavailableAvailability()
        ))

        XCTAssertEqual(thrown as? ReflectionGenerationError, .unavailable)
        // Zero events means the cloud proxy (whose stream always yields the
        // marker) was never silently substituted.
        XCTAssertTrue(events.isEmpty, "the opt-in generator is never silently replaced by the cloud proxy")
    }
}
