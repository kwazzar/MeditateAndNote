package com.mn.android.presentation.notes.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.lifecycle.viewmodel.initializer
import com.mn.android.R
import com.mn.android.application.container.AppContainer
import com.mn.android.domain.note.NoteId
import com.mn.android.domain.note.NoteListItem
import com.mn.android.presentation.notes.viewmodel.NoteInsightsViewModel
import com.mn.android.presentation.notes.viewmodel.NoteMenuViewModel
import com.mn.android.presentation.theme.ui.MnBackground
import com.mn.android.presentation.theme.ui.MnTheme
import java.text.SimpleDateFormat
import java.util.Locale

/**
 * Port of the iOS NoteMenu: search bar, the note cards list and the
 * Add Note capsule. Row tap opens the note, Add Note opens the editor.
 *
 * The insights live in `NoteInsightsViewModel`: it survives the tab switches,
 * so the section does not re-analyze every time the user comes back to the
 * notes tab. The note list reads once when the screen appears and re-reads
 * when a note event arrives — the Android counterpart of the iOS note-menu
 * subscription.
 */
@Composable
fun NoteMenuScreen(
    onOpenNote: (String) -> Unit,
    onAddNote: () -> Unit,
    /** The list; the tests hand in one built on the fake repository. */
    noteMenuViewModel: NoteMenuViewModel? = null,
) {
    val context = LocalContext.current
    val menuViewModel: NoteMenuViewModel = noteMenuViewModel ?: viewModel(
        factory = viewModelFactory {
            initializer { AppContainer.makeNoteMenuViewModel(context) }
        }
    )
    val menuState by menuViewModel.state.collectAsStateWithLifecycle()
    val insightsViewModel: NoteInsightsViewModel = viewModel(
        factory = viewModelFactory {
            initializer { AppContainer.makeNoteInsightsViewModel() }
        },
    )
    val insightsState by insightsViewModel.state.collectAsStateWithLifecycle()
    // Collapsed every time the screen is entered; kept while scrolling the list
    // because it lives here and not in the lazy item.
    var insightsExpanded by remember { mutableStateOf(false) }
    val listState = rememberLazyListState()
    var isScrolling by remember { mutableStateOf(false) }
    var isScrollingDown by remember { mutableStateOf(false) }
    var isSearchFocused by remember { mutableStateOf(false) }
    var focusSearchRequested by remember { mutableStateOf(false) }
    val searchFocusRequester = remember { FocusRequester() }
    LaunchedEffect(listState.isScrollInProgress) {
        isScrolling = listState.isScrollInProgress
    }
    LaunchedEffect(listState) {
        var lastIndex = 0
        var lastOffset = 0
        snapshotFlow { listState.firstVisibleItemIndex to listState.firstVisibleItemScrollOffset }
            .collect { (index, offset) ->
                val atTop = index == 0 && offset == 0
                val movingDown = index > lastIndex || (index == lastIndex && offset > lastOffset)
                val movingUp = index < lastIndex || (index == lastIndex && offset < lastOffset)
                if (atTop) isScrollingDown = false
                else if (movingDown) isScrollingDown = true
                else if (movingUp) isScrollingDown = false
                lastIndex = index
                lastOffset = offset
            }
    }
    val isSearchCollapsed = isScrollingDown && !isSearchFocused && menuState.query.isEmpty()
    LaunchedEffect(focusSearchRequested, isSearchCollapsed) {
        if (focusSearchRequested && !isSearchCollapsed) {
            focusSearchRequested = false
            searchFocusRequester.requestFocus()
        }
    }

    // The insights read once here; the note list lives in the ViewModel, which
    // re-reads it on every note event - a save in the editor shows up in the
    // list without leaving the tab.
    LaunchedEffect(Unit) {
        insightsViewModel.load()
    }

    Box(Modifier.fillMaxSize()) {
        MnBackground()
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(top = 80.dp),
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (insightsState.insights.isNotEmpty() ||
                insightsState.isLoading ||
                insightsState.isRefreshing ||
                insightsState.error != null
            ) {
                item(key = "note_insights") {
                    NoteInsightsSection(
                        insights = insightsState.insights,
                        themes = insightsViewModel.topThemes,
                        isLoading = insightsState.isLoading || insightsState.isRefreshing,
                        error = insightsState.error,
                        isExpanded = insightsExpanded,
                        onToggle = { insightsExpanded = !insightsExpanded },
                        onRefresh = { insightsViewModel.refresh() },
                    )
                }
            }
            items(menuState.notes, key = { it.id.value }) { note ->
                NoteCard(
                    note = note,
                    onClick = { onOpenNote(note.id.value) },
                )
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp)
                .height(56.dp),
        ) {
            if (isSearchCollapsed) {
                SearchButton(
                    onClick = {
                        isScrollingDown = false
                        focusSearchRequested = true
                    },
                    modifier = Modifier.align(Alignment.CenterEnd),
                )
            } else {
                NotesSearchBar(
                    query = menuState.query,
                    onQueryChange = { menuViewModel.updateQuery(it) },
                    onFocusChange = { isSearchFocused = it },
                    focusRequester = searchFocusRequester,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
        AddNoteButton(
            onClick = onAddNote,
            // alpha(0) still hit-tests in Compose — disable clicks while the
            // button is hidden, or taps near the bottom-right get eaten.
            enabled = !isScrolling,
            // The Scaffold already reserves the tab bar's height — the capsule
            // only needs a small gap above it, not the iOS 80 pt that assumes
            // a tab bar floating over the content.
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .alpha(if (isScrolling) 0f else 1f)
                .scale(if (isScrolling) 0.6f else 1f)
                .padding(bottom = 12.dp, end = 26.dp),
        )
    }
}

// MARK: - Search bar

@Composable
private fun NotesSearchBar(
    query: String,
    onQueryChange: (String) -> Unit,
    onFocusChange: (Boolean) -> Unit = {},
    focusRequester: FocusRequester? = null,
    modifier: Modifier = Modifier,
) {
    var isFocused by remember { mutableStateOf(false) }
    val isActive = isFocused || query.isNotEmpty()
    // Cheap approximation of iOS `.thickMaterial` (no backdrop blur on Android):
    // opaque lift of the top gradient stop, so the field reads as a surface
    // distinct from the page background instead of blending into it.
    val bg = MnTheme.background
    val activeContainer = if (MnTheme.colors.isDark) {
        Color(
            bg.red + (1f - bg.red) * 0.18f,
            bg.green + (1f - bg.green) * 0.18f,
            bg.blue + (1f - bg.blue) * 0.18f,
        )
    } else {
        Color(bg.red * 0.92f, bg.green * 0.92f, bg.blue * 0.92f)
    }
    OutlinedTextField(
        value = query,
        onValueChange = onQueryChange,
        placeholder = {
            Text(stringResource(R.string.search_notes_hint), color = MnTheme.textSecondary)
        },
        trailingIcon = {
            if (query.isNotEmpty()) {
                IconButton(onClick = { onQueryChange("") }) {
                    Icon(
                        Icons.Filled.Clear,
                        contentDescription = stringResource(R.string.clear_search),
                        tint = MnTheme.textSecondary,
                    )
                }
            }
        },
        singleLine = true,
        shape = RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = MnTheme.textPrimary,
            unfocusedTextColor = MnTheme.textPrimary,
            cursorColor = MnTheme.streakActiveMeditation,
            focusedBorderColor = MnTheme.divider,
            unfocusedBorderColor = MnTheme.divider,
            focusedContainerColor = activeContainer,
            unfocusedContainerColor = if (isActive) activeContainer else MnTheme.cardBackground,
        ),
        modifier = modifier
            .then(if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier)
            .onFocusChanged {
                isFocused = it.isFocused
                onFocusChange(it.isFocused)
            },
    )
}

@Composable
private fun SearchButton(onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(
        modifier
            .size(40.dp)
            .shadow(5.dp, CircleShape)
            .background(MnTheme.cardBackground, CircleShape)
            .border(1.dp, MnTheme.divider, CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            Icons.Filled.Search,
            contentDescription = stringResource(R.string.search_notes),
            tint = MnTheme.textPrimary,
            modifier = Modifier.size(20.dp),
        )
    }
}

// MARK: - Note card (NoteCard)

@Composable
private fun NoteCard(note: NoteListItem, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val dateLabel = remember(note.dateMillis) {
        SimpleDateFormat("d MMMM", Locale.getDefault()).format(note.dateMillis)
    }

    Column(
        modifier
            .shadow(5.dp, RoundedCornerShape(12.dp))
            .border(2.dp, MnTheme.divider, RoundedCornerShape(12.dp))
            .background(MnTheme.cardBackground, RoundedCornerShape(12.dp))
            .clickable(onClick = onClick),
    ) {
        Text(
            note.content.ifBlank { note.title },
            color = MnTheme.textSecondary,
            style = MaterialTheme.typography.bodyMedium,
            maxLines = 5,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .height(120.dp)
                .padding(14.dp),
        )
        Row(
            Modifier
                .fillMaxWidth()
                .border(1.dp, MnTheme.divider)
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                dateLabel,
                style = MaterialTheme.typography.labelSmall,
                color = MnTheme.textSecondary,
            )
            Spacer(Modifier.weight(1f))
            Text(
                note.title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = MnTheme.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.weight(1f))
            Text(
                stringResource(R.string.read),
                style = MaterialTheme.typography.labelSmall,
                color = MnTheme.textSecondary,
            )
            Spacer(Modifier.width(2.dp))
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = MnTheme.textPrimary,
                modifier = Modifier.size(16.dp),
            )
        }
    }
}

// MARK: - Add Note

@Composable
private fun AddNoteButton(onClick: () -> Unit, enabled: Boolean = true, modifier: Modifier = Modifier) {
    // iOS NoteMenu.addNoteButton: `.font(.headline)` in a 40pt frame plus 5pt
    // padding (50pt tall), a capsule with a gray-0.3 shadow and a 1pt
    // `dividerColor` hairline.
    Row(
        modifier
            .height(50.dp)
            .shadow(8.dp, CircleShape)
            .background(MnTheme.cardBackground, CircleShape)
            .border(1.dp, MnTheme.divider, CircleShape)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 15.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.add_note),
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = MnTheme.textPrimary,
        )
    }
}

// MARK: - Previews

@Preview(name = "Note menu")
@Composable
private fun NoteMenuPreview() {
    val sample = listOf(
        NoteListItem(NoteId("1"), "Morning pages", "Breathe in, breathe out.\nToday the light came early.", 1_700_000_000_000),
        NoteListItem(NoteId("2"), "Gratitude", "Warm tea, quiet room.", 1_690_000_000_000),
    )
    Column(Modifier.background(MnTheme.background)) {
        NotesSearchBar(query = "", onQueryChange = {})
        sample.forEach { NoteCard(note = it, onClick = {}) }
    }
}