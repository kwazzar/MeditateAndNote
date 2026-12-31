package com.mn.android

import android.app.Activity
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Article
import androidx.compose.material.icons.outlined.Eco
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.mn.android.R
import com.mn.android.application.container.AppContainer
import com.mn.android.application.subscription.EntitlementSource
import com.mn.android.application.subscription.SubscriptionScope
import com.mn.android.domain.subscription.Entitlement
import com.mn.android.domain.theme.model.MainTheme
import com.mn.android.data.AIDraftQuotaCounter
import com.mn.android.data.AIDraftSessionStorage
import com.mn.android.data.AIDraftSettingsStore
import com.mn.android.data.NoteBlobStore
import com.mn.android.data.NoteInsightBlobStore
import com.mn.android.data.SessionBlobStore
import com.mn.android.infrastructure.persistence.local.settings.OnboardingStore
import com.mn.android.data.StreakSnapshotStore
import com.mn.android.domain.settings.AnimationStyle
import com.mn.android.infrastructure.analytics.AppAnalytics
import com.mn.android.infrastructure.platform.billing.BillingActivity
import com.mn.android.presentation.home.ui.HomeScreen
import com.mn.android.presentation.launch.ui.LoadingScreen
import com.mn.android.presentation.settings.ui.SettingsScreen
import com.mn.android.presentation.meditate.ui.BreathingScreen
import com.mn.android.presentation.meditate.ui.MeditateSelectScreen
import com.mn.android.presentation.notes.ui.NoteEditorScreen
import com.mn.android.data.BookBlobStore
import com.mn.android.data.BookmarkBlobStore
import com.mn.android.infrastructure.persistence.local.reader.ReaderSettingsImpl
import com.mn.android.presentation.notes.ui.NoteMenuScreen
import com.mn.android.presentation.reading.ui.LibraryScreen
import com.mn.android.presentation.reading.ui.documentName
import com.mn.android.presentation.reading.ui.ReaderScreen
import com.mn.android.presentation.onboarding.ui.OnboardingScreen
import com.mn.android.presentation.paywall.ui.PaywallScreen
import com.mn.android.presentation.streak.ui.StreakDetailScreen
import com.mn.android.presentation.theme.ui.MnBackground
import com.mn.android.presentation.theme.ui.MnThemeProvider
import com.mn.android.presentation.theme.ui.MnTheme
import com.mn.android.presentation.theme.ui.rememberMnThemeManager

/**
 * Application shell: the navigation graph, and the start destination switch
 * driven by the completed-onboarding flag.
 *
 * This is the launcher now. `MetricsActivity` stays in the manifest without a
 * LAUNCHER filter so the device probes keep starting over `adb shell am start`
 * while the app itself opens on the real flow.
 *
 * Screens live in the graph rather than in an `if` chain because Navigation
 * Compose is where this project is going anyway — see the Router item in
 * ANDROID_PORT_PLAN Phase 4. Two destinations do not need it, but rewriting the
 * shell once more when the third screen lands would cost more than the graph
 * does.
 */
class MainActivity : ComponentActivity() {

    override fun attachBaseContext(newBase: android.content.Context) {
        super.attachBaseContext(com.mn.android.infrastructure.persistence.local.settings.AppLocale.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The Play billing sheet needs a foreground activity.
        BillingActivity.current = this

        setContent {
            val themeManager = rememberMnThemeManager()
            val context = LocalContext.current

            // The entitlement is refreshed once per launch: the cached status
            // is only a fast path, the billing provider decides. A failure
            // keeps the last known status - it never grants anything on its
            // own.
            //
            // The premium theme and animation style are clamped against this
            // authoritative result - never the cached status the manager
            // starts with. A cold cache used to clamp at first composition
            // and overwrite the stored premium pick, so a paying user
            // relaunching the app lost the theme until they picked it again.
            // iOS clamps at init against RevenueCat's synchronous cache and
            // persists only on a real revoke; the manager's construction
            // clamp here is display-only, so a genuine lapse still reaches
            // the store.
            LaunchedEffect(Unit) {
                val status = runCatching {
                    SubscriptionScope.manager(context).refresh()
                }.getOrNull() ?: return@LaunchedEffect
                if (status.isActive(Entitlement.PRO)) {
                    // The construction clamp was display-only: the stored
                    // premium pick is legal again - restore it rather than
                    // wait for a relaunch. Reads the store, so a pick made
                    // during the refresh window is not clobbered.
                    themeManager.select(AppContainer.getThemeSelection(context).selected)
                } else {
                    // A revoked entitlement takes the premium theme and the
                    // premium animation style with it, the runtime clamp iOS
                    // does on `.subscriptionChanged`.
                    if (themeManager.theme.isPremium) themeManager.select(MainTheme.DARK_ZEN)
                    val animationStyle = AppContainer.getAnimationStyle(context)
                    if (animationStyle.style.isPremium) {
                        animationStyle.style = AnimationStyle.PATH
                    }
                }
            }

            MaterialTheme(
                colorScheme = if (themeManager.theme.isDark) darkColorScheme() else lightColorScheme(),
            ) {
                MnThemeProvider(themeManager) {
                    // System-bar icon appearance follows the theme: light icons on
                    // dark themes, dark icons on light ones. Re-applied per theme
                    // switch; scrim is transparent so the root background shows.
                    val colors = MnTheme.colors
                    LaunchedEffect(colors.isDark) {
                        enableEdgeToEdge(
                            statusBarStyle = systemBarStyle(colors.isDark),
                            navigationBarStyle = systemBarStyle(colors.isDark),
                        )
                    }
                    MnNav()
                }
            }
        }
    }

    override fun onDestroy() {
        if (BillingActivity.current === this) BillingActivity.current = null
        super.onDestroy()
    }
}

private fun systemBarStyle(isDark: Boolean): SystemBarStyle =
    if (isDark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
    else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)

@Composable
private fun MnNav() {
    // Configured before the first read: the flag picks the start destination,
    // so it has to be resolvable the moment the graph is built. The streak
    // and note stores need the same injection — home and the notes tab read
    // them on first composition, and an unconfigured store reads as
    // "no data yet".
    OnboardingStore.configure(LocalContext.current)
    StreakSnapshotStore.configure(LocalContext.current)
    NoteBlobStore.configure(LocalContext.current)
    AIDraftSettingsStore.configure(LocalContext.current)
    AIDraftQuotaCounter.configure(LocalContext.current)
    AIDraftSessionStorage.configure(LocalContext.current)
    NoteInsightBlobStore.configure(LocalContext.current)
    SessionBlobStore.configure(LocalContext.current)
    BookmarkBlobStore.configure(LocalContext.current)
    // The preference stores the app needs before the first screen asks.
    AppContainer.getReminderSettings(LocalContext.current)
    AppContainer.getMeditationSelection(LocalContext.current)
    AppContainer.getSoundVolume(LocalContext.current)
    AppContainer.getSoundPlayer(LocalContext.current)
    AppContainer.getAnimationStyle(LocalContext.current)
    AppContainer.getThemeSelection(LocalContext.current)
    // The Swift AI-draft bridge asks for the entitlement through this source.
    EntitlementSource.configure(LocalContext.current)
    // Re-assert the pending reminder alarms on every launch: idempotent, and
    // covers anything the boot receiver missed (e.g. updated app process).
    AppContainer.getReminderScheduler(LocalContext.current).reschedule()

    val navController = rememberNavController()
    val startDestination =
        if (OnboardingStore.hasCompletedOnboarding) "home" else "onboarding"

    // A book file opened from the file manager (transferred over USB, then
    // tapped): import it into the library and open it in the reader.
    val context = LocalContext.current
    BookBlobStore.configure(context)
    val bookRepository = AppContainer.getBookRepository(context)
    LaunchedEffect(context) {
        val uri = (context as? Activity)?.intent?.data ?: return@LaunchedEffect
        val imported = withContext(Dispatchers.IO) {
            runCatching {
                val name = documentName(context, uri)
                val content = context.contentResolver.openInputStream(uri)
                    ?: error("cannot read picked file")
                bookRepository.importDocument(name, content).getOrThrow()
            }.getOrNull()
        }
        if (imported != null) {
            // `book_imported` is published by the repository, next to the write.
            navController.navigate("reader/${imported.id.value}")
        }
    }

    // Launch loader: shown over onboarding/tabs for 1800 ms, then fades out —
    // mirrors `RootContainer.scheduleLaunchDismissal` on iOS.
    var showsLaunch by remember { mutableStateOf(true) }
    LaunchedEffect(Unit) {
        delay(1800)
        showsLaunch = false
    }

    val backStackEntry by navController.currentBackStackEntryAsState()
    val currentRoute = backStackEntry?.destination?.route

    LaunchedEffect(currentRoute) {
        currentRoute?.let { AppAnalytics.screen(analyticsScreenName(it)) }
    }

    Box(Modifier.fillMaxSize()) {
        // The theme's gradient is the window-wide backdrop, like iOS
        // `RootContainer`: every screen's own MnBackground() sits on top of
        // it, and the areas Compose doesn't cover — the gesture zone behind
        // the floating tab bar — show the gradient too. With a Scaffold
        // container here instead, that zone showed `gradient.first()` flat
        // (cream on softDawn, mint on breathing) under a gradient screen.
        MnBackground()
        Scaffold(
        containerColor = Color.Transparent,
        // The tab bar reserves the navigation bar inset itself, so the tab
        // routes must not reserve it a second time — otherwise the content
        // keeps a 34 dp gap above a bar that already floats above the gesture
        // area. The pushed screens keep the inset: nothing else is there to
        // hold their content off the gesture area. The reader is the exception:
        // it is full-bleed by design and manages the system bars itself.
        contentWindowInsets = when {
            currentRoute in TabBarRoutes -> WindowInsets.systemBars.only(
                WindowInsetsSides.Top + WindowInsetsSides.Horizontal,
            )
            currentRoute?.startsWith("reader") == true -> WindowInsets(0)
            else -> WindowInsets.systemBars
        },
        bottomBar = {
            if (currentRoute in TabBarRoutes) {
                MnTabBar(
                    currentRoute = currentRoute,
                    onSelect = { tab ->
                        navController.navigate(tab.route) {
                            popUpTo(navController.graph.findStartDestination().id) {
                                saveState = true
                            }
                            launchSingleTop = true
                            restoreState = true
                        }
                    },
                )
            }
        },
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = startDestination,
            modifier = Modifier.padding(innerPadding),
        ) {
            composable("onboarding") {
                OnboardingScreen(
                    onCompleted = {
                        OnboardingStore.hasCompletedOnboarding = true
                        navController.navigate("home") {
                            popUpTo("onboarding") { inclusive = true }
                        }
                    }
                )
            }
            composable("home") {
                HomeScreen(
                    onMeditate = {
                        // iOS MainView starts the last-picked meditation directly;
                        // the Meditations tab is where you change it.
                        val last = AppContainer.getMeditationSelection(context).lastSelectedId
                        if (last != null) navController.navigate("breathing/$last")
                        else navController.navigate("meditate")
                    },
                    onStreakDetail = { navController.navigate("streakDetail") },
                    onNewNote = { navController.navigate("newNote") },
                    onOpenReflection = { id -> navController.navigate("reflection/$id") },
                )
            }
            composable("notes") {
                NoteMenuScreen(
                    onOpenNote = { id -> navController.navigate("noteDetails/$id") },
                    onAddNote = { navController.navigate("newNote") },
                )
            }
            composable("streakDetail") {
                StreakDetailScreen(
                    onBack = { navController.popBackStack() },
                    onStartMeditation = { navController.navigate("meditate") },
                    onWriteNote = { navController.navigate("newNote") },
                )
            }
            composable("settings") {
                SettingsScreen(
                    onBack = { navController.popBackStack() },
                    onShowOnboarding = {
                        OnboardingStore.hasCompletedOnboarding = false
                        navController.navigate("onboarding")
                    },
                    onShowPaywall = { navController.navigate("paywall") },
                    // iOS keeps the library out of the tab bar; it is a
                    // Settings row there, so it pushes the same screen here.
                    onOpenLibrary = { navController.navigate("library") },
                )
            }
            composable("paywall") {
                PaywallScreen(onClose = { navController.popBackStack() })
            }
            composable("newNote") {
                NoteEditorScreen(
                    noteId = null,
                    onBack = { navController.popBackStack() },
                )
            }
            composable("noteDetails/{noteId}") { backStackEntry ->
                val id = backStackEntry.arguments?.getString("noteId") ?: ""
                NoteEditorScreen(
                    noteId = id,
                    onBack = { navController.popBackStack() },
                )
            }
            // Not a tab on iOS: reached from the Settings "Library" row, and
            // the deep link below (a book file opened from the file manager).
            composable("library") {
                BookBlobStore.configure(LocalContext.current)
                LibraryScreen(
                    onBack = { navController.popBackStack() },
                    onOpenBook = { id -> navController.navigate("reader/$id") },
                )
            }
            composable("reader/{bookId}") { backStackEntry ->
                val id = backStackEntry.arguments?.getString("bookId") ?: ""
                ReaderSettingsImpl.configure(LocalContext.current)
                ReaderScreen(
                    bookId = id,
                    onBack = { navController.popBackStack() },
                )
            }
            composable("meditate") {
                MeditateSelectScreen(
                    onStartMeditation = { id -> navController.navigate("breathing/$id") },
                )
            }
            composable("breathing/{meditationId}") { backStackEntry ->
                val id = backStackEntry.arguments?.getString("meditationId") ?: ""
                BreathingScreen(
                    meditationId = id,
                    onDone = { navController.popBackStack("home", inclusive = false) },
                    onBack = { navController.popBackStack() },
                    // The note replaces the finished session: leaving it goes
                    // home, not back to the "Well Done" screen.
                    onWriteNote = {
                        navController.navigate("newNote") {
                            popUpTo("home") { inclusive = false }
                        }
                    },
                    onGuidedReflection = { snapshot ->
                        navController.navigate(
                            "reflectionNew/${snapshot.sessionId}/${snapshot.meditationId}/" +
                                "${Uri.encode(snapshot.title)}/${Uri.encode(snapshot.category)}/" +
                                "${snapshot.durationSeconds}/${snapshot.completedAtMillis}"
                        )
                    },
                )
            }
            composable("reflection/{conversationId}") { backStackEntry ->
                val id = backStackEntry.arguments?.getString("conversationId")
                com.mn.android.presentation.reflection.ui.ReflectionScreen(
                    conversationId = id,
                    guidedSnapshot = null,
                    onClose = { navController.popBackStack() },
                )
            }
            composable(
                "reflectionNew/{sessionId}/{meditationId}/{title}/{category}/{durationSeconds}/{completedAtMillis}"
            ) { backStackEntry ->
                val args = backStackEntry.arguments
                val snapshot = com.mn.android.domain.reflection.ReflectionSnapshot(
                    sessionId = args?.getString("sessionId").orEmpty(),
                    meditationId = args?.getString("meditationId").orEmpty(),
                    title = Uri.decode(args?.getString("title").orEmpty()),
                    category = Uri.decode(args?.getString("category").orEmpty()),
                    durationSeconds = args?.getString("durationSeconds")?.toDoubleOrNull() ?: 0.0,
                    completedAtMillis = args?.getString("completedAtMillis")?.toLongOrNull() ?: 0L,
                )
                com.mn.android.presentation.reflection.ui.ReflectionScreen(
                    conversationId = null,
                    guidedSnapshot = snapshot,
                    onClose = { navController.popBackStack() },
                )
            }
        }
    }

        AnimatedVisibility(
            visible = showsLaunch,
            enter = fadeIn(),
            exit = fadeOut(tween(450)),
        ) {
            LoadingScreen()
        }
    }
}

/** Bottom-bar tabs, mirroring the iOS `CustomTabBar` order: Notes, Home, Meditations, Settings. */
private data class TabItem(val route: String, val labelResourceId: Int, val icon: ImageVector)

private val TabBarItems = listOf(
    TabItem("notes", R.string.notes, Icons.Filled.Article),
    TabItem("home", R.string.home, Icons.Outlined.Home),
    TabItem("meditate", R.string.meditations, Icons.Outlined.Eco),
    TabItem("settings", R.string.settings, Icons.Outlined.Settings),
)

/** Tab roots only: pushed screens (settings, breathing, editor) go full-screen. */
private val TabBarRoutes = TabBarItems.map { it.route }.toSet()

/** Stable screen names; never include note/book IDs. */
private fun analyticsScreenName(route: String): String = when {
    route.startsWith("noteDetails/") -> "note_details"
    route.startsWith("reader/") -> "reader"
    route.startsWith("breathing/") -> "breathing"
    else -> route
}

/**
 * Port of the iOS `CustomTabBar`: a floating capsule inset from the screen edges,
 * not an M3 `NavigationBar`. The iOS bar is `Capsule().fill(.ultraThinMaterial)`
 * with a shadow; `.ultraThinMaterial` is approximated with `MnTheme.toolbarBackground`
 * (the project's existing material token), and the selected item is a trailing
 * `RoundedRectangle(cornerRadius: 10)` filled with the accent at 12%.
 *
 * iOS paddings: bar `padding(.horizontal, 16)` + `padding(.vertical, 6)`, items
 * `spacing 10`; each item is `VStack(spacing: 4)` of a 22pt semibold icon over a
 * caption label, with its own `padding(.vertical, 6)` / `padding(.horizontal, 16)`.
 */
@Composable
private fun MnTabBar(currentRoute: String?, onSelect: (TabItem) -> Unit) {
    val landscape = LocalConfiguration.current.orientation ==
        android.content.res.Configuration.ORIENTATION_LANDSCAPE
    Box(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .windowInsetsPadding(WindowInsets.navigationBars),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .then(if (landscape) Modifier.width(480.dp).align(Alignment.Center) else Modifier)
                .clip(RoundedCornerShape(100.dp))
                .background(MnTheme.toolbarBackground, RoundedCornerShape(100.dp))
                .shadow(5.dp, RoundedCornerShape(100.dp))
                .border(1.dp, MnTheme.divider, RoundedCornerShape(100.dp))
                .padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            TabBarItems.forEach { tab ->
                val selected = currentRoute == tab.route
                val tint = if (selected) MnTheme.accentColor else MnTheme.textSecondary
                Column(
                    Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(100.dp))
                        .background(
                            if (selected) MnTheme.accentColor.copy(alpha = 0.12f)
                            else Color.Transparent
                        )
                        .clickable { onSelect(tab) }
                        .padding(vertical = 6.dp, horizontal = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        tab.icon,
                        contentDescription = null,
                        tint = tint,
                        modifier = Modifier.size(22.dp),
                    )
                    Text(
                        stringResource(tab.labelResourceId),
                        style = MaterialTheme.typography.labelMedium,
                        color = tint,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

