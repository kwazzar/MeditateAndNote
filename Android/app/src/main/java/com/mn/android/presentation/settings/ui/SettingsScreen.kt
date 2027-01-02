package com.mn.android.presentation.settings.ui

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.text.format.DateFormat
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material.icons.filled.WavingHand
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.core.content.FileProvider
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.io.File

import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat

import com.mn.android.R
import com.mn.android.application.container.AppContainer
import com.mn.android.domain.settings.AppLanguage
import com.mn.android.domain.settings.ReminderSettings
import com.mn.android.infrastructure.persistence.local.settings.AppLocaleStore
import com.mn.android.presentation.settings.viewmodel.SettingsViewModel

import com.mn.android.application.subscription.SubscriptionScope
import com.mn.android.domain.subscription.Entitlement
import com.mn.android.domain.subscription.SubscriptionStatus

import com.mn.android.presentation.theme.ui.LocalMnThemeManager
import com.mn.android.presentation.theme.ui.MnBackButton
import com.mn.android.presentation.theme.ui.MnBackground
import com.mn.android.presentation.theme.ui.MnTheme
import android.Manifest
import android.content.pm.PackageManager

/** Mirrors the iOS weekdaySymbols order: index = weekday - 1, Sunday = 1. */
private val weekdaySymbols = listOf("Su", "Mo", "Tu", "We", "Th", "Fr", "Sa")

// The /latest/download/ form always resolves to the newest release, so there is
// nothing to bump per release. Keep the asset filename (app-release.apk) stable.
// Replace with a Play/App Store link when one exists.
private const val AppDownloadUrl =
    "https://github.com/kwazzar/MeditateAndNote/releases/latest/download/app-release.apk"

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    onBack: () -> Unit,
    onShowOnboarding: () -> Unit,
    onShowPaywall: () -> Unit,
    onOpenLibrary: () -> Unit,
    viewModel: SettingsViewModel = AppContainer.makeSettingsViewModel(LocalContext.current),
) {
    val context = LocalContext.current

    // The entitlement decides which themes and animation styles are locked,
    // so the settings screen has to re-read it when it changes.
    val subscriptionManager = remember(context) { SubscriptionScope.manager(context) }
    val status by subscriptionManager.status.collectAsStateWithLifecycle()
    val isPro = status.isActive(Entitlement.PRO)
    val bypassPro by subscriptionManager.debugBypassPro.collectAsStateWithLifecycle()

    // The theme has one observable owner, the same manager the whole tree
    // reads colors from — no second copy in the ViewModel to drift from it.
    val themeManager = LocalMnThemeManager.current

    // Observe the VM's state flows
    val enabled by viewModel.enabled.collectAsStateWithLifecycle()
    val hour by viewModel.hour.collectAsStateWithLifecycle()
    val minute by viewModel.minute.collectAsStateWithLifecycle()
    val weekdays by viewModel.weekdays.collectAsStateWithLifecycle()
    val volume by viewModel.volume.collectAsStateWithLifecycle()
    val animationStyle by viewModel.animationStyle.collectAsStateWithLifecycle()
    var showTimePicker by remember { mutableStateOf(false) }
    val shareScope = rememberCoroutineScope()


    val hasPermission =
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    var permissionRequested by remember { mutableStateOf(false) }

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { }

    fun save() {
        viewModel.setEnabled(enabled)
    }

    Box(Modifier.fillMaxSize()) {
        MnBackground()
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            // iOS Settings header: the shared back chevron, centred title.
            Box(Modifier.fillMaxWidth().height(40.dp)) {
                MnBackButton(onClick = onBack, modifier = Modifier.align(Alignment.CenterStart))
                Text(
                    stringResource(R.string.settings),
                    color = MnTheme.textPrimary,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                // Reminders
                SectionCard {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SectionHeader(stringResource(R.string.reminders), Icons.Filled.Notifications, Modifier.weight(1f))
                        Switch(
                            checked = enabled,
                            onCheckedChange = { newValue ->
                                if (newValue && !hasPermission) {
                                    permissionRequested = true
                                    permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                }
                                viewModel.setEnabled(newValue)
                            },
                            colors = SwitchDefaults.colors(
                                checkedTrackColor = MnTheme.streakActiveMeditation,
                                checkedThumbColor = MnTheme.buttonText,
                            ),
                        )
                    }

                    if (enabled) {
                        Spacer(Modifier.height(12.dp))
                        Row(
                            Modifier.fillMaxWidth().clickable { showTimePicker = true },
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                stringResource(R.string.reminder_time),
                                color = MnTheme.textSecondary,
                                style = MaterialTheme.typography.labelLarge,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                String.format("%02d:%02d", hour, minute),
                                color = MnTheme.textPrimary,
                                style = MaterialTheme.typography.titleMedium,
                            )
                        }
                        Spacer(Modifier.height(12.dp))
                        Text(
                            stringResource(R.string.repeat_on),
                            color = MnTheme.textSecondary,
                            style = MaterialTheme.typography.labelLarge,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            (1..7).forEach { weekday ->
                                WeekdayChip(
                                    label = weekdaySymbols[weekday - 1],
                                    selected = weekday in weekdays,
                                    onClick = {
                                        viewModel.toggleWeekday(weekday)
                                    },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                        if (!hasPermission && permissionRequested) {
                            Spacer(Modifier.height(12.dp))
                            PermissionBanner(
                                onAllow = {
                                    if (shouldShowDenied(context)) {
                                        permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                    } else {
                                        openAppSettings(context)
                                    }
                                },
                            )
                        }
                    }
                }

                SubscriptionSection(isPro = isPro, onShowPaywall = onShowPaywall)
                AnimationSection(
                    isPro = isPro,
                    onShowPaywall = onShowPaywall,
                    animationStyle = animationStyle,
                    onAnimationStyleChange = viewModel::setAnimationStyle,
                )
                ThemeSection(
                    isPro = isPro,
                    onShowPaywall = onShowPaywall,
                    themeSelection = themeManager.theme,
                    // One write path: `select` moves the state every
                    // MnTheme.* color reads and persists it through the
                    // store — the same shape as iOS `themeManager.select`.
                    onThemeSelectionChange = themeManager::select,
                )
                VolumeSection(
                    volume = volume,
                    onVolumeChange = viewModel::setVolume,
                )
                AIDraftSettingsSection()

                LanguageSection(
                    context = context,
                    onLanguageChange = { lang ->
                        AppLocaleStore.set(context, lang)
                    },
                )

                // "Library" opens the reading list: iOS keeps it out of the tab
                // bar, so it lives here as a row that pushes the library screen.
                SectionCard {
                    Row(
                        Modifier.fillMaxWidth().clickable(onClick = onOpenLibrary),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.AutoMirrored.Filled.MenuBook,
                            contentDescription = null,
                            tint = MnTheme.streakActiveMeditation,
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                stringResource(R.string.library),
                                color = MnTheme.textPrimary,
                                style = MaterialTheme.typography.bodyLarge,
                            )
                            Text(
                                stringResource(R.string.library_hint),
                                color = MnTheme.textSecondary,
                                style = MaterialTheme.typography.bodySmall,
                            )
                        }
                    }
                }

                // "Share app": sends the installed APK itself through the
                // system share sheet (Telegram, e-mail, Bluetooth, …).
                SectionCard {
                    Row(
                        Modifier.fillMaxWidth().clickable {
                            shareScope.launch {
                                val uri = withContext(Dispatchers.IO) {
                                    runCatching {
                                        val versionName = context.packageManager
                                            .getPackageInfo(context.packageName, 0).versionName
                                        val dir = File(context.cacheDir, "shared").apply { mkdirs() }
                                        val apk = File(dir, "MeditateAndNote-$versionName.apk")
                                        val source = File(
                                            context.packageManager
                                                .getApplicationInfo(context.packageName, 0).sourceDir,
                                        )
                                        source.copyTo(apk, overwrite = true)
                                        FileProvider.getUriForFile(
                                            context,
                                            "${context.packageName}.fileprovider",
                                            apk,
                                        )
                                    }.getOrNull()
                                }
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "application/vnd.android.package-archive"
                                    if (uri != null) {
                                        putExtra(Intent.EXTRA_STREAM, uri)
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    } else {
                                        type = "text/plain"
                                    }
                                    putExtra(
                                        Intent.EXTRA_TEXT,
                                        context.getString(R.string.share_app_message, AppDownloadUrl),
                                    )
                                }
                                context.startActivity(
                                    Intent.createChooser(intent, context.getString(R.string.share_app)),
                                )
                            }
                        },
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.Share,
                            contentDescription = null,
                            tint = MnTheme.streakActiveMeditation,
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                stringResource(R.string.share_app),
                                color = MnTheme.textPrimary,
                                style = MaterialTheme.typography.bodyLarge,
                            )
                            Text(
                                stringResource(R.string.share_app_hint),
                                color = MnTheme.textSecondary,
                                style = MaterialTheme.typography.bodySmall,
                            )
                        }
                    }
                }

                if (isDebuggable(context)) {
                    SectionCard {
                        Row(
                            Modifier.fillMaxWidth().clickable(onClick = onShowOnboarding),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(
                                Icons.Filled.WavingHand,
                                contentDescription = null,
                                tint = MnTheme.streakActiveMeditation,
                            )
                            Spacer(Modifier.width(12.dp))
                            Text(
                                stringResource(R.string.show_onboarding_again),
                                color = MnTheme.textPrimary,
                                style = MaterialTheme.typography.bodyLarge,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                Icons.Filled.Build,
                                contentDescription = null,
                                tint = MnTheme.textSecondary,
                                modifier = Modifier.size(16.dp),
                            )
                        }

                        Spacer(Modifier.height(12.dp))
                        HorizontalDivider(color = MnTheme.divider)
                        Spacer(Modifier.height(12.dp))

                        // Debug-only: pro without a purchase, so the paid features
                        // can be checked without buying anything.
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                Icons.Filled.WorkspacePremium,
                                contentDescription = null,
                                tint = MnTheme.streakActiveMeditation,
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    stringResource(R.string.paywall_bypass),
                                    color = MnTheme.textPrimary,
                                    style = MaterialTheme.typography.bodyLarge,
                                )
                                Text(
                                    stringResource(R.string.paywall_bypass_hint),
                                    color = MnTheme.textSecondary,
                                    style = MaterialTheme.typography.bodySmall,
                                )
                            }
                            Switch(
                                checked = bypassPro,
                                onCheckedChange = { subscriptionManager.setDebugBypassPro(it) },
                                colors = SwitchDefaults.colors(
                                    checkedTrackColor = MnTheme.streakActiveMeditation,
                                    checkedThumbColor = MnTheme.buttonText,
                                ),
                            )
                        }
                    }
                }
            }
        }
    }

    if (showTimePicker) {
        val timeState = rememberTimePickerState(initialHour = hour, initialMinute = minute, is24Hour = DateFormat.is24HourFormat(context))
        AlertDialog(
            onDismissRequest = { showTimePicker = false },
            containerColor = MnTheme.background,
            title = { Text(stringResource(R.string.reminder_time), color = MnTheme.textPrimary) },
            text = { TimePicker(state = timeState) },
            confirmButton = {
                TextButton(onClick = {
                    viewModel.setTime(timeState.hour, timeState.minute)
                    showTimePicker = false
                }) {
                    Text(stringResource(R.string.ok), color = MnTheme.streakActiveMeditation)
                }
            },
            dismissButton = {
                TextButton(onClick = { showTimePicker = false }) {
                    Text(stringResource(R.string.cancel), color = MnTheme.textSecondary)
                }
            },
        )
    }
}

@Composable
internal fun SectionCard(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxWidth()
            .background(MnTheme.cardBackground, RoundedCornerShape(16.dp))
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        content = content,
    )
}

@Composable
internal fun SectionHeader(title: String, icon: ImageVector, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = MnTheme.streakActiveMeditation, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(8.dp))
        Text(title, color = MnTheme.textPrimary, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun WeekdayChip(label: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Text(
        label,
        color = if (selected) MnTheme.buttonText else MnTheme.textSecondary,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
        modifier = modifier
            .background(
                if (selected) MnTheme.streakActiveMeditation else MnTheme.divider,
                RoundedCornerShape(8.dp),
            )
            .clickable(onClick = onClick)
            .padding(vertical = 8.dp),
    )
}

@Composable
internal fun PermissionBanner(onAllow: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.Notifications, contentDescription = null, tint = MnTheme.streakIndicator, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(8.dp))
        Text(
            stringResource(R.string.allow_notifications_message),
            color = MnTheme.textSecondary,
            style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(8.dp))
        Button(
            onClick = onAllow,
            colors = ButtonDefaults.buttonColors(containerColor = MnTheme.streakActiveMeditation),
        ) {
            Text(stringResource(R.string.allow), color = MnTheme.buttonText)
        }
    }
}


private fun isDebuggable(context: android.content.Context): Boolean =
    (context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0

private fun shouldShowDenied(context: android.content.Context): Boolean {
    val activity = context as? android.app.Activity ?: return true
    return android.os.Build.VERSION.SDK_INT < 23 ||
        activity.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
}

private fun openAppSettings(context: android.content.Context) {
    context.startActivity(
        Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        )
    )
}