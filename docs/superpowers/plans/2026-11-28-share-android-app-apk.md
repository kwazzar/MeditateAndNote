# Share the Android app — APK release + share row — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Android Settings gets a "Share app" row that sends a link from which another person can download and install the app.

**Architecture:** The link is a GitHub Release asset of this public repo. The APK is release-signed with a keystore kept outside the repo; no store, no backend, no new hosting.

**Tech Stack:** Kotlin + Jetpack Compose (Material 3), Android Gradle Plugin, `gh` CLI.

**Spec:** `docs/superpowers/specs/2026-11-28-share-android-app-apk-design.md`

## Global Constraints

- Keystore and passwords never enter the repo; props live in `~/.gradle/gradle.properties` (README § Signing the Android release).
- The shared link is exactly `https://github.com/kwazzar/MeditateAndNote/releases/download/v0.1.0/app-release.apk`.
- RevenueCat key stays empty in this APK → paywall reports "subscriptions unavailable" instead of crashing.
- Android only: no iOS share row (non-goal).
- After modifying Android code, run `graphify update .` inside `Android/`.
- Commits follow repo style: `feat(android): ...`.
- `assembleRelease` may need the Swift toolchain/JNI build (`Scripts/build-android.sh` already handles it); run Gradle from `Android/`.

## Review Focus

1. **Tapping the row where no app can handle an `ACTION_SEND` text share** — must not crash; the chooser shows "no apps can perform this action" and cancels cleanly. Pinned by Task 3, step 5 (install + tap).
2. **Wrong or stale URL** — a friend gets a 404. Pinned by Task 3, step 4 (`curl` returns 200 after redirects) and by the exact constant from Task 2.
3. **Release APK missing the share row** — first users could not share at all. Pinned by Task 3, step 5 (the row is present in the *release* install, not just debug).
4. **Keystore loss** — later Play updates become impossible without Google's upload-key reset. Mitigated by Task 1, step 2: keystore lives at `~/.keys/meditate-and-note-release.jks` and nothing in the plan deletes or moves it.
5. **Tag/version drift** — future releases rename the tag and the URL must be bumped with it. Pinned by the `shortcut:` comment written in Task 2, step 2.

---

### Task 1: Release signing key (keystore + gradle props)

**Files:**
- Create: `~/.keys/meditate-and-note-release.jks` (outside the repo — never committed)
- Modify: `~/.gradle/gradle.properties` (user home — never committed)

**Interfaces:**
- Consumes: the `release` signing config in `Android/app/build.gradle.kts` (added in commit `73d159b`) which reads `releaseStoreFile`, `releaseStorePassword`, `releaseKeyAlias`, `releaseKeyPassword` as gradle properties.
- Produces: a `./gradlew :app:assembleRelease` run that yields a signed APK (`app-release.apk`, not `app-release-unsigned.apk`).

- [ ] **Step 1: Create the keystore**

Run: `mkdir -p ~/.keys && keytool -genkeypair -v -storetype JKS -keystore ~/.keys/meditate-and-note-release.jks -alias meditateandnote -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=MeditateAndNote, O=kwazzar"`
Expected: prompts for the store/key password and writes the file to `~/.keys/`. Choose a strong password and keep it in your password manager.

- [ ] **Step 2: Add the four props to `~/.gradle/gradle.properties`**

```properties
releaseStoreFile=/Users/<you>/.keys/meditate-and-note-release.jks
releaseStorePassword=<the password from step 1>
releaseKeyAlias=meditateandnote
releaseKeyPassword=<the password from step 1>
```
Expected: `cat ~/.gradle/gradle.properties` shows all four; verify the path is absolute (relative paths break the daemon).

- [ ] **Step 3: Build a release APK to prove signing works**

Run: `cd Android && ./gradlew :app:assembleRelease`
Expected: BUILD SUCCESSFUL; output at `Android/app/build/outputs/apk/release/app-release.apk` (no `-unsigned` suffix).

- [ ] **Step 4: Verify the signature**

Run: `apksigner verify --print-certs Android/app/build/outputs/apk/release/app-release.apk`
Expected: prints `Signer #1 certificate DN: CN=MeditateAndNote, O=kwazzar`.

This APK is a throwaway proof — the final one is built in Task 3. No commit (nothing in the repo changed).

---

### Task 2: "Share app" row in Android Settings

**Files:**
- Modify: `Android/app/src/main/res/values/strings.xml` (add three strings next to the `settings` entries, ~line 16)
- Modify: `Android/app/src/main/java/com/mn/android/presentation/settings/ui/SettingsScreen.kt` (add the row + the URL constant)

**Interfaces:**
- Consumes: `SectionCard`, `SectionHeader`, `MnTheme` from the same file; `Icons.Filled.Share` from `material-icons-extended` (already a dependency).
- Produces: a settings row that starts `Intent.createChooser` with `ACTION_SEND`, `type = "text/plain"` and `EXTRA_TEXT = context.getString(R.string.share_app_message, AppDownloadUrl)`.
- Produces (for Task 3): the private constant `AppDownloadUrl` at file scope.

- [ ] **Step 1: Add the strings**

```xml
<string name="share_app">Share app</string>
<string name="share_app_hint">Send the app to a friend</string>
<string name="share_app_message">Try MeditateAndNote — download it here: %1$s</string>
```
Expected: three entries named exactly `share_app`, `share_app_hint`, `share_app_message`.

- [ ] **Step 2: Add the URL constant**

At file scope in `SettingsScreen.kt`:

```kotlin
// shortcut: hardcoded GitHub Release URL — bump it (and the release tag) whenever
// a new APK is published; replace with a Play/App Store link when one exists.
private const val AppDownloadUrl =
    "https://github.com/kwazzar/MeditateAndNote/releases/download/v0.1.0/app-release.apk"
```
Expected: constant is file-private; URL matches the Global Constraints character for character.

- [ ] **Step 3: Add the share row**

A `SectionCard` in the scrolling `Column`, placed after `AIDraftSettingsSection()` and before the `if (isDebuggable(context))` dev card: a `Row(Modifier.fillMaxWidth().clickable { ... })` with `Icons.Filled.Share` tinted `MnTheme.streakActiveMeditation`, a `Column` holding `share_app` (bodyLarge) and `share_app_hint` (bodySmall, textSecondary), and `stringResource(R.string.share_app)` as the chooser title. The click handler starts `Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, context.getString(R.string.share_app_message, AppDownloadUrl)) }, context.getString(R.string.share_app))` via `context.startActivity`. Import `androidx.compose.material.icons.filled.Share` (`android.content.Intent` is already imported).
Expected: row renders like the other cards (16.dp corner, 20.dp padding); chooser title uses the localized string.

- [ ] **Step 4: Verify the build**

Run: `cd Android && ./gradlew :app:assembleDebug`
Expected: BUILD SUCCESSFUL (no missing imports, strings resolve).

- [ ] **Step 5: Commit and refresh the graph**

```bash
git add Android/app/src/main/res/values/strings.xml \
        Android/app/src/main/java/com/mn/android/presentation/settings/ui/SettingsScreen.kt \
        docs/superpowers/specs/2026-11-28-share-android-app-apk-design.md \
        docs/superpowers/plans/2026-11-28-share-android-app-apk.md
git commit -m "feat(android): add a share row that sends the app download link"
cd Android && graphify update .
```

---

### Task 3: Publish the APK as the v0.1.0 release

**Files:**
- Create: GitHub Release `v0.1.0` on `kwazzar/MeditateAndNote` with asset `app-release.apk`
- Read: `Android/app/build/outputs/apk/release/app-release.apk` (fresh build from Task 2's code)

**Interfaces:**
- Consumes: signing from Task 1; the share row from Task 2.
- Produces: the public asset URL pinned in Global Constraints.

- [ ] **Step 1: Check gh auth**

Run: `gh auth status`
Expected: logged in to `github.com`. If not, stop and ask the user to run `gh auth login` — this is the one manual step that cannot be automated.

- [ ] **Step 2: Build the final release APK**

Run: `cd Android && ./gradlew :app:assembleRelease`
Expected: BUILD SUCCESSFUL and `app-release.apk` (not `-unsigned`) — this build includes the Task 2 share row.

- [ ] **Step 3: Create the release**

Run: `gh release create v0.1.0 Android/app/build/outputs/apk/release/app-release.apk --title "v0.1.0" --notes "First public build, shared outside the stores. Download the APK, open it, and allow installing from your browser when Android asks."`
Expected: a release URL printed; the asset appears on the release page.

- [ ] **Step 4: Verify the link resolves**

Run: `curl -sIL -o /dev/null -w "%{http_code}\n" https://github.com/kwazzar/MeditateAndNote/releases/download/v0.1.0/app-release.apk`
Expected: final status `200`.

- [ ] **Step 5: Install the release APK on a device and tap the row**

Run: `adb devices` (needs one device connected — if none, stop and ask the user), then
`adb install -r Android/app/build/outputs/apk/release/app-release.apk`, open the app → Settings → "Share app".
Expected: the chooser opens; the share text is `Try MeditateAndNote — download it here: https://github.com/kwazzar/MeditateAndNote/releases/download/v0.1.0/app-release.apk`; cancelling returns to Settings without a crash.

## Done

All steps checked, release URL live, share row verified in the release build — the original request is complete: Settings → Share app sends the link, and the link downloads the app.