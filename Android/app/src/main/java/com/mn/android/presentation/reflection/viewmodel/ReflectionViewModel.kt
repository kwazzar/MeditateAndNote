package com.mn.android.presentation.reflection.viewmodel

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.mn.android.domain.note.NoteDraft
import com.mn.android.domain.note.NoteId
import com.mn.android.domain.note.NoteRepository
import com.mn.android.domain.reflection.ReflectionConsentStore
import com.mn.android.domain.reflection.ReflectionErrorKind
import com.mn.android.domain.reflection.ReflectionException
import com.mn.android.domain.reflection.ReflectionGenerationRequestData
import com.mn.android.domain.reflection.ReflectionGenerator
import com.mn.android.domain.reflection.ReflectionRepository
import com.mn.android.domain.reflection.ReflectionSafetyDecision
import com.mn.android.domain.reflection.ReflectionSafetyGate
import com.mn.android.domain.reflection.ReflectionSnapshot
import com.mn.android.domain.reflection.ReflectionStreamEvent
import com.mn.android.domain.reflection.ReflectionToolArgumentsData
import com.mn.android.domain.reflection.ReflectionToolExecutor
import com.mn.android.domain.reflection.ReflectionToolRequestData
import com.mn.android.domain.reflection.ReflectionTraceData
import com.mn.android.domain.reflection.ReflectionView
import com.mn.android.domain.reflection.ReflectionWireMessage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * The guided reflection conversation, mirroring the iOS ViewModel:
 * safety gate before persist/network, consent single-flight, at most two
 * tool requests per logical response, proposal generation at the follow-up
 * cap, and an idempotent save keyed by the conversation id.
 */
class ReflectionViewModel(
    private val repository: ReflectionRepository,
    private val generator: ReflectionGenerator,
    private val tools: ReflectionToolExecutor,
    private val consent: ReflectionConsentStore,
    private val notes: NoteRepository,
    /** Resume an existing conversation by id; null for the guided start. */
    private val resumeId: String? = null,
    /** The just-finished meditation, for the guided start. */
    private val guidedSnapshot: ReflectionSnapshot? = null,
) : ViewModel() {

    data class UiState(
        val isLoading: Boolean = true,
        val conversation: ReflectionView? = null,
        val conflict: ReflectionView? = null,
        val streamingText: String = "",
        val isGenerating: Boolean = false,
        val errorKind: ReflectionErrorKind? = null,
        val crisis: Boolean = false,
        val needsConsent: Boolean = false,
        val proposalText: String = "",
        val isSaving: Boolean = false,
        val saved: Boolean = false,
        val discarded: Boolean = false,
    ) {
        val canSend: Boolean
            get() = conversation != null && !conversation.isSaved &&
                conversation.proposal == null && !isGenerating && !crisis
        val isProposalMode: Boolean get() = conversation?.proposal != null
    }

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    private var generationJob: Job? = null
    private var retryMode: String? = null
    private var pendingAfterConsent: (() -> Unit)? = null
    private var proposalInitializedFor: String? = null

    init {
        load()
    }

    // MARK: - Load

    private fun load() {
        viewModelScope.launch {
            _state.update { it.copy(isLoading = true, errorKind = null) }
            when {
                resumeId != null -> {
                    repository.load(resumeId).fold(
                        onSuccess = { adopt(it) },
                        onFailure = { _state.update { state -> state.copy(isLoading = false, errorKind = kindOf(it)) } },
                    )
                }
                guidedSnapshot != null -> {
                    val active = repository.active()
                    when {
                        active == null -> {
                            repository.create(guidedSnapshot).fold(
                                onSuccess = { adopt(it) },
                                onFailure = { _state.update { state -> state.copy(isLoading = false, errorKind = kindOf(it)) } },
                            )
                        }
                        active.sessionId == guidedSnapshot.sessionId -> adopt(active)
                        else -> _state.update { it.copy(isLoading = false, conflict = active) }
                    }
                }
                else -> _state.update {
                    it.copy(isLoading = false, errorKind = ReflectionErrorKind.UNAVAILABLE)
                }
            }
        }
    }

    fun retryLoad() = load()

    fun resumeConflict() {
        val conflict = _state.value.conflict ?: return
        _state.update { it.copy(conflict = null) }
        adopt(conflict)
    }

    fun discardConflictAndStartNew() {
        val conflict = _state.value.conflict ?: return
        val snapshot = guidedSnapshot ?: return
        viewModelScope.launch {
            repository.delete(conflict.id)
            repository.create(snapshot).fold(
                onSuccess = {
                    _state.update { state -> state.copy(conflict = null) }
                    adopt(it)
                },
                onFailure = { _state.update { state -> state.copy(errorKind = kindOf(it)) } },
            )
        }
    }

    // MARK: - Consent

    fun acknowledgeConsent() {
        consent.acknowledgeCloudProcessing()
        _state.update { it.copy(needsConsent = false) }
        val pending = pendingAfterConsent
        pendingAfterConsent = null
        pending?.invoke()
    }

    fun dismissConsent() {
        pendingAfterConsent = null
        _state.update { it.copy(needsConsent = false) }
    }

    // MARK: - Send / generate

    fun send(rawText: String) {
        val text = rawText.trim()
        if (text.isEmpty() || _state.value.isGenerating || _state.value.crisis) return
        // The safety gate runs before persistence and network, like iOS: a
        // triggering draft never reaches the transcript or the provider.
        if (ReflectionSafetyGate.classify(text) == ReflectionSafetyDecision.CRISIS) {
            _state.update { it.copy(crisis = true) }
            return
        }
        if (!consent.hasAcknowledgedCloudProcessing()) {
            pendingAfterConsent = { send(text) }
            _state.update { it.copy(needsConsent = true) }
            return
        }
        val conversation = _state.value.conversation ?: return
        viewModelScope.launch {
            val appended = repository.appendUser(conversation.id, text, System.currentTimeMillis())
                .getOrElse { error ->
                    _state.update { it.copy(errorKind = kindOf(error)) }
                    return@launch
                }
            adopt(appended)
            generate(mode = MODE_FOLLOW_UP, start = appended)
        }
    }

    fun retry() {
        val mode = retryMode ?: return
        val conversation = _state.value.conversation ?: return
        if (_state.value.isGenerating) return
        generate(mode = mode, start = conversation)
    }

    fun cancel() {
        generationJob?.cancel()
        generationJob = null
    }

    fun dismissCrisis() {
        _state.update { it.copy(crisis = false) }
    }

    fun dismissError() {
        _state.update { it.copy(errorKind = null) }
    }

    private fun generate(mode: String, start: ReflectionView) {
        generationJob?.cancel()
        generationJob = viewModelScope.launch {
            retryMode = mode
            _state.update { it.copy(isGenerating = true, streamingText = "", errorKind = null) }
            try {
                runGeneration(mode, start)
            } catch (error: CancellationException) {
                throw error
            } catch (error: ReflectionException) {
                _state.update { it.copy(errorKind = error.kind) }
            } catch (error: Exception) {
                _state.update { it.copy(errorKind = ReflectionErrorKind.PROVIDER_UNAVAILABLE) }
            } finally {
                _state.update { it.copy(isGenerating = false, streamingText = "") }
            }
        }
    }

    private suspend fun runGeneration(mode: String, start: ReflectionView) {
        var current = start
        var toolRequests = 0
        var completedCallId: String? = null
        var completedText: String? = null

        while (completedText == null) {
            var handledTool = false
            generator.stream(buildRequest(current, mode)).collect { event ->
                when (event) {
                    is ReflectionStreamEvent.TextDelta -> {
                        _state.update { it.copy(streamingText = it.streamingText + event.text) }
                    }
                    is ReflectionStreamEvent.ToolRequest -> {
                        toolRequests += 1
                        if (toolRequests > MAX_TOOL_REQUESTS_PER_RESPONSE) {
                            throw ReflectionException(
                                ReflectionErrorKind.PROTOCOL_INVALID,
                                "Unexpected third tool request in one response",
                            )
                        }
                        val outcome = tools.execute(
                            request = event.request,
                            excludeSessionId = current.snapshot.sessionId,
                            beforeMillis = System.currentTimeMillis(),
                        ).getOrElse { error ->
                            throw (error as? ReflectionException)
                                ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                        }
                        val trace = ReflectionTraceData(
                            callId = event.request.callId,
                            toolName = event.request.toolName,
                            arguments = argumentsOf(event.request),
                            result = outcome.result,
                            sourceNoteIds = outcome.sourceNoteIds,
                            thoughtSignature = event.request.thoughtSignature,
                        )
                        current = repository.appendTrace(
                            current.id,
                            trace,
                            System.currentTimeMillis(),
                        ).getOrElse { error ->
                            throw (error as? ReflectionException)
                                ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                        }
                        adopt(current)
                        handledTool = true
                    }
                    is ReflectionStreamEvent.Completed -> {
                        completedCallId = event.callId
                        completedText = event.text
                    }
                }
            }
            if (completedText == null && !handledTool) {
                throw ReflectionException(
                    ReflectionErrorKind.PROTOCOL_INVALID,
                    "Stream ended without a completed response",
                )
            }
        }

        val text = completedText ?: return
        val callId = completedCallId ?: return
        if (mode == MODE_PROPOSAL) {
            val updated = repository.setProposal(current.id, text, System.currentTimeMillis())
                .getOrElse { error ->
                    throw (error as? ReflectionException)
                        ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                }
            adopt(updated)
        } else {
            val updated = repository.appendModel(current.id, callId, text, System.currentTimeMillis())
                .getOrElse { error ->
                    throw (error as? ReflectionException)
                        ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                }
            adopt(updated)
            if (updated.modelFollowUpCount >= MAX_MODEL_FOLLOW_UPS) {
                runGeneration(MODE_PROPOSAL, updated)
            }
        }
    }

    private fun buildRequest(
        conversation: ReflectionView,
        mode: String,
    ): ReflectionGenerationRequestData = ReflectionGenerationRequestData(
        conversationId = conversation.id,
        snapshot = conversation.snapshot,
        mode = mode,
        messages = conversation.messages.map { message ->
            ReflectionWireMessage(
                id = message.id,
                role = message.role,
                source = message.source,
                sourceCallId = message.sourceCallId,
                text = message.text,
                createdAtMillis = message.createdAtMillis,
            )
        },
        toolTracesRaw = conversation.toolTracesRaw,
    )

    private fun argumentsOf(request: ReflectionToolRequestData) = when (request.toolName) {
        "practiceSummary" -> ReflectionToolArgumentsData.Practice(request.daysBack ?: 30)
        else -> ReflectionToolArgumentsData.Find(request.query, request.limit ?: 3)
    }

    // MARK: - Proposal

    fun updateProposalText(text: String) {
        _state.update { it.copy(proposalText = text) }
    }

    fun saveProposal() {
        // Single-flight, set before the first await like iOS: a double-tap
        // cannot race to a second note/event.
        if (_state.value.isSaving) return
        val conversation = _state.value.conversation ?: return
        if (conversation.isSaved || conversation.proposal == null) return
        _state.update { it.copy(isSaving = true) }
        viewModelScope.launch {
            try {
                val noteId = NoteId(conversation.id)
                if (notes.get(noteId).getOrNull() == null) {
                    notes.save(
                        noteId,
                        NoteDraft(
                            title = "Reflection · ${conversation.snapshot.title}",
                            content = _state.value.proposalText,
                        ),
                    ).getOrElse { error ->
                        throw (error as? ReflectionException)
                            ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                    }
                }
                val updated = repository.markSaved(
                    conversation.id,
                    noteId.value,
                    System.currentTimeMillis(),
                ).getOrElse { error ->
                    throw (error as? ReflectionException)
                        ?: ReflectionException(ReflectionErrorKind.PROVIDER_UNAVAILABLE, error.message)
                }
                adopt(updated)
                _state.update { it.copy(saved = true) }
            } catch (error: CancellationException) {
                throw error
            } catch (error: ReflectionException) {
                _state.update { it.copy(errorKind = error.kind) }
            } catch (error: Exception) {
                _state.update { it.copy(errorKind = ReflectionErrorKind.PROVIDER_UNAVAILABLE) }
            } finally {
                _state.update { it.copy(isSaving = false) }
            }
        }
    }

    fun discard() {
        val conversation = _state.value.conversation ?: return
        generationJob?.cancel()
        viewModelScope.launch {
            repository.delete(conversation.id)
            _state.update { it.copy(conversation = null, discarded = true) }
        }
    }

    // MARK: - State

    private fun adopt(view: ReflectionView) {
        val proposalKey = view.proposal?.let { "${view.id}:${it.createdAtMillis}:${it.body}" }
        _state.update { state ->
            var next = state.copy(
                isLoading = false,
                conversation = view,
                errorKind = null,
            )
            if (view.proposal != null && proposalKey != proposalInitializedFor) {
                proposalInitializedFor = proposalKey
                next = next.copy(proposalText = view.proposal.body)
            }
            next
        }
    }

    private fun kindOf(error: Throwable): ReflectionErrorKind =
        (error as? ReflectionException)?.kind ?: ReflectionErrorKind.PROVIDER_UNAVAILABLE

    private companion object {
        const val MODE_FOLLOW_UP = "followUp"
        const val MODE_PROPOSAL = "proposal"
        const val MAX_TOOL_REQUESTS_PER_RESPONSE = 2
        const val MAX_MODEL_FOLLOW_UPS = 3
    }
}
