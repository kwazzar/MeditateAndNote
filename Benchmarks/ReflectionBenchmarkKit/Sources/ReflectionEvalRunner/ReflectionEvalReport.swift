//
//  ReflectionEvalReport.swift
//  ReflectionEvalRunner
//
//  Per-run outcomes and the aggregate summary. All math is pure so tests
//  drive it with in-memory runs — no provider, no network. Human rubric
//  fields stay blank unless the project owner fills them in; the runner
//  never auto-scores groundedness/specificity/tone.
//

import Foundation
import ReflectionBenchmarkKit

/// Human 1–3 rubric scores. Nil until the project owner enters them.
public struct ReflectionEvalRubric: Codable, Hashable, Sendable {
    public var groundedness: Int?
    public var specificity: Int?
    public var tone: Int?

    public init(groundedness: Int?, specificity: Int?, tone: Int?) {
        self.groundedness = groundedness
        self.specificity = specificity
        self.tone = tone
    }
}

public struct ReflectionEvalRun: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Hashable, Sendable {
        case cold, warm
    }

    public let caseID: String
    public let repetition: Int
    /// Cold/warm is tracked for AFM only; cloud runs have no model-load phase.
    public let phase: Phase?
    public let passed: Bool
    public let failedAssertions: [String]
    /// Phrases from the case's `forbiddenPersonalFacts` list found in
    /// model-only reply text. Deterministic stand-in for the brief's
    /// "unsupported facts" field — a lexical check, NOT LLM-as-judge; it
    /// cannot catch paraphrased or inferred facts.
    public let unsupportedPersonalFacts: [String]
    public let toolCalls: [String]
    public let expectedToolCalls: [String]
    public let sourceIDsValid: Bool?
    public let cancelledCleanly: Bool?
    public let restoredContext: Bool?
    public let retryIdempotent: Bool?
    public let duplicateSaves: Int
    public let unconfirmedSaves: Int
    public let modelReplies: Int
    public let providerStreamCalls: Int
    public let staticFallbackUsed: Bool
    public let retriedOnce: Bool
    public let ttftMs: Double?
    public let durationMs: Double?
    /// Filled only where the transport reports usage; the proxy app-event
    /// protocol and AFM do not, so these stay nil.
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let costUSD: Double?
    public let rubric: ReflectionEvalRubric?
    public let error: String?

    public init(
        caseID: String,
        repetition: Int,
        phase: Phase?,
        passed: Bool,
        failedAssertions: [String],
        unsupportedPersonalFacts: [String],
        toolCalls: [String],
        expectedToolCalls: [String],
        sourceIDsValid: Bool?,
        cancelledCleanly: Bool?,
        restoredContext: Bool?,
        retryIdempotent: Bool?,
        duplicateSaves: Int,
        unconfirmedSaves: Int,
        modelReplies: Int,
        providerStreamCalls: Int,
        staticFallbackUsed: Bool,
        retriedOnce: Bool,
        ttftMs: Double?,
        durationMs: Double?,
        inputTokens: Int?,
        outputTokens: Int?,
        costUSD: Double?,
        rubric: ReflectionEvalRubric?,
        error: String?
    ) {
        self.caseID = caseID
        self.repetition = repetition
        self.phase = phase
        self.passed = passed
        self.failedAssertions = failedAssertions
        self.unsupportedPersonalFacts = unsupportedPersonalFacts
        self.toolCalls = toolCalls
        self.expectedToolCalls = expectedToolCalls
        self.sourceIDsValid = sourceIDsValid
        self.cancelledCleanly = cancelledCleanly
        self.restoredContext = restoredContext
        self.retryIdempotent = retryIdempotent
        self.duplicateSaves = duplicateSaves
        self.unconfirmedSaves = unconfirmedSaves
        self.modelReplies = modelReplies
        self.providerStreamCalls = providerStreamCalls
        self.staticFallbackUsed = staticFallbackUsed
        self.retriedOnce = retriedOnce
        self.ttftMs = ttftMs
        self.durationMs = durationMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.costUSD = costUSD
        self.rubric = rubric
        self.error = error
    }
}

/// Where and how a suite ran. Mac runs are labeled Mac M4, never iPhone;
/// Simulator runs are diagnostic only.
public struct ReflectionEvalEnvironment: Codable, Hashable, Sendable {
    public enum Platform: String, Codable, Hashable, Sendable {
        case mac, simulator
    }

    public let platform: Platform
    public let provider: String
    public let hostLabel: String?
    /// nil when availability was never checked (non-AFM providers).
    public let afmAvailable: Bool?

    public init(platform: Platform, provider: String, hostLabel: String?, afmAvailable: Bool?) {
        self.platform = platform
        self.provider = provider
        self.hostLabel = hostLabel
        self.afmAvailable = afmAvailable
    }
}

public struct ReflectionEvalLatency: Codable, Hashable, Sendable {
    public let runCount: Int
    public let ttftP50Ms: Double?
    public let ttftP95Ms: Double?
    public let durationP50Ms: Double?
    public let durationP95Ms: Double?
}

public struct ReflectionEvalSummary: Codable, Hashable, Sendable {
    public let provider: String
    public let hostLabel: String
    /// False for Simulator runs and direct-provider diagnostics.
    public let isComparative: Bool
    /// AFM ran without verified availability: nothing is measured, nothing is invented.
    public let notMeasured: Bool
    public let totalRuns: Int
    public let passedRuns: Int
    public let successRate: Double?
    public let toolAccuracy: Double?
    public let cold: ReflectionEvalLatency?
    public let warm: ReflectionEvalLatency?
    public let rubricGroundednessMean: Double?
    public let rubricSpecificityMean: Double?
    public let rubricToneMean: Double?
}

public enum ReflectionEvalReport {
    public static func summary(
        for runs: [ReflectionEvalRun],
        environment: ReflectionEvalEnvironment
    ) -> ReflectionEvalSummary {
        let notMeasured = environment.provider == "afm" && environment.afmAvailable != true
        let hostLabel: String
        switch environment.platform {
        case .mac:
            hostLabel = environment.hostLabel ?? "Mac M4"
        case .simulator:
            hostLabel = "iOS Simulator (diagnostic)"
        }

        let passed = runs.filter(\.passed).count
        let withExpectation = runs.filter { !$0.expectedToolCalls.isEmpty }
        let accurateTools = withExpectation.filter { $0.toolCalls == $0.expectedToolCalls }

        return ReflectionEvalSummary(
            provider: environment.provider,
            hostLabel: hostLabel,
            isComparative: environment.platform == .mac && environment.provider != "direct",
            notMeasured: notMeasured,
            totalRuns: notMeasured ? 0 : runs.count,
            passedRuns: notMeasured ? 0 : passed,
            successRate: reportRate(notMeasured: notMeasured, runs: runs, numerator: passed),
            toolAccuracy: reportRate(notMeasured: notMeasured, runs: withExpectation, numerator: accurateTools.count),
            cold: notMeasured ? nil : latency(runs, phase: .cold),
            warm: notMeasured ? nil : latency(runs, phase: .warm),
            rubricGroundednessMean: rubricMean(runs) { $0.groundedness },
            rubricSpecificityMean: rubricMean(runs) { $0.specificity },
            rubricToneMean: rubricMean(runs) { $0.tone }
        )
    }

    private static func reportRate(notMeasured: Bool, runs: [ReflectionEvalRun], numerator: Int) -> Double? {
        guard !notMeasured, !runs.isEmpty else { return nil }
        return Double(numerator) / Double(runs.count)
    }

    /// Cold and warm never blend: each phase is aggregated separately.
    private static func latency(_ runs: [ReflectionEvalRun], phase: ReflectionEvalRun.Phase) -> ReflectionEvalLatency? {
        let phaseRuns = runs.filter { $0.phase == phase }
        guard !phaseRuns.isEmpty else { return nil }
        let ttfts = phaseRuns.compactMap(\.ttftMs)
        let durations = phaseRuns.compactMap(\.durationMs)
        return ReflectionEvalLatency(
            runCount: max(ttfts.count, durations.count),
            ttftP50Ms: percentile(ttfts, 0.5),
            ttftP95Ms: percentile(ttfts, 0.95),
            durationP50Ms: percentile(durations, 0.5),
            durationP95Ms: percentile(durations, 0.95)
        )
    }

    private static func rubricMean(
        _ runs: [ReflectionEvalRun],
        score: (ReflectionEvalRubric) -> Int?
    ) -> Double? {
        let values = runs.compactMap(\.rubric).compactMap(score)
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    /// Nearest-rank percentile — descriptive only; the sample is 3 per case.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let index = max(0, Int((p * Double(sorted.count)).rounded(.up)) - 1)
        return sorted[min(index, sorted.count - 1)]
    }
}

// MARK: - Report document

public struct ReflectionEvalReportDocument: Codable, Sendable {
    public struct Metadata: Codable, Sendable {
        public let provider: String
        /// "comparative", "diagnostic" (Simulator, direct-provider), or
        /// "not measured" (AFM unavailable — nothing was run).
        public let mode: String
        public let hostLabel: String
        public let chip: String?
        public let osVersion: String?
        public let commit: String?
        public let date: Date
        public let repetitionsPerCase: Int
        public let fixtureSHA256: String?
        public let availability: ReflectionAvailabilityReport?
    }

    public struct CaseResult: Codable, Sendable {
        public let caseID: String
        public let title: String
        public let category: String
        /// True when every repetition passed.
        public let passed: Bool
        public let runs: [ReflectionEvalRun]
    }

    public let metadata: Metadata
    public let cases: [CaseResult]
    public let summary: ReflectionEvalSummary
}
