//
//  ReflectionScope.swift
//  MeditateAndNote
//
//  Application wiring for the post-meditation reflection: one conversation
//  store + manager, the read-only history providers for the tools, and the
//  cloud generator behind the endpoint gate. Reacts only to `.noteDeleted`
//  so a deleted note takes its linked saved conversation with it.
//

import Foundation
import MeditateAndNoteCore

struct ReflectionScope: DomainEventRouting {

    let manager: ReflectionManager

    /// The generator the factories hand to every ViewModel: the cloud proxy
    /// when the endpoint is configured, otherwise a typed unavailability —
    /// cloud is the default and no provider is ever silently substituted.
    /// The Apple Foundation Models adapter replaces the cloud proxy only
    /// under the explicit `REFLECTION_ENABLE_AFM_BENCHMARK=1` opt-in.
    let generator: any ReflectionGenerating

    private let notes: any NoteProvidable & NoteManageable
    private let practiceHistory: any PracticeHistoryProvidable
    private let reflectionHistory: any SavedReflectionHistoryProvidable

    private let logger = Logger(subsystem: Config.bundleID, category: "ReflectionScope")

    init(
        notes: any NoteProvidable & NoteManageable,
        store: any ReflectionConversationStore = CoreDataReflectionConversationStore(),
        sessions: CoreDataSessionStore = CoreDataSessionStore(),
        streaks: any StreakActivityStore = CoreDataStreakStore(),
        endpoint: String = Config.reflectionEndpoint,
        tokenProvider: any ReflectionAuthTokenProviding = FirebaseAuthTokenProvider()
    ) {
        manager = ReflectionManager(store: store, notes: notes)
        self.notes = notes
        practiceHistory = CoreDataPracticeHistoryProvider(sessions: sessions, streaks: streaks)
        reflectionHistory = SavedReflectionHistoryProvider(reflections: manager)
        generator = ReflectionGeneratorFactory.make(
            cloud: endpoint.isEmpty
                ? UnavailableReflectionGenerator()
                : CloudReflectionService(endpoint: endpoint, tokenProvider: tokenProvider)
        )
    }

    // MARK: - Event routing

    static func handles(_ event: DomainEvent) -> Bool {
        switch event {
        case .noteDeleted:
            return true
        case .noteCreated, .noteUpdated, .meditationCompleted, .meditationStarted, .aiDraftGenerated, .aiDraftMetric, .noteInsightsUpdated, .subscriptionChanged, .bookImported, .readerOpened, .bookmarkCreated, .streakExtended, .streakBroken:
            return false
        }
    }

    func handle(_ event: DomainEvent) async {
        switch event {
        case .noteDeleted(let noteID):
            // Best-effort: a failed cleanup must not break the event loop.
            // `ReflectionOperationError` carries no IDs or content.
            do {
                try await manager.deleteConversations(forNoteIDs: [noteID])
            } catch {
                logger.error("Reflection cleanup after note deletion failed: \(String(describing: error))")
            }
        default:
            break
        }
    }

    // MARK: - ViewModel factories

    /// A fresh reflection for the meditation that just completed.
    @MainActor
    func makeViewModel(meditation: Meditation, session: MeditationSession) -> ReflectionViewModel {
        ReflectionViewModel(
            meditation: meditation,
            session: session,
            conversationID: nil,
            reflections: manager,
            generator: generator,
            tools: ReflectionToolCoordinator(
                practiceHistory: practiceHistory,
                reflectionHistory: reflectionHistory,
                sessionID: session.id
            ),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: UserDefaultsReflectionConsentStore()
        )
    }

    /// Resuming an existing conversation (Home row): the conversation — and
    /// with it the session excluded from the practice summary — is only
    /// known once the screen loads.
    @MainActor
    func makeViewModel(conversationID: UUID) -> ReflectionViewModel {
        ReflectionViewModel(
            meditation: nil,
            session: nil,
            conversationID: conversationID,
            reflections: manager,
            generator: generator,
            tools: ResumedReflectionTools(
                conversationID: conversationID,
                manager: manager,
                practiceHistory: practiceHistory,
                reflectionHistory: reflectionHistory
            ),
            noteWriter: notes,
            safetyGate: ReflectionSafetyGate(),
            consent: UserDefaultsReflectionConsentStore()
        )
    }
}

/// Tool executor for the resume-by-ID flow: resolves the conversation's
/// meditation session per tool call and delegates to the same coordinator
/// the new-session flow uses. Max two tool calls per response, so the extra
/// fetch is negligible.
private struct ResumedReflectionTools: ReflectionToolExecuting {
    let conversationID: UUID
    let manager: any ReflectionProvidable
    let practiceHistory: any PracticeHistoryProvidable
    let reflectionHistory: any SavedReflectionHistoryProvidable

    func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult {
        // `try?` flattens the optional: nil covers both "not found" and a
        // failed fetch — a fresh, non-existent session then excludes nothing
        // from the summary.
        let fetched = try? await manager.conversation(id: conversationID)
        let sessionID = fetched?.meditationSessionID ?? SessionID()
        return try await ReflectionToolCoordinator(
            practiceHistory: practiceHistory,
            reflectionHistory: reflectionHistory,
            sessionID: sessionID
        ).execute(request)
    }
}

/// Typed unavailability as a generator: without a configured proxy there is
/// no cloud provider, and an opted-in AFM that cannot run has no adapter —
/// either way generation fails typed instead of silently picking another
/// provider. Shared by ReflectionScope and ReflectionGeneratorFactory.
struct UnavailableReflectionGenerator: ReflectionGenerating {
    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReflectionGenerationError.unavailable)
        }
    }
}
