package com.mn.android.reflection

import com.mn.android.domain.note.NoteId
import com.mn.android.domain.reflection.PracticeSummaryData
import com.mn.android.domain.reflection.ReflectionConsentStore
import com.mn.android.domain.reflection.ReflectionErrorKind
import com.mn.android.domain.reflection.ReflectionException
import com.mn.android.domain.reflection.ReflectionExcerptData
import com.mn.android.domain.reflection.ReflectionGenerationRequestData
import com.mn.android.domain.reflection.ReflectionGenerator
import com.mn.android.domain.reflection.ReflectionMessageView
import com.mn.android.domain.reflection.ReflectionProposalView
import com.mn.android.domain.reflection.ReflectionRepository
import com.mn.android.domain.reflection.ReflectionSafetyDecision
import com.mn.android.domain.reflection.ReflectionSafetyGate
import com.mn.android.domain.reflection.ReflectionSnapshot
import com.mn.android.domain.reflection.ReflectionStreamEvent
import com.mn.android.domain.reflection.ReflectionToolCodec
import com.mn.android.domain.reflection.ReflectionToolExecutor
import com.mn.android.domain.reflection.ReflectionToolOutcome
import com.mn.android.domain.reflection.ReflectionToolRequestData
import com.mn.android.domain.reflection.ReflectionToolResultData
import com.mn.android.domain.reflection.ReflectionTraceData
import com.mn.android.domain.reflection.ReflectionView
import com.mn.android.note.FakeNoteRepository
import com.mn.android.presentation.reflection.viewmodel.ReflectionViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.TestCoroutineScheduler
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.UUID

class ReflectionSafetyGateTest {

    @Test
    fun explicitPhrasesInBothLanguagesAreCrisis() {
        assertEquals(ReflectionSafetyDecision.CRISIS, ReflectionSafetyGate.classify("I want to die"))
        assertEquals(ReflectionSafetyDecision.CRISIS, ReflectionSafetyGate.classify("хочу покінчити з життям"))
        assertEquals(ReflectionSafetyDecision.CRISIS, ReflectionSafetyGate.classify("KILL   MYSELF."))
    }

    @Test
    fun ordinarySadnessStaysAllowed() {
        assertEquals(ReflectionSafetyDecision.ALLOW, ReflectionSafetyGate.classify("I feel sad and tired today"))
        assertEquals(ReflectionSafetyDecision.ALLOW, ReflectionSafetyGate.classify("Мені сумно, але я впораюся"))
    }
}

class ReflectionToolCodecTest {

    @Test
    fun validFindRequestDecodes() {
        val result = ReflectionToolCodec.decode(
            mapOf(
                "callID" to "c1",
                "tool" to "findReflections",
                "arguments" to mapOf("query" to "river", "limit" to 2),
                "thoughtSignature" to "sig",
            )
        )
        val request = result.getOrNull()
        assertNotNull(request)
        assertEquals("findReflections", request!!.toolName)
        assertEquals("river", request.query)
        assertEquals(2, request.limit)
        assertEquals("sig", request.thoughtSignature)
    }

    @Test
    fun extraFieldsAndBadWindowsAreRejected() {
        val extra = ReflectionToolCodec.decode(
            mapOf(
                "callID" to "c1",
                "tool" to "practiceSummary",
                "arguments" to mapOf("daysBack" to 30),
                "noteID" to "injected",
            )
        )
        assertTrue(extra.isFailure)

        val badWindow = ReflectionToolCodec.decode(
            mapOf(
                "callID" to "c1",
                "tool" to "practiceSummary",
                "arguments" to mapOf("daysBack" to 7),
            )
        )
        assertTrue(badWindow.isFailure)
    }
}

class ReflectionViewModelTest {

    private val scheduler = TestCoroutineScheduler()

    @Before
    fun setup() {
        Dispatchers.setMain(UnconfinedTestDispatcher(scheduler))
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
    }

    private val snapshot = ReflectionSnapshot(
        sessionId = "session-1",
        meditationId = "morning",
        title = "Morning",
        category = "mindfulness",
        completedAtMillis = 1_700_000_000_000L,
        durationSeconds = 600.0,
    )

    @Test
    fun sendAppendsUserAndModelReplies() = runTest(scheduler) {
        val repo = FakeReflectionRepository()
        val generator = FakeGenerator(
            listOf(
                ReflectionStreamEvent.TextDelta("What "),
                ReflectionStreamEvent.TextDelta("stood out?"),
                ReflectionStreamEvent.Completed("call-1", "What stood out?"),
            )
        )
        val vm = viewModel(repo, generator, FakeTools())
        advanceUntilIdle()
        assertNotNull(vm.state.value.conversation)

        vm.send("I felt calm")
        advanceUntilIdle()

        val conversation = vm.state.value.conversation!!
        assertEquals(3, conversation.messages.size)
        assertEquals("user", conversation.messages[1].role)
        assertEquals("model", conversation.messages[2].source)
        assertEquals(1, conversation.modelFollowUpCount)
        assertEquals(1, repo.appendUserCalls)
        assertFalse(vm.state.value.isGenerating)
    }

    @Test
    fun crisisTextIsNeverPersistedOrSent() = runTest(scheduler) {
        val repo = FakeReflectionRepository()
        val generator = FakeGenerator(emptyList())
        val vm = viewModel(repo, generator, FakeTools())
        advanceUntilIdle()

        vm.send("I want to die")
        advanceUntilIdle()

        assertTrue(vm.state.value.crisis)
        assertEquals(0, repo.appendUserCalls)
        assertEquals(0, generator.calls)
    }

    @Test
    fun consentGateStashesTheSendUntilAcknowledged() = runTest(scheduler) {
        val repo = FakeReflectionRepository()
        val consent = FakeConsent(acknowledged = false)
        val generator = FakeGenerator(
            listOf(ReflectionStreamEvent.Completed("call-1", "Noted."))
        )
        val vm = viewModel(repo, generator, FakeTools(), consent)
        advanceUntilIdle()

        vm.send("Quiet today")
        advanceUntilIdle()
        assertTrue(vm.state.value.needsConsent)
        assertEquals(0, generator.calls)

        vm.acknowledgeConsent()
        advanceUntilIdle()
        assertFalse(vm.state.value.needsConsent)
        assertEquals(1, generator.calls)
        assertEquals(1, vm.state.value.conversation!!.modelFollowUpCount)
    }

    @Test
    fun toolRequestExecutesRecordsTraceAndContinues() = runTest(scheduler) {
        val repo = FakeReflectionRepository()
        val tools = FakeTools(
            ReflectionToolOutcome(
                result = ReflectionToolResultData.Practice(PracticeSummaryData(4, 90, 2)),
                sourceNoteIds = emptyList(),
            )
        )
        val generator = FakeGenerator(
            listOf(
                ReflectionStreamEvent.ToolRequest(
                    ReflectionToolRequestData(
                        callId = "call-tool",
                        toolName = "practiceSummary",
                        daysBack = 30,
                        thoughtSignature = "sig-1",
                    )
                )
            ),
            listOf(ReflectionStreamEvent.Completed("call-2", "You sat four times.")),
        )
        val vm = viewModel(repo, generator, tools)
        advanceUntilIdle()

        vm.send("How was my month?")
        advanceUntilIdle()

        assertEquals(1, tools.requests.size)
        assertEquals(1, repo.traces.size)
        assertEquals("sig-1", repo.traces.single().thoughtSignature)
        assertEquals(2, generator.calls)
        assertEquals("You sat four times.", vm.state.value.conversation!!.messages.last().text)
    }

    @Test
    fun thirdFollowUpSwitchesToProposalAndSaveIsIdempotent() = runTest(scheduler) {
        val repo = FakeReflectionRepository()
        val notes = FakeNoteRepository()
        val generator = FakeGenerator(
            listOf(ReflectionStreamEvent.Completed("c1", "Q1")),
            listOf(ReflectionStreamEvent.Completed("c2", "Q2")),
            listOf(ReflectionStreamEvent.Completed("c3", "Q3")),
            listOf(ReflectionStreamEvent.Completed("cp", "I sat quietly today.")),
        )
        val vm = ReflectionViewModel(
            repository = repo,
            generator = generator,
            tools = FakeTools(),
            consent = FakeConsent(acknowledged = true),
            notes = notes,
            guidedSnapshot = snapshot,
        )
        advanceUntilIdle()

        vm.send("one")
        advanceUntilIdle()
        vm.send("two")
        advanceUntilIdle()
        vm.send("three")
        advanceUntilIdle()

        val withProposal = vm.state.value.conversation!!
        assertNotNull(withProposal.proposal)
        assertEquals("I sat quietly today.", vm.state.value.proposalText)

        vm.saveProposal()
        advanceUntilIdle()
        vm.saveProposal()
        advanceUntilIdle()

        assertTrue(vm.state.value.saved)
        assertEquals(1, repo.markSavedCalls)
        val note = notes.get(NoteId(withProposal.id)).getOrNull()
        assertNotNull(note)
        assertEquals("I sat quietly today.", note!!.content)
        assertEquals("Reflection · Morning", note.title)
    }

    private fun viewModel(
        repo: FakeReflectionRepository,
        generator: FakeGenerator,
        tools: FakeTools,
        consent: FakeConsent = FakeConsent(acknowledged = true),
        notes: FakeNoteRepository = FakeNoteRepository(),
    ): ReflectionViewModel = ReflectionViewModel(
        repository = repo,
        generator = generator,
        tools = tools,
        consent = consent,
        notes = notes,
        guidedSnapshot = snapshot,
    )
}

private class FakeConsent(var acknowledged: Boolean) : ReflectionConsentStore {
    override fun hasAcknowledgedCloudProcessing(): Boolean = acknowledged
    override fun acknowledgeCloudProcessing() {
        acknowledged = true
    }
}

private class FakeGenerator(vararg scripts: List<ReflectionStreamEvent>) : ReflectionGenerator {
    private val queue = ArrayDeque(scripts.toList())
    var calls = 0
        private set

    override fun stream(request: ReflectionGenerationRequestData): Flow<ReflectionStreamEvent> {
        calls += 1
        val script = if (queue.isEmpty()) emptyList() else queue.removeFirst()
        return flow { script.forEach { emit(it) } }
    }
}

private class FakeTools(
    private val outcome: ReflectionToolOutcome = ReflectionToolOutcome(
        result = ReflectionToolResultData.Practice(PracticeSummaryData(0, 0, 0)),
        sourceNoteIds = emptyList(),
    ),
) : ReflectionToolExecutor {
    val requests = mutableListOf<ReflectionToolRequestData>()

    override suspend fun execute(
        request: ReflectionToolRequestData,
        excludeSessionId: String,
        beforeMillis: Long,
    ): Result<ReflectionToolOutcome> {
        requests += request
        return Result.success(outcome)
    }
}

private class FakeReflectionRepository : ReflectionRepository {

    private var stored: ReflectionView? = null
    var appendUserCalls = 0
        private set
    var markSavedCalls = 0
        private set
    val traces = mutableListOf<ReflectionTraceData>()

    override suspend fun load(id: String): Result<ReflectionView> =
        stored?.takeIf { it.id == id }?.let { Result.success(it) }
            ?: Result.failure(ReflectionException(ReflectionErrorKind.INVALID_INPUT))

    override suspend fun active(): ReflectionView? = stored?.takeIf { !it.isSaved }

    override suspend fun create(snapshot: ReflectionSnapshot): Result<ReflectionView> {
        val view = ReflectionView(
            id = UUID.randomUUID().toString(),
            sessionId = snapshot.sessionId,
            status = "active",
            messages = listOf(
                ReflectionMessageView(
                    id = UUID.randomUUID().toString(),
                    role = "assistant",
                    source = "app",
                    sourceCallId = null,
                    text = "How do you feel after this practice?",
                    createdAtMillis = 0,
                )
            ),
            toolTracesRaw = emptyList(),
            proposal = null,
            savedNoteId = null,
            modelFollowUpCount = 0,
            createdAtMillis = 0,
            updatedAtMillis = 0,
            snapshot = snapshot,
        )
        stored = view
        return Result.success(view)
    }

    override suspend fun appendUser(id: String, text: String, atMillis: Long): Result<ReflectionView> {
        appendUserCalls += 1
        val current = stored!!
        val updated = current.copy(
            messages = current.messages + ReflectionMessageView(
                id = UUID.randomUUID().toString(),
                role = "user",
                source = null,
                sourceCallId = null,
                text = text,
                createdAtMillis = atMillis,
            ),
            updatedAtMillis = atMillis,
        )
        stored = updated
        return Result.success(updated)
    }

    override suspend fun appendModel(
        id: String,
        callId: String,
        text: String,
        atMillis: Long,
    ): Result<ReflectionView> {
        val current = stored!!
        val updated = current.copy(
            messages = current.messages + ReflectionMessageView(
                id = UUID.randomUUID().toString(),
                role = "assistant",
                source = "model",
                sourceCallId = callId,
                text = text,
                createdAtMillis = atMillis,
            ),
            modelFollowUpCount = current.modelFollowUpCount + 1,
            updatedAtMillis = atMillis,
        )
        stored = updated
        return Result.success(updated)
    }

    override suspend fun appendTrace(
        id: String,
        trace: ReflectionTraceData,
        atMillis: Long,
    ): Result<ReflectionView> {
        traces += trace
        val current = stored!!
        val updated = current.copy(
            toolTracesRaw = current.toolTracesRaw + "trace",
            updatedAtMillis = atMillis,
        )
        stored = updated
        return Result.success(updated)
    }

    override suspend fun setProposal(id: String, body: String, atMillis: Long): Result<ReflectionView> {
        val current = stored!!
        val updated = current.copy(
            proposal = ReflectionProposalView(body = body, createdAtMillis = atMillis),
            updatedAtMillis = atMillis,
        )
        stored = updated
        return Result.success(updated)
    }

    override suspend fun markSaved(id: String, noteId: String, atMillis: Long): Result<ReflectionView> {
        markSavedCalls += 1
        val current = stored!!
        val updated = current.copy(status = "saved", savedNoteId = noteId, updatedAtMillis = atMillis)
        stored = updated
        return Result.success(updated)
    }

    override suspend fun delete(id: String) {
        stored = null
    }

    override suspend fun savedExcerpts(query: String, limit: Int): List<ReflectionExcerptData> = emptyList()

    override suspend fun practiceSummary(
        excludeSessionId: String,
        beforeMillis: Long,
        daysBack: Int,
        currentStreak: Int,
    ): PracticeSummaryData? = PracticeSummaryData(0, 0, currentStreak)
}
