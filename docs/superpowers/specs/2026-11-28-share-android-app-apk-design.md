# Share the Android app — APK + Share row — Design

Date: 2026-11-28
Status: for approval

## Goal

A user taps "Share app" in Android Settings and sends a link; another person opens
that link, downloads the APK and installs the app. No store, no accounts.

## Non-goals

- iOS share button (no link exists to share on iOS yet).
- Google Play / TestFlight / App Store / landing page.
- Auto-update, CI, release automation.

## Constraints found in the repo

- Repo is **public** (`kwazzar/MeditateAndNote`) → GitHub Releases is free hosting.
- `Android/app/build.gradle.kts` already has a `release` signing config driven by
  gradle properties (`releaseStoreFile`, `releaseStorePassword`, `releaseKeyAlias`,
  `releaseKeyPassword`); no keystore exists in the repo → release builds today are unsigned.
- `versionName = "0.1.0"`, `applicationId = com.mn.android`.
- `gh` CLI is not authenticated; creating the release needs the user's GitHub login.

## Approaches considered

| | Trade-off |
|---|---|
| **A. APK on GitHub Release** (picked) | Free, works today, stable asset URL. Downsides: "unknown app" install warning, manual updates. |
| B. Google Play | Public link needs a new personal account to run a 12-tester × 14-day closed test + production-access application + review (~3–4 weeks, $25). Internal/closed tracks have no shareable public link. |
| C. Static host (Vercel) | Same result as A but costs new deploy/domain work; GitHub already serves it. |

## Parts

1. **Keystore** — generate locally (`keytool`), store outside the repo
   (e.g. `~/.keys/`), passwords via `~/.gradle/gradle.properties` (never committed).
2. **Build** — `./gradlew assembleRelease` with the four signing props →
   signed `app-release.apk`.
3. **Release** — `gh release create v0.1.0 app-release.apk`; shareable asset URL:
   `https://github.com/kwazzar/MeditateAndNote/releases/download/v0.1.0/app-release.apk`.
4. **Share row** — Android Settings (`SettingsScreen.kt` + `strings.xml`): a
   `SectionCard` row with a `Share` icon firing `Intent.ACTION_SEND` ("text/plain")
   with the URL. One comment marking the constant as the single place to swap when
   a Play/App Store link exists.
5. **Verify** — `./gradlew assembleDebug`/`assembleRelease`, then launch on a
   device/emulator and confirm the row opens the chooser with the correct URL.
   `graphify update .` inside `Android/` afterwards.

## Decisions made on the user's behalf (call them out if wrong)

- RevenueCat key stays **empty** in the shared APK (nothing committed anyway):
  the paywall then reports "subscriptions unavailable" instead of crashing. Fine
  for a friend build; becomes real when a store listing exists.
- Release needs `gh auth login` — either the user runs the one command, or we do
  it with their token.

## What's left to the builder

Everything above; no open design questions.