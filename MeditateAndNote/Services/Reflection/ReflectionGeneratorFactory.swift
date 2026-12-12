//
//  ReflectionGeneratorFactory.swift
//  MeditateAndNote
//
//  Provider selection for the reflection generator. Cloud is the default;
//  the Apple Foundation Models adapter is opt-in only via
//  REFLECTION_ENABLE_AFM_BENCHMARK == "1" (debug/benchmark), and an
//  unavailable AFM fails typed — never a silent provider switch.
//

import Foundation
import MeditateAndNoteCore
import ReflectionBenchmarkKit

enum ReflectionGeneratorFactory {
    static let benchmarkEnvironmentKey = "REFLECTION_ENABLE_AFM_BENCHMARK"

    /// Cloud unless the benchmark environment is explicitly set. The
    /// autoclosure keeps the cloud proxy unconstructed when AFM is selected.
    static func make(
        cloud: @autoclosure @escaping () -> any ReflectionGenerating,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> any ReflectionGenerating {
        make(cloud: cloud(), environment: environment, availability: SystemReflectionAvailability())
    }

    /// Availability is an injection point so the opt-in behavior is testable
    /// without Apple Intelligence being enabled.
    static func make(
        cloud: @autoclosure @escaping () -> any ReflectionGenerating,
        environment: [String: String],
        availability: any ReflectionAvailabilityReading
    ) -> any ReflectionGenerating {
        guard environment[benchmarkEnvironmentKey] == "1" else {
            return cloud()
        }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, macOS 26.0, *) else {
            return UnavailableBenchmarkGenerator()
        }
        return FoundationModelsReflectionGenerator(availability: availability)
        #else
        return UnavailableBenchmarkGenerator()
        #endif
    }
}

/// The opt-in benchmark was requested but AFM cannot run (old OS or no
/// FoundationModels module): typed failure instead of cloud fallback.
private struct UnavailableBenchmarkGenerator: ReflectionGenerating {
    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReflectionGenerationError.unavailable)
        }
    }
}
