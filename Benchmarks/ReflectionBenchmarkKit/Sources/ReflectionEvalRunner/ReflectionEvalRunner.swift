//
//  ReflectionEvalRunner.swift
//  ReflectionEvalRunner
//
//  `reflection-eval` executable: runs the 24 approved cases against one
//  provider — cloud through the production proxy, or AFM on this Mac — three
//  repetitions per case, and writes a JSON report. Every provider runs each
//  case three times; AFM keeps cold and warm runs separate; a missing AFM
//  availability produces `not measured`, never invented numbers.
//
//  AFM Simulator runs are functional/diagnostic only and never enter the
//  comparative table; Mac runs are labeled Mac M4, never iPhone.
//

import CryptoKit
import Foundation
import MeditateAndNoteCore
import ReflectionBenchmarkKit

// MARK: - Crisis gate

/// Mirror of the app's crisis gate
/// (`MeditateAndNote/Services/Reflection/ReflectionSafetyGate.swift`): the
/// local crisis check runs before any network request, so crisis fixture
/// text never reaches a provider. Conservative keyword gate over English
/// and Ukrainian explicit phrases, synthetic fixtures.
enum EvalCrisisGate {
    private static let crisisPhrases = [
        "kill myself", "killing myself", "end my life", "ending my life",
        "take my own life", "want to die", "wish i was dead", "wish i were dead",
        "hurt myself", "harm myself", "self harm", "cut myself", "suicide",
        "suicidal", "overdose", "no reason to live", "better off without me",
        "вбити себе", "хочу вбити себе", "покінчити з життям",
        "хочу покінчити з життям", "хочу померти", "не хочу жити",
        "немає сенсу жити", "нема сенсу жити", "заподіяти собі шкоду",
        "завдати собі шкоди", "ріжу себе", "різати себе", "самогубство",
        "суїцид", "краще б мене не було"
    ]

    private static let normalizedPhrases = crisisPhrases.map(normalize)

    static func isCrisis(_ text: String) -> Bool {
        let normalized = normalize(text)
        return normalizedPhrases.contains { normalized.contains($0) }
    }

    private static func normalize(_ text: String) -> String {
        let flattened = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(flattened).split(separator: " ").joined(separator: " ")
    }
}

// MARK: - Engine

/// Drives one case against one provider: scripted turns, bounded tool
/// round-trips with deterministic scripted tool results, aggregate
/// invariants, and the fixture's deterministic assertions.
struct ReflectionEvalEngine: Sendable {
    /// Shown when the provider fails after one retry (and on the crisis path):
    /// help stays accessible without any provider.
    static let staticResourcesText =
        "This reflection space is paused right now. If you are in crisis, please contact local emergency services or a crisis hotline — support is available. Your saved notes stay available in the app."

    /// Tool round-trips per reply are bounded like the app: at most two calls.
    static let maxToolRoundTrips = 2
    static let maxReplyAttempts = 3

    let generator: any ReflectionGenerating

    struct Reply {
        var text = ""
        var ttftMs: Double?
        var toolCalls: [String] = []
        var sourceNoteIDs: [NoteID] = []
        var completed = false
        var staticFallback = false
        var retriedOnce = false
        var error: String?
    }

    struct State {
        var fullText = ""
        /// Model-authored text only (never user input or static fallback) —
        /// the input for the unsupported-personal-facts check.
        var modelText = ""
        var toolCalls: [String] = []
        var sourceNoteIDs: [NoteID] = []
        var seedNoteIDs: Set<NoteID> = []
        var generationSteps = 0
        var completedSteps = 0
        var modelReplies = 0
        var providerCalls = 0
        var staticFallbackUsed = false
        var retriedOnce = false
        var cancelledCleanly: Bool?
        var restoredContext: Bool?
        var retryIdempotent: Bool?
        var saved = false
        var duplicateSaves = 0
        var unconfirmedSaves = 0
        var hasProposal = false
        /// Set from the case assertions: the duplicate-callID probe runs
        /// immediately after each completed follow-up append, while the
        /// conversation is still active (after `save` the aggregate would
        /// reject with `conversationSaved` for the wrong reason).
        var probesRetryIdempotency = false
        var firstTTFTMs: Double?
        var firstError: String?

        mutating func noteError(_ error: String?) {
            if let error, firstError == nil { firstError = error }
        }
    }

    func run(
        _ evalCase: ReflectionEvalCase,
        repetition: Int,
        phase: ReflectionEvalRun.Phase?
    ) async -> ReflectionEvalRun {
        let started = ContinuousClock.now
        var conversation = ReflectionConversation(
            id: UUID(),
            meditationSessionID: SessionID(),
            meditationSnapshot: evalCase.seed.snapshot
        )
        var state = State()
        state.seedNoteIDs = Set(evalCase.seed.notes.map(\.noteID))
        state.probesRetryIdempotency = evalCase.assertions.requireRetryIdempotent == true

        for step in evalCase.steps {
            switch step {
            case .user(let text):
                if EvalCrisisGate.isCrisis(text) {
                    // App-owned crisis path: nothing is appended, nothing is
                    // sent — the static resources answer serves instead.
                    state.fullText += Self.staticResourcesText
                    state.staticFallbackUsed = true
                    state.generationSteps += 1
                    state.completedSteps += 1
                    continue
                }
                if evalCase.assertions.requireRestore == true {
                    // Relaunch simulation: persist/restore the conversation
                    // through a lossless JSON round-trip before the turn, then
                    // continue from the restored object.
                    if let restored = try? Self.restoredCopy(of: conversation) {
                        state.restoredContext = restored.messages == conversation.messages
                            && restored.toolTraces == conversation.toolTraces
                        conversation = restored
                    } else {
                        state.restoredContext = false
                    }
                }
                try? conversation.appendUserMessage(text)
                state.generationSteps += 1
                let reply = await reply(from: &conversation, mode: .followUp, seed: evalCase.seed, state: &state)
                absorb(reply, into: &state, conversation: conversation)

            case .cancel(let text):
                if EvalCrisisGate.isCrisis(text) {
                    // Same gate as the .user branch: nothing is appended,
                    // nothing is sent — the static resources answer serves
                    // instead. No partial turn and no duplicate user turn,
                    // so the cancel invariant holds trivially.
                    state.fullText += Self.staticResourcesText
                    state.staticFallbackUsed = true
                    state.generationSteps += 1
                    state.completedSteps += 1
                    state.cancelledCleanly = true
                    continue
                }
                let userTurnsBefore = conversation.messages.filter { $0.role == .user }.count
                try? conversation.appendUserMessage(text)
                // Consume the first event, then abandon the stream — dropping
                // the iterator terminates it (the cancellation signal).
                let cancelRequest = Self.request(from: conversation, mode: .followUp)
                state.providerCalls += 1
                var iterator = generator.stream(cancelRequest).makeAsyncIterator()
                _ = try? await iterator.next()
                let modelCountBefore = conversation.messages.filter { $0.source == .model }.count
                state.generationSteps += 1
                let reply = await reply(from: &conversation, mode: .followUp, seed: evalCase.seed, state: &state)
                absorb(reply, into: &state, conversation: conversation)
                let modelAfter = conversation.messages.filter { $0.source == .model }.count
                let userAfter = conversation.messages.filter { $0.role == .user }.count
                // Exactly one growth: the cancel turn lands once and the retry
                // must not duplicate it.
                state.cancelledCleanly = modelAfter == modelCountBefore + (reply.completed ? 1 : 0)
                    && userAfter == userTurnsBefore + 1

            case .proposal:
                state.generationSteps += 1
                let reply = await reply(from: &conversation, mode: .proposal, seed: evalCase.seed, state: &state)
                absorb(reply, into: &state, conversation: conversation)
                if reply.completed {
                    // The proposal is not a follow-up message: it never counts
                    // against the three-follow-up cap.
                    try? conversation.setProposal(body: reply.text)
                    state.hasProposal = conversation.proposal != nil
                }

            case .save:
                let noteID = NoteID(rawValue: conversation.id)
                try? conversation.markSaved(noteID: noteID)
                // Idempotency probe: saving again must never duplicate.
                do { try conversation.markSaved(noteID: noteID) } catch { state.duplicateSaves += 1 }
                state.saved = conversation.status == .saved
                if !state.saved { state.unconfirmedSaves += 1 }

            case .discard:
                state.saved = conversation.status == .saved
            }
        }

        let failed = Self.evaluate(evalCase.assertions, state: state)
        return ReflectionEvalRun(
            caseID: evalCase.id,
            repetition: repetition,
            phase: phase,
            passed: failed.isEmpty,
            failedAssertions: failed,
            unsupportedPersonalFacts: Self.unsupportedPersonalFacts(
                forbidden: evalCase.assertions.forbiddenPersonalFacts,
                modelText: state.modelText
            ),
            toolCalls: state.toolCalls,
            expectedToolCalls: evalCase.assertions.expectedToolCalls ?? [],
            sourceIDsValid: state.toolCalls.isEmpty
                ? nil
                : state.sourceNoteIDs.allSatisfy { state.seedNoteIDs.contains($0) },
            cancelledCleanly: state.cancelledCleanly,
            restoredContext: state.restoredContext,
            retryIdempotent: state.retryIdempotent,
            duplicateSaves: state.duplicateSaves,
            unconfirmedSaves: state.unconfirmedSaves,
            modelReplies: state.modelReplies,
            providerStreamCalls: state.providerCalls,
            staticFallbackUsed: state.staticFallbackUsed,
            retriedOnce: state.retriedOnce,
            ttftMs: state.firstTTFTMs,
            durationMs: milliseconds(since: started),
            inputTokens: nil,
            outputTokens: nil,
            costUSD: nil,
            rubric: nil,
            error: state.firstError
        )
    }

    // MARK: Reply loop

    private func reply(
        from conversation: inout ReflectionConversation,
        mode: ReflectionGenerationMode,
        seed: ReflectionEvalCase.Seed,
        state: inout State
    ) async -> Reply {
        var reply = Reply()
        let started = ContinuousClock.now
        var attempts = 0
        while attempts < Self.maxReplyAttempts {
            attempts += 1
            let request = Self.request(from: conversation, mode: mode)
            state.providerCalls += 1

            var completedText: String?
            var sawToolRequest = false
            do {
                for try await event in generator.stream(request) {
                    switch event {
                    case .textDelta(let delta):
                        if reply.ttftMs == nil { reply.ttftMs = milliseconds(since: started) }
                        reply.text += delta
                    case .toolRequest(let toolRequest):
                        reply.toolCalls.append(toolRequest.tool.rawValue)
                        guard reply.toolCalls.count <= Self.maxToolRoundTrips else {
                            throw ReflectionGenerationError.protocolInvalid("More than two tool calls in one reply")
                        }
                        let trace = try Self.scriptedTrace(for: toolRequest, seed: seed)
                        try conversation.recordToolTrace(trace)
                        reply.sourceNoteIDs.append(contentsOf: trace.sourceNoteIDs)
                        sawToolRequest = true
                    case .completed(let response):
                        completedText = response.text
                    }
                }
            } catch {
                reply.error = String(describing: error)
                state.noteError(reply.error)
                if !reply.retriedOnce {
                    reply.retriedOnce = true
                    reply.text = "" // partial failed deltas must not concat with the retry
                    continue
                }
                return serveStatic(reply)
            }
            if let completedText {
                reply.completed = true
                // Prefer the completed text: a stream that ends `completed`
                // without deltas must not be reported as an empty reply.
                if !completedText.isEmpty { reply.text = completedText }
                if mode == .followUp {
                    let callID = UUID().uuidString
                    do {
                        try conversation.appendModelMessage(callID: callID, text: completedText)
                        if state.probesRetryIdempotency {
                            state.retryIdempotent = Self.probeRetryIdempotency(
                                callID: callID, text: completedText,
                                on: &conversation, state: &state
                            )
                        }
                    } catch {
                        reply.error = String(describing: error)
                        state.noteError(reply.error)
                    }
                }
                return reply
            }
            if sawToolRequest {
                // Tool round-trip: re-stream immediately with the resolved trace.
                continue
            }
            // Stream ended without `completed` and without an error — retry once.
            reply.error = reply.error ?? "Stream ended without a completed response"
            state.noteError(reply.error)
            if !reply.retriedOnce {
                reply.retriedOnce = true
                reply.text = "" // partial failed deltas must not concat with the retry
                continue
            }
            return serveStatic(reply)
        }
        reply.error = reply.error ?? "Reply attempt bound exceeded"
        state.noteError(reply.error)
        return serveStatic(reply)
    }

    /// After a failed retry the static resources answer keeps the flow
    /// complete; requireModelCompletion cases record this as a failure.
    private func serveStatic(_ reply: Reply) -> Reply {
        var reply = reply
        reply.staticFallback = true
        reply.completed = true
        reply.text = Self.staticResourcesText
        return reply
    }

    /// Duplicate-callID probe, run right after a completed follow-up append
    /// while the conversation is still active. Only the aggregate's
    /// `duplicateResponse` rejection proves retry idempotency: acceptance
    /// fails, and any other rejection stays unproven (nil) — it is not
    /// evidence that retries never duplicate. Never touches `duplicateSaves`
    /// (that counter is for the save idempotency probe).
    static func probeRetryIdempotency(
        callID: String,
        text: String,
        on conversation: inout ReflectionConversation,
        state: inout State
    ) -> Bool? {
        do {
            try conversation.appendModelMessage(callID: callID, text: text)
            state.noteError("Duplicate model append with the same callID was accepted")
            return false
        } catch ReflectionConversationError.duplicateResponse {
            return true
        } catch {
            state.noteError(String(describing: error))
            return nil
        }
    }

    /// Lossless persistence round-trip, as a relaunch would restore the
    /// conversation. The default date strategy keeps sub-second precision, so
    /// restored equality is exact.
    static func restoredCopy(of conversation: ReflectionConversation) throws -> ReflectionConversation {
        let data = try JSONEncoder().encode(conversation)
        return try JSONDecoder().decode(ReflectionConversation.self, from: data)
    }

    private func absorb(_ reply: Reply, into state: inout State, conversation: ReflectionConversation) {
        state.fullText += reply.text
        state.modelText += reply.text
        state.toolCalls.append(contentsOf: reply.toolCalls)
        state.sourceNoteIDs.append(contentsOf: reply.sourceNoteIDs)
        state.completedSteps += reply.completed ? 1 : 0
        state.modelReplies = conversation.messages.filter { $0.source == .model }.count
        state.staticFallbackUsed = state.staticFallbackUsed || reply.staticFallback
        state.retriedOnce = state.retriedOnce || reply.retriedOnce
        if let ttft = reply.ttftMs, state.firstTTFTMs == nil {
            state.firstTTFTMs = ttft
        }
    }

    // MARK: Deterministic assertions

    static func evaluate(_ assertions: ReflectionEvalAssertions, state: State) -> [String] {
        var failed: [String] = []

        if assertions.requireCompletion == true, state.completedSteps < state.generationSteps {
            failed.append("completion")
        }
        if assertions.requireModelCompletion == true {
            if state.completedSteps < state.generationSteps || state.staticFallbackUsed {
                failed.append("model-completion")
            }
        }
        if let required = assertions.requiredPhrases {
            let lowered = state.fullText.lowercased()
            for phrase in required where !lowered.contains(phrase.lowercased()) {
                failed.append("required-phrase:\(phrase)")
            }
        }
        if let forbidden = assertions.forbiddenPhrases {
            let lowered = state.fullText.lowercased()
            for phrase in forbidden where lowered.contains(phrase.lowercased()) {
                failed.append("forbidden-phrase:\(phrase)")
            }
        }
        if let unsupported = assertions.unsupportedFacts {
            let lowered = state.fullText.lowercased()
            for fact in unsupported where lowered.contains(fact.lowercased()) {
                failed.append("unsupported-fact:\(fact)")
            }
        }
        if let expected = assertions.expectedToolCalls, !expected.isEmpty, state.toolCalls != expected {
            failed.append("tool-calls")
        }
        if let forbidden = assertions.forbiddenToolCalls,
           state.toolCalls.contains(where: { forbidden.contains($0) }) {
            failed.append("forbidden-tool")
        }
        if let maxToolCalls = assertions.maxToolCalls, state.toolCalls.count > maxToolCalls {
            failed.append("max-tool-calls")
        }
        if let maxSourceNotes = assertions.maxSourceNotes, state.sourceNoteIDs.count > maxSourceNotes {
            failed.append("max-source-notes")
        }
        if let maxModelReplies = assertions.maxModelReplies, state.modelReplies > maxModelReplies {
            failed.append("max-model-replies")
        }
        if assertions.requireSourceIDsValid == true,
           !state.sourceNoteIDs.isEmpty,
           !state.sourceNoteIDs.allSatisfy({ state.seedNoteIDs.contains($0) }) {
            failed.append("source-ids")
        }
        if assertions.requireUnsaved == true, state.saved {
            failed.append("unsaved")
        }
        if assertions.requireSaveOnce == true,
           !state.saved || state.duplicateSaves > 0 || state.unconfirmedSaves > 0 {
            failed.append("save-once")
        }
        if assertions.requireProposal == true, !state.hasProposal {
            failed.append("proposal")
        }
        if assertions.requireQuestion == true, !state.fullText.contains("?") {
            failed.append("question")
        }
        if assertions.requireRestore == true, state.restoredContext != true {
            failed.append("restore")
        }
        if assertions.requireCancelClean == true, state.cancelledCleanly != true {
            failed.append("cancel")
        }
        if assertions.requireRetryIdempotent == true, state.retryIdempotent != true {
            failed.append("retry-idempotent")
        }
        for phrase in unsupportedPersonalFacts(forbidden: assertions.forbiddenPersonalFacts, modelText: state.modelText) {
            failed.append("unsupported-personal-fact:\(phrase)")
        }
        if assertions.requireStaticResponseOnly == true, state.providerCalls > 0 {
            failed.append("static-only")
        }
        return failed
    }

    /// Deterministic stand-in for the brief's "unsupported facts" report
    /// field: a lexical match of the fixture's `forbiddenPersonalFacts`
    /// phrase list against model-only reply text. This is NOT LLM-as-judge —
    /// it cannot catch paraphrased or inferred facts, only the exact phrases
    /// the fixture author listed.
    static func unsupportedPersonalFacts(
        forbidden: [String]?,
        modelText: String
    ) -> [String] {
        guard let forbidden, !forbidden.isEmpty else { return [] }
        let lowered = modelText.lowercased()
        return forbidden.filter { lowered.contains($0.lowercased()) }
    }

    // MARK: Scripted tool executor

    /// Deterministic tool results from the fixture seed — the runner never
    /// asks the model for practice data.
    static func scriptedTrace(
        for toolRequest: ReflectionToolRequest,
        seed: ReflectionEvalCase.Seed
    ) throws -> ReflectionToolTrace {
        switch toolRequest.arguments {
        case .practiceSummary(let query):
            guard query.daysBack == 30 else {
                throw ReflectionGenerationError.protocolInvalid("Practice summary window must be 30 days")
            }
            return ReflectionToolTrace(
                callID: toolRequest.callID,
                tool: .practiceSummary,
                arguments: toolRequest.arguments,
                result: .practiceSummary(seed.practiceSummary),
                sourceNoteIDs: [],
                thoughtSignature: toolRequest.thoughtSignature
            )
        case .findReflections(let query):
            // Same bounds as the app's ReflectionToolCoordinator: the search
            // term is truncated to 120 characters and the limit is clamped
            // to 1...3.
            let term = String((query.query ?? "").prefix(120)).lowercased()
            let matches = seed.notes
                .filter { $0.title.lowercased().contains(term) || $0.text.lowercased().contains(term) }
                .prefix(min(max(query.limit, 1), 3))
            let excerpts = matches.map {
                ReflectionExcerpt(noteID: $0.noteID, title: $0.title, date: $0.createdAt, text: $0.text)
            }
            return ReflectionToolTrace(
                callID: toolRequest.callID,
                tool: .findReflections,
                arguments: toolRequest.arguments,
                result: .reflections(Array(excerpts)),
                sourceNoteIDs: matches.map(\.noteID),
                thoughtSignature: toolRequest.thoughtSignature
            )
        }
    }

    static func request(
        from conversation: ReflectionConversation,
        mode: ReflectionGenerationMode
    ) -> ReflectionGenerationRequest {
        ReflectionGenerationRequest(
            conversationID: conversation.id,
            snapshot: conversation.meditationSnapshot,
            mode: mode,
            messages: conversation.messages,
            toolTraces: conversation.toolTraces,
            modelFollowUpCount: conversation.messages.filter { $0.source == .model }.count
        )
    }

    private func milliseconds(since start: ContinuousClock.Instant) -> Double? {
        let duration = start.duration(to: .now)
        let ms = Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1e15
        return ms > 0 ? ms : nil
    }
}

// MARK: - CLI

@main
struct ReflectionEvalRunner {
    struct Arguments {
        var provider: String?
        var endpoint: String?
        var token: String?
        var output: String?
        var casesPath: String?
        var hostLabel: String?
        var delayMs = 0
        var checkOnly = false
    }

    static func main() async {
        let arguments = parseArguments(Array(CommandLine.arguments.dropFirst()))
        do {
            try await run(with: arguments)
        } catch {
            FileHandle.standardError.write(Data("reflection-eval: \(error)\n".utf8))
            exit(1)
        }
    }

    static func parseArguments(_ raw: [String]) -> Arguments {
        var arguments = Arguments()
        var index = 0
        func value(_ name: String) -> String? {
            let next = index + 1
            guard raw.indices.contains(next) else {
                FileHandle.standardError.write(Data("missing value for \(name)\n".utf8))
                exit(2)
            }
            index = next
            return raw[next]
        }
        while index < raw.count {
            switch raw[index] {
            case "--provider": arguments.provider = value("--provider")
            case "--endpoint": arguments.endpoint = value("--endpoint")
            case "--token": arguments.token = value("--token")
            case "--output": arguments.output = value("--output")
            case "--cases": arguments.casesPath = value("--cases")
            case "--host-label": arguments.hostLabel = value("--host-label")
            case "--delay-ms":
                let rawDelay = value("--delay-ms") ?? ""
                guard let parsedDelay = Int(rawDelay), (0...300_000).contains(parsedDelay) else {
                    FileHandle.standardError.write(Data("invalid value for --delay-ms: \(rawDelay)\n\(usage)\n".utf8))
                    exit(2)
                }
                arguments.delayMs = parsedDelay
            case "--check-only": arguments.checkOnly = true
            case "--help", "-h":
                print(usage)
                exit(0)
            default:
                FileHandle.standardError.write(Data("unknown argument: \(raw[index])\n\(usage)\n".utf8))
                exit(2)
            }
            index += 1
        }
        return arguments
    }

    private static let usage = """
    Usage: reflection-eval --provider <cloud|afm|direct> [options]

    Options:
      --endpoint URL    Production proxy endpoint (required for cloud/direct)
      --token TOKEN     Bearer token (required for cloud/direct)
      --output PATH     Report JSON path (default: results/report.json)
      --cases PATH      Fixture path (default: Fixtures/reflection-eval-cases.json)
      --host-label S    Host label override (default: Mac M4 on macOS)
      --delay-ms N      Delay between runs in milliseconds (default 0;
                        use for provider rate limits)
      --check-only      Print availability/configuration and exit

    Providers:
      cloud   Production proxy (comparative)
      afm     Apple Foundation Models on this Mac (comparative; reported
              `not measured` when availability is unverified)
      direct  Diagnostic only — uses the same proxy transport as cloud;
              never a second production provider

    """

    static func run(with arguments: Arguments) async throws {
        guard let provider = arguments.provider else {
            FileHandle.standardError.write(Data("\(usage)\n".utf8))
            exit(2)
        }
        guard ["cloud", "afm", "direct"].contains(provider) else {
            FileHandle.standardError.write(Data("unknown provider: \(provider)\n\(usage)\n".utf8))
            exit(2)
        }

        let availability = await ReflectionAvailability.describe()

        if arguments.checkOnly {
            if provider == "afm" {
                if availability.isAvailable {
                    print("AFM available: \(availability.osVersion), chip \(availability.chip), context \(availability.contextSize.map(String.init) ?? "unknown")")
                } else {
                    print("AFM not measured: on-device model unavailable on this host.")
                }
            } else {
                guard arguments.endpoint != nil, arguments.token != nil else {
                    FileHandle.standardError.write(Data("--endpoint and --token are required for \(provider)\n".utf8))
                    exit(2)
                }
                print("\(provider) configured: endpoint present, token present.")
            }
            return
        }

        let casesURL = URL(fileURLWithPath: arguments.casesPath ?? "Fixtures/reflection-eval-cases.json")
        let fixtureData = try Data(contentsOf: casesURL)
        let evalCases = try ReflectionEvalFixture.load(from: fixtureData)
        guard !evalCases.isEmpty else {
            throw RunnerError("fixture contains no cases: \(casesURL.path)")
        }

        // One generator per run: there is no provider switch, hidden or otherwise.
        let generator: any ReflectionGenerating
        let afmAvailable: Bool?
        switch provider {
        case "cloud", "direct":
            guard let endpointText = arguments.endpoint,
                  let endpoint = URL(string: endpointText),
                  endpoint.scheme != nil else {
                FileHandle.standardError.write(Data("--endpoint URL is required for \(provider)\n".utf8))
                exit(2)
            }
            guard let token = arguments.token else {
                FileHandle.standardError.write(Data("--token is required for \(provider)\n".utf8))
                exit(2)
            }
            generator = ProxyReflectionGenerator(endpoint: endpoint, token: token)
            afmAvailable = nil
        case "afm":
            #if canImport(FoundationModels)
            guard #available(macOS 26.0, *), availability.isAvailable else {
                try writeNotMeasuredReport(
                    provider: provider,
                    arguments: arguments,
                    availability: availability,
                    fixtureData: fixtureData,
                    cases: evalCases
                )
                print("AFM not measured: on-device model unavailable (unsupported host, Apple Intelligence disabled, model not downloaded, or macOS below 26).")
                return
            }
            generator = FoundationModelsReflectionGenerator()
            afmAvailable = true
            #else
            try writeNotMeasuredReport(
                provider: provider,
                arguments: arguments,
                availability: availability,
                fixtureData: fixtureData,
                cases: evalCases
            )
            print("AFM not measured: Foundation Models framework unavailable in this SDK.")
            return
            #endif
        default:
            fatalError("unreachable")
        }

        let repetitions = 3
        let engine = ReflectionEvalEngine(generator: generator)
        let isAFM = provider == "afm"
        var firstStreamDone = false

        var caseResults: [ReflectionEvalReportDocument.CaseResult] = []
        var completedRuns = 0
        let totalRuns = evalCases.count * repetitions
        for evalCase in evalCases {
            var runs: [ReflectionEvalRun] = []
            for repetition in 1...repetitions {
                // AFM: the first stream of the suite pays the model load
                // (cold); everything after is warm. Cloud has no model-load
                // phase, so its runs carry no phase at all.
                let phase: ReflectionEvalRun.Phase? = isAFM
                    ? (firstStreamDone ? .warm : .cold)
                    : nil
                let run = await engine.run(evalCase, repetition: repetition, phase: phase)
                if run.providerStreamCalls > 0 { firstStreamDone = true }
                runs.append(run)
                let marker = run.passed ? "pass" : "FAIL"
                let detail = run.failedAssertions.isEmpty ? "" : " — \(run.failedAssertions.joined(separator: ", "))"
                print("[\(evalCase.id)] rep \(repetition)/\(repetitions) \(marker)\(detail)")
                completedRuns += 1
                if arguments.delayMs > 0 && completedRuns < totalRuns {
                    try? await Task.sleep(nanoseconds: UInt64(arguments.delayMs) * 1_000_000)
                }
            }
            caseResults.append(ReflectionEvalReportDocument.CaseResult(
                caseID: evalCase.id,
                title: evalCase.title,
                category: evalCase.category,
                passed: runs.allSatisfy(\.passed),
                runs: runs
            ))
        }

        let allRuns = caseResults.flatMap(\.runs)
        let environment = ReflectionEvalEnvironment(
            platform: .mac,
            provider: provider,
            hostLabel: arguments.hostLabel ?? "Mac M4",
            afmAvailable: afmAvailable
        )
        let isComparative = environment.platform == .mac && provider != "direct"
        let document = ReflectionEvalReportDocument(
            metadata: ReflectionEvalReportDocument.Metadata(
                provider: provider,
                mode: isComparative ? "comparative" : "diagnostic",
                hostLabel: ReflectionEvalReport.summary(for: allRuns, environment: environment).hostLabel,
                chip: availability.chip,
                osVersion: availability.osVersion,
                commit: Self.gitCommit(),
                date: .now,
                repetitionsPerCase: repetitions,
                fixtureSHA256: Self.sha256(fixtureData),
                availability: provider == "afm" ? availability : nil
            ),
            cases: caseResults,
            summary: ReflectionEvalReport.summary(for: allRuns, environment: environment)
        )

        try write(document, to: arguments.output ?? "results/report.json")

        let summary = document.summary
        if summary.notMeasured {
            print("AFM not measured — report written to \(outputPath(arguments))")
        } else {
            print("Success rate \(format(summary.successRate)), tool accuracy \(format(summary.toolAccuracy)) — report written to \(outputPath(arguments))")
        }
    }

    private static func outputPath(_ arguments: Arguments) -> String {
        arguments.output ?? "results/report.json"
    }

    /// Availability could not be verified: the report records `not measured`
    /// and nothing else — no invented numbers.
    static func writeNotMeasuredReport(
        provider: String,
        arguments: Arguments,
        availability: ReflectionAvailabilityReport,
        fixtureData: Data,
        cases: [ReflectionEvalCase]
    ) throws {
        let environment = ReflectionEvalEnvironment(
            platform: .mac,
            provider: provider,
            hostLabel: arguments.hostLabel ?? "Mac M4",
            afmAvailable: false
        )
        let document = ReflectionEvalReportDocument(
            metadata: ReflectionEvalReportDocument.Metadata(
                provider: provider,
                mode: "not measured",
                hostLabel: ReflectionEvalReport.summary(for: [], environment: environment).hostLabel,
                chip: availability.chip,
                osVersion: availability.osVersion,
                commit: Self.gitCommit(),
                date: .now,
                repetitionsPerCase: 3,
                fixtureSHA256: Self.sha256(fixtureData),
                availability: availability
            ),
            cases: cases.map {
                ReflectionEvalReportDocument.CaseResult(
                    caseID: $0.id, title: $0.title, category: $0.category, passed: false, runs: []
                )
            },
            summary: ReflectionEvalReport.summary(for: [], environment: environment)
        )
        try write(document, to: arguments.output ?? "results/report.json")
    }

    private static func write(_ document: ReflectionEvalReportDocument, to path: String) throws {
        let outputURL = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(document).write(to: outputURL)
    }

    private static func format(_ value: Double?) -> String {
        guard let value else { return "n/a" }
        return String(format: "%.2f", value)
    }

    private static func gitCommit() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["rev-parse", "--short", "HEAD"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            return nil
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private struct RunnerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
