# Localization (en/uk/ru) + Language Switcher Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Ukrainian and Russian localization to iOS and Android, a persisted in-app language switcher (System / English / Українська / Русский), and make AI prompts/responses follow the selected language.

**Architecture:** iOS uses a String Catalog (`Localizable.xcstrings`) plus an observable `LanguageManager` injected at the app root; Android uses `values-uk`/`values-ru` resources plus a small SharedPreferences locale store that wraps `Context` in `Application`/`Activity` and recreates the activity on change. Shared Swift Core gets an explicit `languageCode` on AI prompts/protocols so both platforms and the JNI bridge ask the model in the same language the UI shows.

**Tech Stack:** SwiftUI (iOS 17.6+, Swift 6), String Catalog, @Observable; Jetpack Compose/Material3, Android resources, SharedPreferences; Swift `MeditateAndNoteCore` + JNI bridge; Node/TS reflection server.

**Spec:** `docs/superpowers/specs/2026-12-30-localization-uk-ru-design.md`

## Global Constraints

- Languages: `en` (fallback), `uk`, `ru`. Default selection is System.
- Do not translate authored content (meditation texts/copy, book titles, book body content).
- No new third-party dependencies on either platform.
- iOS deployment target 17.6; preserve existing `@Observable` / `@Environment(Type.self)` DI style; use `AppContainer` factories for new ViewModels.
- Domain layer must not import `CoreData`/`SwiftUI`/`UIKit`.
- Android minSdk 28, targetSdk 36; Compose `stringResource`/`pluralStringResource` only, no hardcoded user-facing Kotlin strings.
- Preserve all format specifiers (`%1$s`, `%d`, `%lld`, etc.) and plural categories (uk/ru require `one`, `few`, `many`, `other`).
- Every change ends with a build/test run; no "done" without output.

## Review Focus

- **System language other than en/uk/ru** (e.g. Polish/Chinese): UI and AI must fall back to English, never show empty keys or crash.
- **Switching language then reopening app / rotating Android activity**: selection must persist and be applied before first frame; no stale mixed-language screen after `recreate()`.
- **Old persisted AI draft sessions** (JSON without `languageCode`): decoding must not fail; default to `en`.
- **Plural forms** in uk/ru (`1 день / 2 дні / 5 днів`, `1 минута / 2 минуты / 5 минут`): no English plural fallback visible.
- **Format-specifier drift** when translating strings (e.g. missing `%1$s` causes Android `IllegalFormatException` / iOS crash): completeness test must compare keys and placeholders.

---

### Task 1: iOS language infrastructure, switcher, project localization config

**Files:**
- Create: `MeditateAndNote/Localization/AppLanguage.swift`
- Create: `MeditateAndNote/Localization/LanguageManager.swift`
- Create: `MeditateAndNote/Localization/Localizable.xcstrings` (empty catalog; keys added in Task 2)
- Create: `MeditateAndNoteTests/LanguageManagerTests.swift`
- Modify: `MeditateAndNote/MeditateAndNoteApp.swift`
- Modify: `MeditateAndNote/Views/Settings/SettingsView.swift`
- Modify: `MeditateAndNote.xcodeproj/project.pbxproj` (add file refs/build file/resources, `knownRegions = (en, uk, ru)`, app target `SWIFT_EMIT_LOC_STRINGS = YES`)

**Interfaces:**
- Produces: `enum AppLanguage: String, CaseIterable, Identifiable { case system, en, uk, ru }` with `func resolvedCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String`; display names: System localized via catalog key `language_system`, English/Українська/Русский native.
- Produces: `@MainActor @Observable final class LanguageManager` with `static let shared`, `init(defaults: UserDefaults = .standard, preferredLanguages: () -> [String] = { Locale.preferredLanguages })`, `var selection: AppLanguage`, `var resolvedCode: String`, `var locale: Locale`, `var localizedBundle: Bundle` (lproj bundle for resolvedCode or `.main` fallback).
- Produces: `MeditateAndNoteApp` injects `.environment(LanguageManager.shared)` and `.environment(\.locale, languageManager.locale)`; root content keyed on `resolvedCode` so switching reloads localized strings.
- Settings: a `languageSection` card with header key `settings_language`, picker over `AppLanguage.allCases`; selecting updates `languageManager.selection`.

- [ ] **Step 1: Write failing tests** in `LanguageManagerTests.swift`:
  - `testResolvedCodeMapsSystemUkrainianAndRussian`: `uk-UA` → `uk`, `ru-RU` → `ru`, `pl-PL` → `en`.
  - `testSelectionPersistsAndResolvesExplicitLanguage`: setting `.ru` stores `"ru"` under `UserDefaults` key `app.language`; fresh manager resolves `ru`.
  - `testUnknownStoredValueFallsBackToSystem`.
- [ ] **Step 2: Run test to verify failure**: `xcodebuild test -scheme MeditateAndNote -destination 'platform=iOS Simulator,name=iPhone 16' -only-testing:MeditateAndNoteTests/LanguageManagerTests` fails (types missing).
- [ ] **Step 3: Implement `AppLanguage.swift` and `LanguageManager.swift`** per interfaces; register `Localizable.xcstrings` in Resources build phase, set `knownRegions`. Add Settings language card.
- [ ] **Step 4: Verify**: run the same `xcodebuild test ... -only-testing:MeditateAndNoteTests/LanguageManagerTests`; expected PASS. Build app with `xcodebuild build -scheme MeditateAndNote -destination 'platform=iOS Simulator,name=iPhone 16'`.
- [ ] **Step 5: Commit** (`feat(ios): add language manager and settings switcher`).

---

### Task 2: iOS String Catalog extraction, uk/ru translations, non-SwiftUI strings

**Files:**
- Modify: `MeditateAndNote/Localization/Localizable.xcstrings`
- Modify: Swift files with hardcoded user-facing strings outside localized APIs (Views, ViewModels, Services; discovered via grep `Text("`, `Button("`, `navigationTitle("`, `alert(`, `accessibilityLabel(`, `String(format:`)
- Create: `Scripts/check_localizations.py` (key/placeholder parity across en/uk/ru for both `Localizable.xcstrings` and Android `values*/strings.xml`)
- Test: `MeditateAndNoteTests/LocalizationCompletenessTests.swift` (or shell check invoked in verification if XCTest cannot read bundle JSON)

**Interfaces:**
- Catalog keys are the English source strings used by `Text("...")`/`String(localized:)`; each key has `en`, `uk`, `ru` string units and plural variations where source interpolates counts.
- Non-SwiftUI strings use `String(localized: "...", bundle: languageManager.localizedBundle, locale: languageManager.locale)` or `String(format: String(localized: ...), args)`; services taking no manager receive `languageCode` or resolved locale from `LanguageManager.shared` on MainActor / explicit parameter.

- [ ] **Step 1:** Enable catalog extraction and build once; collect all extracted keys plus grep-discovered literals; populate `en` values in `Localizable.xcstrings` (including plural keys and format strings).
- [ ] **Step 2:** Add `uk` and `ru` translations for every key, preserving placeholders, markdown-free plain text, and tone; add plural variations (`one/few/many/other`) for count strings.
- [ ] **Step 3:** Migrate any non-SwiftUI user-facing strings to `String(localized:...)` using the language manager; add `settings_language` / `language_system` keys.
- [ ] **Step 4:** Write `Scripts/check_localizations.py` checking: every en key exists in uk and ru; format specifiers match; Android keys/plurals exist in both locales with required quantities. Run it; expected `OK`.
- [ ] **Step 5:** Build + run unit tests; smoke-run simulator with `-AppleLanguages (uk)` and `(ru)` confirming Settings screen translates.
- [ ] **Step 6: Commit** (`feat(ios): localize UI into Ukrainian and Russian`).

---

### Task 3: Android locale store, context wiring, settings switcher

**Files:**
- Create: `Android/app/src/main/java/com/mn/android/domain/settings/AppLanguage.kt`
- Create: `Android/app/src/main/java/com/mn/android/infrastructure/persistence/local/settings/AppLocale.kt`
- Create: `Android/app/src/test/java/com/mn/android/settings/AppLocaleTest.kt`
- Modify: `Android/app/src/main/java/com/mn/android/MnApplication.kt` (`attachBaseContext`)
- Modify: `Android/app/src/main/java/com/mn/android/MainActivity.kt` (`attachBaseContext`)
- Modify: `Android/app/src/main/java/com/mn/android/presentation/settings/ui/SettingsScreen.kt` (language card with `FilterChip`/radio rows; on select store + `activity.recreate()`)

**Interfaces:**
- Produces: `enum class AppLanguage(val tag: String?, val displayName: String)` = `SYSTEM(null, ...)`, `ENGLISH("en", "English")`, `UKRAINIAN("uk", "Українська")`, `RUSSIAN("ru", "Русский")`.
- Produces: `object AppLocaleStore { fun selected(context: Context): AppLanguage; fun set(context: Context, language: AppLanguage) }` (SharedPreferences key `app_language`).
- Produces: `object AppLocale { fun resolveLanguageCode(selection: AppLanguage, systemLanguage: String = Locale.getDefault().language): String; fun wrap(context: Context, selection: AppLanguage = AppLocaleStore.selected(context)): Context; fun languageCode(context: Context): String }`. Resolution: explicit tag wins; SYSTEM maps `uk*`→`uk`, `ru*`→`ru`, else `en`.
- `AppLocale.wrap` returns a `ContextWrapper` with updated `LocaleList`/`Locale` configuration.

- [ ] **Step 1: Write failing test** `AppLocaleTest.kt`: resolve `uk-UA`→`uk`, `ru-RU`→`ru`, `pl-PL`→`en`; explicit `RUSSIAN`→`ru` regardless of system. (Pure resolver function; no Robolectric.)
- [ ] **Step 2: Run** `./gradlew testDebugUnitTest --tests '*AppLocaleTest*'` in `Android/`; expect failure.
- [ ] **Step 3:** Implement enums/store/context wrapper; override `attachBaseContext` in `MnApplication` and `MainActivity`; add settings language card with keys `settings_language`, `language_system` and application label localized in Task 4.
- [ ] **Step 4:** Run test (`PASS`) and `./gradlew assembleDebug` (`BUILD SUCCESSFUL`).
- [ ] **Step 5: Commit** (`feat(android): add app language store and settings switcher`).

---

### Task 4: Android uk/ru resources, hardcoded-string cleanup, localized app label

**Files:**
- Create: `Android/app/src/main/res/values-uk/strings.xml`
- Create: `Android/app/src/main/res/values-ru/strings.xml`
- Modify: `Android/app/src/main/res/values/strings.xml` (add missing keys, e.g. `settings_language`, `language_system`, `app_name`)
- Modify: `Android/app/src/main/AndroidManifest.xml` (`android:label="@string/app_name"`)
- Modify: Kotlin files with hardcoded UI text (e.g. `weekdaySymbols` in `SettingsScreen.kt`; any found by grep for quoted UI strings / `stringResource` gaps)

**Interfaces:**
- Both locale files contain every `string`/`plurals` key from `values/strings.xml`; plurals have `one/few/many/other` for uk/ru and `one/other` for en.

- [ ] **Step 1:** Audit hardcoded Kotlin UI strings (quoted text passed to `Text`/`Toast`/dialogs/accessibility/content descriptions, weekday symbols); move to `R.string.*` in all three `values` files.
- [ ] **Step 2:** Translate full key set to Ukrainian and Russian; preserve placeholders; add plural quantities.
- [ ] **Step 3:** Run `python3 Scripts/check_localizations.py` (from Task 2): expect `OK` for all locales. Also run `./gradlew lintDebug` if available and inspect `HardcodedText`/`MissingTranslation` findings; fix new findings only.
- [ ] **Step 4:** `./gradlew assembleDebug` + `./gradlew testDebugUnitTest`; expected success.
- [ ] **Step 5: Commit** (`feat(android): add Ukrainian and Russian resources`).

---

### Task 5: Shared Core AI language support

**Files:**
- Modify: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/AI/AIPrompt.swift`
- Modify: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/AI/AIDraftRemoteProtocol.swift`
- Modify: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/AI/NoteInsightRemoteProtocol.swift`
- Modify: `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/ReflectionGeneration.swift` (and `ReflectionRemoteProtocol.swift` if language lives on request)
- Modify: Core tests under `Packages/MeditateAndNoteCore/Tests` or `MeditateAndNoteTests` for these protocols.

**Interfaces:**
- `AIPrompt` gains `public let languageCode: String` and init parameter `languageCode: String = "en"`; custom `init(from:)` uses `decodeIfPresent(String.self, forKey: .languageCode) ?? "en"` so stored sessions decode.
- `AIDraftRemoteProtocol.defaultRequest(isGrounded: Bool, languageCode: String = "en") -> String` returns language-appropriate default request (`en`/`uk`/`ru`, unknown → en).
- `AIDraftRemoteProtocol.systemInstructions(for prompt: AIPrompt) -> String` appends response-language instruction via `responseLanguageInstruction(languageCode:)`: `uk` → `"Respond in Ukrainian."`, `ru` → `"Respond in Russian."`, else `"Respond in English."`.
- `NoteInsightRemoteProtocol.systemInstructions(languageCode: String = "en") -> String` appends the same instruction.
- Reflection request gains optional `languageCode: String = "en"` serialized as `"language"` in proxy JSON body; server `systemContext(body, traces)` appends the language instruction from validated `body.language` (`en`/`uk`/`ru` only).

- [ ] **Step 1: Write failing tests**:
  - `AIPrompt` Codable round-trip with `languageCode: "uk"`; decode legacy JSON without key yields `"en"`.
  - `AIDraftRemoteProtocol.systemInstructions` for uk/ru/en contains corresponding `Respond in ...` and unknown `de` → English.
  - `defaultRequest` returns Ukrainian for `uk`, Russian for `ru`.
  - `NoteInsightRemoteProtocol.systemInstructions(languageCode: "uk")` contains Ukrainian instruction.
  - Reflection body includes `"language":"ru"`; server reflection test asserts system prompt includes Russian instruction and rejects/ignores unknown values.
- [ ] **Step 2:** Run Swift package tests for Core (`swift test` in `Packages/MeditateAndNoteCore`) and server tests (`npm test` in `server/`); expect failures.
- [ ] **Step 3:** Implement interfaces above (server `systemContext` only accepts `en|uk|ru`, default `en`).
- [ ] **Step 4:** Re-run both test suites; expect PASS.
- [ ] **Step 5: Commit** (`feat(core): carry response language in AI protocols`).

---

### Task 6: Wire AI language on iOS and Android

**Files:**
- Modify: `MeditateAndNote/Services/AI/AIDraftManager.swift`, `MeditateAndNote/ViewModels/NoteAIDraftViewModel.swift`, `MeditateAndNote/Services/AI/FoundationModelsAIDraftService.swift` (use prompt language; fallback already on-device)
- Modify: `MeditateAndNote/ViewModels/ReflectionViewModel.swift`, `MeditateAndNote/Services/AI/FoundationModelsNoteAnalyzer.swift`
- Modify: `Packages/MeditateAndNoteCoreJNI/Sources/MeditateAndNoteCoreJNI/AIDraftBridge.swift`, `AiInsightsBridge.swift`, `ReflectionBridge.swift` (if request crosses JNI)
- Modify: `Android/app/src/main/java/com/mn/android/data/AIDraftSource.kt`, `Android/app/src/main/java/com/mn/android/data/aidraft/JniAIDraftRepository.kt`, `Android/app/src/main/java/com/mn/android/data/reflection/CloudReflectionGenerator.kt`, note editor/reflection ViewModels (and factory/AppContainer wiring where language is needed)
- Modify: `Android/app/src/main/java/com/mn/android/data/NoteInsightsSource.kt` (pass language code)
- Modify: relevant tests.

**Interfaces:**
- iOS `NoteAIDraftViewModel` passes `languageManager.resolvedCode` into `startDraft(noteID:instructions:context:languageCode:)`; `AIDraftManager` stores it on `AIPrompt`.
- Android `AIDraftSource.start(noteId, instruction, context, languageCode)` / JNI `startDraft(..., jLanguageCode)` builds `AIPrompt` with the code; default request uses `AIDraftRemoteProtocol.defaultRequest(isGrounded:languageCode:)`.
- Both platforms pass `AppLocale.languageCode(context)` / `LanguageManager.shared.resolvedCode` when generating insights and reflection requests.
- On-device Foundation Models: existing unavailability/error fallback stays; language instruction is sent in prompt; provider/remote path uses same.

- [ ] **Step 1:** Write/extend tests: `AIDraftManagerTests` asserts stored/prompt language code; Android `AIDraftSource`/ViewModel test asserts language passed; reflection request test asserts language field populated from selected locale.
- [ ] **Step 2:** Run iOS tests and `./gradlew testDebugUnitTest`; expect failures.
- [ ] **Step 3:** Implement wiring end-to-end (including JNI signature updates and callers).
- [ ] **Step 4:** Re-run tests; expect PASS. Build both apps (`xcodebuild build ...`, `./gradlew assembleDebug`).
- [ ] **Step 5: Commit** (`feat: make AI drafts, insights and reflection follow app language`).

---

### Task 7: Final verification, docs, graphify

- [ ] **Step 1:** Run `python3 Scripts/check_localizations.py` → `OK`.
- [ ] **Step 2:** iOS: `xcodebuild build -scheme MeditateAndNote -destination 'platform=iOS Simulator,name=iPhone 16'` + full tests (at least new localization/language tests and AI tests). Verify Domain files touched have no `CoreData`/`SwiftUI` imports.
- [ ] **Step 3:** Android: `cd Android && ./gradlew assembleDebug testDebugUnitTest` → success. Server: `cd server && npm test` → pass.
- [ ] **Step 4:** Smoke: iOS simulator launch with `-AppleLanguages (uk)` and in-app switch to Russian; Android emulator/device switch to Ukrainian via Settings and confirm persisted after relaunch.
- [ ] **Step 5:** `graphify update .`, and `cd Android && graphify update .` (if graphify available).
- [ ] **Step 6: Commit** (`docs: localizations plan verification` or fold into final commit).
