package com.mn.android.presentation.reflection.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import com.mn.android.R
import com.mn.android.application.container.AppContainer
import com.mn.android.domain.reflection.ReflectionErrorKind
import com.mn.android.domain.reflection.ReflectionSnapshot
import com.mn.android.presentation.reflection.viewmodel.ReflectionViewModel
import com.mn.android.presentation.theme.ui.MnBackground
import com.mn.android.presentation.theme.ui.MnTheme

/**
 * Port of the iOS ReflectionView: chat bubbles with a live streaming bubble,
 * composer, editable proposal with save/discard, consent dialog, the
 * conflicting-active card, typed failure with retry, and always-visible
 * Support. All rules live in the ViewModel and Core; this only renders.
 */
@Composable
fun ReflectionScreen(
    conversationId: String?,
    guidedSnapshot: ReflectionSnapshot?,
    onClose: (saved: Boolean) -> Unit,
) {
    val context = LocalContext.current
    val vm: ReflectionViewModel = viewModel(
        factory = androidx.lifecycle.viewmodel.viewModelFactory {
            initializer {
                AppContainer.makeReflectionViewModel(
                    context = context,
                    resumeId = conversationId,
                    guidedSnapshot = guidedSnapshot,
                )
            }
        },
        key = "reflection_${conversationId ?: guidedSnapshot?.sessionId ?: "new"}",
    )
    val state by vm.state.collectAsState()

    LaunchedEffect(state.discarded) {
        if (state.discarded) onClose(false)
    }

    var showSupport by remember { mutableStateOf(false) }
    if (state.crisis || showSupport) {
        CrisisSupportView(onDone = {
            showSupport = false
            vm.dismissCrisis()
        })
        return
    }

    Box(Modifier.fillMaxSize()) {
        MnBackground()
        Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
            Row(
                Modifier.fillMaxWidth().padding(vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(R.string.reflection_title),
                    color = MnTheme.textPrimary,
                    style = MaterialTheme.typography.titleLarge,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { showSupport = true }) {
                    Text(stringResource(R.string.reflection_support))
                }
            }

            when {
                state.isLoading && state.conversation == null && state.conflict == null -> {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
                state.conflict != null -> {
                    ConflictCard(
                        onResume = { vm.resumeConflict() },
                        onStartNew = { vm.discardConflictAndStartNew() },
                    )
                }
                state.conversation != null -> {
                    val conversation = state.conversation!!
                    val listState = rememberLazyListState()
                    LaunchedEffect(conversation.messages.size, state.streamingText) {
                        val count = conversation.messages.size + if (state.streamingText.isNotEmpty()) 1 else 0
                        if (count > 0) listState.animateScrollToItem(count - 1)
                    }
                    LazyColumn(
                        state = listState,
                        modifier = Modifier.weight(1f),
                        contentPadding = PaddingValues(vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        items(conversation.messages, key = { it.id }) { message ->
                            MessageBubble(
                                text = message.text,
                                isUser = message.role == "user",
                            )
                        }
                        if (state.streamingText.isNotEmpty()) {
                            item(key = "streaming") {
                                MessageBubble(text = state.streamingText, isUser = false)
                            }
                        }
                    }

                    if (state.errorKind != null) {
                        ErrorCard(
                            kind = state.errorKind!!,
                            onRetry = { vm.retry() },
                            onDismiss = { vm.dismissError() },
                        )
                        Spacer(Modifier.height(8.dp))
                    }

                    if (state.isProposalMode && !state.saved) {
                        ProposalEditor(
                            text = state.proposalText,
                            isSaving = state.isSaving,
                            onTextChange = { vm.updateProposalText(it) },
                            onSave = { vm.saveProposal() },
                            onDiscard = { vm.discard() },
                        )
                    } else if (state.saved) {
                        SavedCard(onDone = { onClose(true) })
                    } else {
                        Composer(
                            enabled = state.canSend,
                            onSend = { vm.send(it) },
                        )
                    }
                }
                state.errorKind != null -> {
                    ErrorCard(
                        kind = state.errorKind!!,
                        onRetry = { vm.retryLoad() },
                        onDismiss = { vm.dismissError() },
                    )
                }
            }
        }
    }

    if (state.needsConsent) {
        AlertDialog(
            onDismissRequest = { vm.dismissConsent() },
            title = { Text(stringResource(R.string.reflection_consent_title)) },
            text = { Text(stringResource(R.string.reflection_consent_body)) },
            confirmButton = {
                TextButton(onClick = { vm.acknowledgeConsent() }) {
                    Text(stringResource(R.string.reflection_consent_acknowledge))
                }
            },
            dismissButton = {
                TextButton(onClick = { vm.dismissConsent() }) {
                    Text(stringResource(R.string.reflection_discard))
                }
            },
        )
    }
}

@Composable
private fun MessageBubble(text: String, isUser: Boolean) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = if (isUser) Arrangement.End else Arrangement.Start,
    ) {
        Box(
            Modifier
                .clip(RoundedCornerShape(16.dp))
                .background(if (isUser) MnTheme.accentButton else MnTheme.cardBackground)
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Text(
                text,
                color = if (isUser) MnTheme.buttonText else MnTheme.textPrimary,
                style = MaterialTheme.typography.bodyLarge,
            )
        }
    }
}

@Composable
private fun Composer(enabled: Boolean, onSend: (String) -> Unit) {
    var draft by remember { mutableStateOf("") }
    Row(
        Modifier.fillMaxWidth().padding(vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        OutlinedTextField(
            value = draft,
            onValueChange = { draft = it },
            enabled = enabled,
            placeholder = { Text(stringResource(R.string.reflection_input_hint)) },
            modifier = Modifier.weight(1f),
        )
        Button(
            onClick = {
                val text = draft
                draft = ""
                onSend(text)
            },
            enabled = enabled && draft.isNotBlank(),
            colors = ButtonDefaults.buttonColors(containerColor = MnTheme.accentButton),
        ) {
            Text(stringResource(R.string.reflection_send), color = MnTheme.buttonText)
        }
    }
}

@Composable
private fun ProposalEditor(
    text: String,
    isSaving: Boolean,
    onTextChange: (String) -> Unit,
    onSave: () -> Unit,
    onDiscard: () -> Unit,
) {
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
        OutlinedTextField(
            value = text,
            onValueChange = onTextChange,
            enabled = !isSaving,
            modifier = Modifier.fillMaxWidth(),
            minLines = 3,
        )
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = onSave,
                enabled = !isSaving && text.isNotBlank(),
                colors = ButtonDefaults.buttonColors(containerColor = MnTheme.accentButton),
            ) {
                Text(stringResource(R.string.reflection_save), color = MnTheme.buttonText)
            }
            OutlinedButton(onClick = onDiscard, enabled = !isSaving) {
                Text(stringResource(R.string.reflection_discard))
            }
        }
    }
}

@Composable
private fun SavedCard(onDone: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
        Text(
            stringResource(R.string.reflection_saved),
            color = MnTheme.textSecondary,
            style = MaterialTheme.typography.bodyLarge,
        )
        Spacer(Modifier.height(8.dp))
        Button(
            onClick = onDone,
            colors = ButtonDefaults.buttonColors(containerColor = MnTheme.accentButton),
        ) {
            Text(stringResource(R.string.reflection_done), color = MnTheme.buttonText)
        }
    }
}

@Composable
private fun ErrorCard(kind: ReflectionErrorKind, onRetry: () -> Unit, onDismiss: () -> Unit) {
    val message = when (kind) {
        ReflectionErrorKind.UNAVAILABLE -> stringResource(R.string.reflection_error_unavailable)
        ReflectionErrorKind.QUOTA_EXCEEDED -> stringResource(R.string.reflection_error_quota)
        else -> stringResource(R.string.reflection_error_generic)
    }
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(MnTheme.cardBackground)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(message, color = MnTheme.textPrimary, modifier = Modifier.weight(1f))
        TextButton(onClick = onRetry) { Text(stringResource(R.string.reflection_retry)) }
        TextButton(onClick = onDismiss) { Text(stringResource(R.string.close)) }
    }
}

@Composable
private fun ConflictCard(onResume: () -> Unit, onStartNew: () -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(MnTheme.cardBackground)
            .padding(16.dp),
    ) {
        Text(
            stringResource(R.string.reflection_conflict_body),
            color = MnTheme.textPrimary,
            style = MaterialTheme.typography.bodyLarge,
        )
        Spacer(Modifier.height(12.dp))
        Button(
            onClick = onResume,
            colors = ButtonDefaults.buttonColors(containerColor = MnTheme.accentButton),
        ) {
            Text(stringResource(R.string.reflection_resume), color = MnTheme.buttonText)
        }
        Spacer(Modifier.height(8.dp))
        OutlinedButton(onClick = onStartNew) {
            Text(stringResource(R.string.reflection_start_new))
        }
    }
}

@Composable
private fun CrisisSupportView(onDone: () -> Unit) {
    val context = LocalContext.current
    Box(Modifier.fillMaxSize()) {
        MnBackground()
        Column(
            Modifier.fillMaxSize().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text(
                stringResource(R.string.reflection_crisis_body),
                color = MnTheme.textPrimary,
                style = MaterialTheme.typography.bodyLarge,
            )
            Spacer(Modifier.height(16.dp))
            Button(
                onClick = {
                    runCatching {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, Uri.parse("https://findahelpline.com"))
                        )
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = MnTheme.accentButton),
            ) {
                Text(stringResource(R.string.reflection_find_helpline), color = MnTheme.buttonText)
            }
            Spacer(Modifier.height(8.dp))
            TextButton(onClick = onDone) {
                Text(stringResource(R.string.reflection_done))
            }
        }
    }
}
