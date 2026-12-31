//
//  ReflectionAvailability.swift
//  ReflectionBenchmarkKit
//
//  On-device model availability for the benchmark kit: the report a benchmark
//  run logs (OS, chip, context size) and the reading protocol the adapter
//  gates on, so tests and the executable can inject availability instead of
//  depending on Apple Intelligence being enabled.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Facts about the on-device Foundation Models model on this machine.
public struct ReflectionAvailabilityReport: Codable, Hashable, Sendable {
    public let isAvailable: Bool
    public let osVersion: String
    public let chip: String
    /// No model-variant API exists in the current SDK, so this stays nil.
    public let modelVariant: String?
    public let contextSize: Int?

    public init(
        isAvailable: Bool,
        osVersion: String,
        chip: String,
        modelVariant: String?,
        contextSize: Int?
    ) {
        self.isAvailable = isAvailable
        self.osVersion = osVersion
        self.chip = chip
        self.modelVariant = modelVariant
        self.contextSize = contextSize
    }
}

/// Reads whether the on-device model is usable. Injected into the adapter so
/// availability is always testable.
public protocol ReflectionAvailabilityReading: Sendable {
    var isAvailable: Bool { get async }
    func report() async -> ReflectionAvailabilityReport
}

public enum ReflectionAvailability {
    /// The report for this machine, using the real system model.
    public static func describe() async -> ReflectionAvailabilityReport {
        await SystemReflectionAvailability().report()
    }
}

/// The real reading: `SystemLanguageModel.default` availability plus machine
/// facts. `isAvailable` follows the SDK's own verdict (device eligibility,
/// Apple Intelligence enabled, model downloaded).
public struct SystemReflectionAvailability: ReflectionAvailabilityReading {
    public init() {}

    public var isAvailable: Bool {
        get async {
            guard #available(iOS 26.0, macOS 26.0, *) else { return false }
            #if canImport(FoundationModels)
            return SystemLanguageModel.default.isAvailable
            #else
            return false
            #endif
        }
    }

    public func report() async -> ReflectionAvailabilityReport {
        let available = await isAvailable
        var contextSize: Int?
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            // contextSize property added in Xcode 26.6 / iOS 26.0 SDK;
            // guard with additional check so this compiles on Xcode 26.3.
            if #available(iOS 26.0, macOS 26.0, *) {
                // The property exists in the SDK, but may not be available at runtime.
                // Use a mirror to safely access it.
                let model = SystemLanguageModel.default
                let mirror = Mirror(reflecting: model)
                if let child = mirror.children.first(where: { $0.label == "contextSize" }),
                   let value = child.value as? Int {
                    contextSize = value
                }
            }
        }
        #endif
        return ReflectionAvailabilityReport(
            isAvailable: available,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            chip: Self.chipIdentifier(),
            modelVariant: nil,
            contextSize: contextSize
        )
    }

    /// Hardware identifier ("Mac15,6" / "iPhone16,1"); "unknown" when the
    /// sysctls are unavailable.
    private static func chipIdentifier() -> String {
        for key in ["hw.model", "hw.machine"] {
            if let identifier = sysctlString(key) { return identifier }
        }
        return "unknown"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        let bytes = value.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
