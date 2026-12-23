package com.mn.android.presentation.home.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Notes
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Whatshot
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import kotlinx.coroutines.launch
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.mn.android.R
import com.mn.android.application.container.AppContainer
import com.mn.android.domain.events.DomainEvent
import com.mn.android.domain.events.DomainEventBus
import com.mn.android.domain.streak.DayFlags
import com.mn.android.domain.streak.Header
import com.mn.android.domain.streak.StreakRepository
import com.mn.android.presentation.streak.ui.DayCellView
import com.mn.android.presentation.theme.ui.MnBackground
import com.mn.android.presentation.theme.ui.MnTheme
import com.mn.android.presentation.theme.ui.MeditateHero
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Port of the iOS MainView home tab: StreakHeaderView (streak count + the
 * last-7-days grid), the note-reminder banner and the Meditate entry point.
 *
 * Data comes from the Swift snapshot through [StreakRepository]; the JSON
 * itself is never parsed in Kotlin.
 */
@Composable
fun HomeScreen(
    onMeditate: () -> Unit,
    onStreakDetail: () -> Unit,
    onNewNote: () -> Unit,
    onOpenReflection: (String) -> Unit = {},
    repository: StreakRepository = AppContainer.getStreakRepository(),
) {
    Box(Modifier.fillMaxSize()) {
        MnBackground()
        // The streak header is a snapshot: it is read once and again after
        // every note or meditation event, the same way the iOS home tab
        // refreshes on the domain events.
        var header by remember { mutableStateOf(repository.readHeader()) }
        // The unfinished-reflection capsule, mirroring the iOS home row:
        // re-read on resume and after meditation/note events.
        val homeContext = LocalContext.current
        val reflectionRepository = remember { AppContainer.getReflectionRepository(homeContext) }
        var activeReflection by remember { mutableStateOf<com.mn.android.domain.reflection.ReflectionView?>(null) }
        suspend fun reloadReflection() {
            activeReflection = runCatching { reflectionRepository.active() }.getOrNull()
        }
        LaunchedEffect(Unit) {
            reloadReflection()
            DomainEventBus.events.collect { event ->
                if (event is DomainEvent.NoteCreated ||
                    event is DomainEvent.NoteUpdated ||
                    event is DomainEvent.NoteDeleted ||
                    event is DomainEvent.MeditationCompleted
                ) {
                    header = repository.readHeader()
                    reloadReflection()
                }
            }
        }
        val reflectionScope = androidx.compose.runtime.rememberCoroutineScope()
        LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
            // Fire-and-forget reload on return to Home: the snapshot is cheap.
            reflectionScope.launch { reloadReflection() }
        }
        val isLandscape = LocalConfiguration.current.orientation ==
            android.content.res.Configuration.ORIENTATION_LANDSCAPE
        Column(
            Modifier
                .fillMaxSize()
                .padding(top = 8.dp)
        ) {
            StreakHeaderCard(
                header = header,
                onStreakDetail = onStreakDetail,
                onNewNote = onNewNote,
                modifier = Modifier
                    .padding(horizontal = 16.dp)
                    .scale(if (isLandscape) 0.85f else 1f),
            )
            activeReflection?.let { active ->
                Spacer(Modifier.height(12.dp))
                Row(
                    Modifier
                        .padding(horizontal = 16.dp)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(MnTheme.cardBackground)
                        .clickable { onOpenReflection(active.id) }
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        stringResource(
                            if (active.proposal != null) R.string.reflection_finish else R.string.reflection_continue
                        ),
                        color = MnTheme.textPrimary,
                        style = MaterialTheme.typography.bodyLarge,
                        modifier = Modifier.weight(1f),
                    )
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                        contentDescription = null,
                        tint = MnTheme.textSecondary,
                    )
                }
            }
            Spacer(Modifier.weight(1f))
        }

        // iOS gives the hero a press state (scale + dim, `.easeInOut(0.15)`)
        // through `MeditateThemeButtonStyle`; Android needs the pressed flag
        // wired in, because `clickable` alone draws no state.
        val heroInteraction = remember { MutableInteractionSource() }
        val heroPressed by heroInteraction.collectIsPressedAsState()
        MeditateHero(
            // iOS MainView: .scaleEffect(isLandscape ? 0.7 : 1)
            scale = if (LocalConfiguration.current.orientation ==
                android.content.res.Configuration.ORIENTATION_LANDSCAPE) 0.7f else 1f,
            pressed = heroPressed,
            modifier = Modifier
                .align(Alignment.Center)
                .clickable(
                    interactionSource = heroInteraction,
                    indication = null,
                    onClick = onMeditate,
                ),
        )
    }
}

// MARK: - Streak header

@Composable
private fun StreakHeaderCard(
    header: Header,
    onStreakDetail: () -> Unit,
    onNewNote: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Surface(
            onClick = onStreakDetail,
            shape = RoundedCornerShape(14.dp),
            color = MnTheme.cardBackground,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(
                Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                StreakNumberSection(
                    currentStreak = header.currentStreak,
                    isTodayComplete = header.isTodayComplete,
                )
                Box(
                    Modifier
                        .width(0.5.dp)
                        .height(44.dp)
                        .background(MnTheme.divider)
                )
                Row(Modifier.padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    val today = LocalDate.now()
                    header.dayFlags.forEachIndexed { index, flags ->
                        DayCellView(
                            date = today.minusDays(6L - index),
                            hasMeditation = flags.hasMeditation,
                            hasNote = flags.hasNote,
                            isToday = index == header.dayFlags.lastIndex,
                            // Every day this header shows is inside the 7-day
                            // window, so any partial day gets its dot.
                            showPartialIndicatorForRecentDays = true,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        if (header.showNoteReminder) {
            NoteReminderBanner(onNewNote)
        }
    }
}

@Composable
private fun StreakNumberSection(currentStreak: Int, isTodayComplete: Boolean) {
    Column(
        Modifier
            .width(72.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Row(verticalAlignment = Alignment.Bottom) {
            Icon(
                imageVector = Icons.Filled.Whatshot,
                contentDescription = null,
                tint = if (isTodayComplete) MnTheme.streakSuccess else MnTheme.textSecondary,
                modifier = Modifier.size(18.dp),
            )
            Spacer(Modifier.width(4.dp))
            Text(
                stringResource(R.string.streak_count_format, currentStreak),
                fontSize = 22.sp,
                fontWeight = FontWeight.Medium,
                color = MnTheme.textPrimary,
            )
        }
        Text(
            pluralStringResource(R.plurals.streak_days, currentStreak),
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
            color = MnTheme.textSecondary,
        )
    }
}

// MARK: - Note reminder banner

@Composable
private fun NoteReminderBanner(onNewNote: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .background(MnTheme.streakIndicator.copy(alpha = 0.1f), RoundedCornerShape(10.dp))
            .clickable(onClick = onNewNote)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            imageVector = Icons.Filled.Edit,
            contentDescription = null,
            tint = MnTheme.streakIndicator,
            modifier = Modifier.size(14.dp),
        )
        Text(
            stringResource(R.string.streak_note_reminder),
            color = MnTheme.streakIndicator,
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Medium,
            modifier = Modifier
                .weight(1f)
                .padding(start = 8.dp),
        )
        Icon(
            imageVector = Icons.AutoMirrored.Filled.KeyboardArrowRight,
            contentDescription = null,
            tint = MnTheme.streakIndicator,
            modifier = Modifier.size(16.dp),
        )
    }
}

// MARK: - Previews

@Preview(name = "Streak card, reminder shown")
@Composable
private fun StreakHeaderCardPreview() {
    val header = Header(
        currentStreak = 4,
        dayFlags = listOf(
            DayFlags(true, true),  // Mo
            DayFlags(true, false), // Tu — meditation only, dot
            DayFlags(false, true), // We — note only, dot
            DayFlags(false, false),
            DayFlags(true, true),
            DayFlags(false, false),
            DayFlags(true, false), // today — reminder shown
        ),
    )
    Box(Modifier.background(MnTheme.background)) {
        Column(Modifier.padding(16.dp)) {
            StreakHeaderCard(header = header, onStreakDetail = {}, onNewNote = {})
        }
    }
}