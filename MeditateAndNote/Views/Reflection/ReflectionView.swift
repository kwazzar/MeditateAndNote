//
//  ReflectionView.swift
//  MeditateAndNote
//
//  The post-meditation reflection screen: one guided conversation with a
//  streamed assistant, an editable note proposal, and an always-visible
//  Support affordance. Not a chat tab.
//

import SwiftUI
import MeditateAndNoteCore

struct ReflectionView: View {
    @State var viewModel: ReflectionViewModel
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.dismiss) private var dismiss

    @State private var isEditingProposal = false
    @State private var showsCrisisSupport = false
    @State private var showsDiscardConfirmation = false
    @State private var saveErrorMessage: String?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(themeManager.current.mainBackground.ignoresSafeArea())
            .navigationTitle("Reflection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        viewModel.cancel()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .foregroundStyle(themeManager.current.textSecondary)
                    }
                    .accessibilityLabel("Back")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ReflectionSupportButton()
                }
            }
            .task { await viewModel.load() }
            .fullScreenCover(isPresented: $showsCrisisSupport) {
                CrisisSupportView()
                    .environment(themeManager)
            }
            .onChange(of: viewModel.phase) { _, newPhase in
                showsCrisisSupport = (newPhase == .crisis)
            }
            .onChange(of: showsCrisisSupport) { _, shown in
                if !shown, viewModel.phase == .crisis {
                    viewModel.dismissCrisis()
                }
            }
            .alert("Cloud processing", isPresented: consentBinding) {
                Button("Continue") {
                    Task { await viewModel.acknowledgeConsentAndContinue() }
                }
                Button("Not now", role: .cancel) {
                    viewModel.declineConsent()
                }
            } message: {
                Text("Reflection drafts are processed in the cloud to generate responses. Only the reflection conversation and this meditation's snapshot are sent — never your notes.")
            }
            .alert("Couldn't save", isPresented: saveErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "The reflection couldn't be saved. Try again.")
            }
            .alert("Discard this reflection?", isPresented: $showsDiscardConfirmation) {
                Button("Discard", role: .destructive) {
                    Task { await discardConversation() }
                }
                Button("Keep reflection", role: .cancel) {}
            } message: {
                Text("This deletes the whole conversation. This can't be undone.")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .conversation(let conversation):
            conversationContent(conversation)
        case .conflictingActive(let existing):
            conflictingContent(existing)
        case .crisis:
            // The full-screen support cover is presented on top.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failure(let error):
            failureContent(error)
        }
    }

    // MARK: - Conversation

    private func conversationContent(_ conversation: ReflectionConversation) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(conversation.messages, id: \.id) { message in
                        messageBubble(message)
                    }
                    if viewModel.isGenerating {
                        streamingBubble
                    }
                    if let proposal = conversation.proposal {
                        proposalArea(proposal, conversation: conversation)
                    } else if showsProposalRequest(conversation) {
                        requestProposalButton
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Once a note draft exists the conversation is concluded: the
            // proposal area (Edit / Save / Discard) takes over.
            if conversation.status == .active, conversation.proposal == nil {
                composer
            }
        }
    }

    private func messageBubble(_ message: ReflectionMessage) -> some View {
        HStack {
            if message.role == .user { Spacer(minLength: 48) }
            Text(message.text)
                .font(.body)
                .foregroundStyle(message.role == .user
                    ? themeManager.current.buttonText
                    : themeManager.current.textPrimary)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(message.role == .user
                            ? themeManager.current.accentButton
                            : themeManager.current.toolbarBackground)
                )
            if message.role == .assistant { Spacer(minLength: 48) }
        }
    }

    private var streamingBubble: some View {
        HStack {
            Text(viewModel.streamingText.isEmpty ? "…" : viewModel.streamingText)
                .font(.body)
                .foregroundStyle(themeManager.current.textSecondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(themeManager.current.toolbarBackground)
                )
            Spacer(minLength: 48)
        }
    }

    private func showsProposalRequest(_ conversation: ReflectionConversation) -> Bool {
        !viewModel.isGenerating
            && conversation.messages.lazy.filter { $0.source == .model }.count >= ReflectionConversation.maxModelFollowUps
    }

    private var requestProposalButton: some View {
        Button {
            Task { await viewModel.requestProposal() }
        } label: {
            Label("Draft a note from this reflection", systemImage: "square.and.pencil")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(themeManager.current.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(themeManager.current.toolbarBackground)
                )
        }
    }

    private func proposalArea(_ proposal: NoteProposal, conversation: ReflectionConversation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Note draft", systemImage: "square.and.pencil")
                .font(.headline)
                .foregroundStyle(themeManager.current.textPrimary)

            if conversation.status == .saved {
                Label("Saved to your notes", systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(themeManager.current.streakSuccess)
            } else {
                TextField("Note draft", text: proposalBodyBinding, axis: .vertical)
                    .lineLimit(4...10)
                    .font(.body)
                    .foregroundStyle(themeManager.current.textPrimary)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(themeManager.current.editorBackground)
                    )
                    .disabled(!isEditingProposal)

                HStack(spacing: 12) {
                    Button(isEditingProposal ? "Done" : "Edit") {
                        isEditingProposal.toggle()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(themeManager.current.textSecondary)

                    Spacer()

                    Button("Discard") {
                        showsDiscardConfirmation = true
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(themeManager.current.danger)

                    Button("Save reflection") {
                        isEditingProposal = false
                        Task { await saveProposal() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(themeManager.current.buttonText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(themeManager.current.accentButton)
                    )
                    .disabled(viewModel.isSaving)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
        )
    }

    private var proposalBodyBinding: Binding<String> {
        Binding(
            get: { viewModel.proposalBody },
            set: { viewModel.proposalBody = $0 }
        )
    }

    private func saveProposal() async {
        do {
            try await viewModel.saveProposal()
        } catch {
            saveErrorMessage = "The reflection couldn't be saved. Try again."
        }
    }

    /// Runs only after the discard alert's explicit confirmation. Stays on
    /// screen when the discard failed into `.failure` instead of dismissing.
    private func discardConversation() async {
        await viewModel.discardConversation()
        if case .failure = viewModel.phase { return }
        dismiss()
    }

    private var composer: some View {
        HStack(spacing: 12) {
            TextField("How do you feel?", text: $viewModel.draftText, axis: .vertical)
                .lineLimit(1...4)
                .font(.body)
                .foregroundStyle(themeManager.current.textPrimary)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(themeManager.current.editorBackground)
                )
                .disabled(viewModel.isGenerating)

            if viewModel.isGenerating {
                Button("Cancel", action: viewModel.cancel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(themeManager.current.textSecondary)
            } else {
                Button {
                    Task { await viewModel.send(viewModel.draftText) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(themeManager.current.accentColor)
                }
                .disabled(viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send")
            }
        }
        .padding(12)
    }

    // MARK: - Conflicting active conversation

    private func conflictingContent(_ existing: ReflectionConversation) -> some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 44))
                .foregroundStyle(themeManager.current.textSecondary)
            Text("You have an unfinished reflection")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(themeManager.current.textPrimary)
            Text("Your reflection from \"\(existing.meditationSnapshot.title)\" is still open. Continue it, or discard it to start a new one.")
                .font(.body)
                .foregroundStyle(themeManager.current.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button("Continue unfinished reflection") {
                viewModel.resumeConflicting()
            }
            .font(.headline)
            .foregroundStyle(themeManager.current.buttonText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(themeManager.current.accentButton)
            )
            .padding(.horizontal, 24)

            if viewModel.canStartNewConversation {
                Button("Discard and start new") {
                    Task { await viewModel.discardExistingAndStart() }
                }
                .font(.headline)
                .foregroundStyle(themeManager.current.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(themeManager.current.toolbarBackground)
                )
                .padding(.horizontal, 24)
            }
            Spacer()
        }
    }

    // MARK: - Failure

    private func failureContent(_ error: ReflectionGenerationError) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 44))
                .foregroundStyle(themeManager.current.textSecondary)
            Text(failureMessage(error))
                .font(.body)
                .foregroundStyle(themeManager.current.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("Retry") {
                Task { await viewModel.retryLastAction() }
            }
            .font(.headline)
            .foregroundStyle(themeManager.current.buttonText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(themeManager.current.accentButton)
            )
            .padding(.horizontal, 24)
            ReflectionSupportButton()
            Spacer()
        }
    }

    private func failureMessage(_ error: ReflectionGenerationError) -> String {
        switch error {
        case .unavailable:
            "Reflection is not available right now."
        case .providerUnavailable:
            "The reflection service is temporarily unavailable. Try again."
        case .quotaExceeded:
            "You've reached today's reflection limit."
        case .timeout:
            "The request timed out. Check your connection and try again."
        case .cancelled:
            "The reflection was cancelled."
        case .protocolInvalid:
            "Something went wrong with the response. Try again."
        }
    }

    // MARK: - Bindings

    private var consentBinding: Binding<Bool> {
        Binding(
            get: { viewModel.showsConsentPrompt },
            set: { shown in
                // Dismissal alone never declines — SwiftUI may set this
                // before the Continue action runs, which must still find the
                // stashed action. Only Continue/Not-now decide its fate.
                if !shown { viewModel.showsConsentPrompt = false }
            }
        )
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        ReflectionView(viewModel: ReflectionViewModel(
            meditation: nil,
            session: nil,
            conversationID: nil,
            reflections: ReflectionManager(
                store: InMemoryReflectionConversationStore(),
                notes: NoteManager(local: InMemoryNoteDataSource())
            ),
            generator: PreviewReflectionGenerator(),
            tools: PreviewReflectionTools(),
            noteWriter: NoteManager(local: InMemoryNoteDataSource()),
            safetyGate: ReflectionSafetyGate(),
            consent: UserDefaultsReflectionConsentStore()
        ))
    }
    .environment(Router.previewRouter())
    .environment(ThemeManager())
}

private final class PreviewReflectionGenerator: ReflectionGenerating {
    func stream(_ request: ReflectionGenerationRequest) -> AsyncThrowingStream<ReflectionStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.textDelta("Take a breath. "))
            continuation.yield(.completed(ReflectionResponse(callID: "preview", text: "Take a breath. How does the body feel now?")))
            continuation.finish()
        }
    }
}

private struct PreviewReflectionTools: ReflectionToolExecuting {
    func execute(_ request: ReflectionToolRequest) async throws -> ReflectionToolResult {
        .practiceSummary(PracticeSummary(sessionCount: 3, totalMinutes: 45, currentStreakDays: 2))
    }
}
