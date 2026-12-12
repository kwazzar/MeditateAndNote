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
    /// autoclosure is evaluated only in the cloud branch, so the cloud proxy
    /// stays unconstructed when the AFM adapter is selected. Availability is
    /// a defaulted injection point so the opt-in behavior is testable without
    /// Apple Intelligence being enabled.
    static func make(
        cloud: @autoclosure @escaping () -> any ReflectionGenerating,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        availability: any ReflectionAvailabilityReading = SystemReflectionAvailability()
    ) -> any ReflectionGenerating {
        guard environment[benchmarkEnvironmentKey] == "1" else {
            return cloud()
        }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, macOS 26.0, *) else {
            return UnavailableReflectionGenerator()
        }
        return FoundationModelsReflectionGenerator(availability: availability)
        #else
        return UnavailableReflectionGenerator()
        #endif
    }
}
