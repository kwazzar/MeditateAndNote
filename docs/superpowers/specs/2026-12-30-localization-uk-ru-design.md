# Локалізація UI: українська та російська (iOS + Android)

## Intent

Додати підтримку української (uk) та російської (ru) мов для інтерфейсу MeditateAndNote на iOS і Android, а також мову відповідей AI-функцій. Мова застосунку слідує системній мові пристрою; fallback — англійська.

## Goals

- Усі користувацькі UI-рядки на обох платформах доступні англійською, українською, російською.
- Плюралізація (дні, хвилини тощо) коректна для uk (one/few/many/other) і ru (one/few/many/other).
- AI-функції відповідають мовою інтерфейсу; промпти локалізовані; для on-device Foundation Models — fallback на англійську, якщо мова не підтримується.
- У налаштуваннях є перемикач мови: «Системна» (за замовчуванням), English, Українська, Русский. Вибір зберігається між запусками і застосовується одразу (без перезапуску застосунку або з мінімальним перезапуском, якщо платформа не дозволяє інакше).
- AI-мова відповідей і промптів слідує обраному в перемикачі (або системній локалі, якщо «Системна»).

## Non-goals

- Авторський контент (тексти медитацій, назви книг, контент читалки) не перекладається.
- Серверний контент/API локалізація — поза обсягом.
- Окремі переклади для конкретних екранів/регіонів — поза обсягом.

## Approaches

### iOS

- **A. String Catalog (`Localizable.xcstrings`)** — обрано. Xcode 15+ автоматично екстрагує `Text("...")`, `Button("...")` тощо; каталог підтримує plural variations; мінімум ручних змін у Swift (лише `String(localized:)` для рядків поза SwiftUI-літералами). Трейдофф: великий JSON, але керується інструментально.
- B. Legacy `Localizable.strings` + `Localizable.stringsdict` — простіше для diff, але більше ручної роботи з розбиттям плюралів і синхронізацією ключів. Відкинуто.
- C. Кастомний словник/менеджер локалізації — дублює системне рішення. Відкинуто.

### Android

- **A. Ресурси `values-uk/strings.xml`, `values-ru/strings.xml`** — обрано. Уже є `values/strings.xml` (241 рядок), стандартний механізм Android, автоматичний вибір за системною локаллю. Додати переклади тієї ж множини ключів + `plurals` для uk/ru. Трейдофф: треба виявити й винести залишки hardcoded-рядків у Kotlin (якщо є). Відкинуто альтернативи: in-app перемикач (non-goal).

### AI language

- **Спільний підхід**: підставляти у system instructions мову інтерфейсу («Respond in Ukrainian/Russian/English»), локалізувати фіксовані промпти/підписи; на iOS on-device перевіряти/фолбекати на англійську за наявності обмежень моделі.

## Design

### Спільне

- Мови: `en` (default/fallback), `uk`, `ru`.
- Перемикач у налаштуваннях: «Системна» (default), English, Українська, Русский. Зберігається в UserDefaults (iOS) / SharedPreferences чи AppCompat per-app locales (Android). Поточний вибір доступний як єдине джерело `currentLanguage` для UI та AI-промптів.
- Переклади генеруються під час імплементації; ключові екрани перевіряються візуально/тестами.

### Перемикач мови

- **iOS**: значення зберігається (`app.language` у UserDefaults: `system`/`en`/`uk`/`ru`). Застосування — через оновлення `Environment(\.locale)` на корені + `Bundle`-локалізацію для `String(localized:)` (власний `LocalizationBundle`/`LanguageManager` як environment-об'єкт); якщо SwiftUI-локалізація каталогу не оновлюється без перезапуску — перезавантаження кореневого view при зміні вибору. Рядок у `SettingsView`.
- **Android**: `AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(...))` (з `localeConfig` та `autoStoreLocales`), «Системна» — порожній список локаль. Рядок у налаштуваннях (Compose).
- При зміні мови AI-інструкції одразу використовують нову мову.

### iOS

- Додати `Localizable.xcstrings` до target, `knownRegions = (en, uk, ru)` у `project.pbxproj`; `SWIFT_EMIT_LOC_STRINGS = YES` для app target.
- Винести рядки, що не є SwiftUI `LocalizedStringKey`, на `String(localized:comment:)`.
- Плюралізація — plural variations у каталозі.
- AI: `AIDraftService`/`AIDraftRemoteProtocol`/`FoundationModelsAIDraftService` формують мовну інструкцію з поточної локалі; промпти в UI — через локалізовані ключі.

### Android

- `values-uk/strings.xml`, `values-ru/strings.xml` з повним набором ключів і `plurals`.
- Вилучити hardcoded UI-рядки з Kotlin у `strings.xml` (знайти grep/lint).
- AI: локальна інструкція мови у промпті за `Locale.getDefault()`; локалізовані prompt-рядки.

## Verification

- iOS: `xcodebuild` build + наявні тести; перевірка, що всі ключі en/uk/ru присутні (скрипт/тест); smoke-запуск з uk/ru локаллю.
- Android: `./gradlew assembleDebug` (+ unit tests за наявності); перевірка повноти перекладів ключів.
- Domain-шари не імпортують CoreData/SwiftUI (перевірка існуючого правила).
- Оновити graphify після змін.
