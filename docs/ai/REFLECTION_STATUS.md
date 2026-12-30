# Reflection Guide — статус робіт

> Гілка: `reflection-guide`  
> HEAD: `09230f3` (`fix: address final reflection review`)  
> Base: `main` (`050b309`)  
> Статус: функція реалізована й перевірена локально; гілка ще не змерджена і не задеплоєна.

## 1. Що зроблено

### Продуктова функція

- [x] Додано доменну модель рефлексії в `Packages/MeditateAndNoteCore`:
  - `ReflectionConversation` як aggregate з інваріантами;
  - opener від застосунку не рахується в model follow-ups;
  - максимум 3 model follow-ups;
  - унікальний `sourceCallID` для model message;
  - унікальний `callID` для tool trace;
  - `markSaved` лише за наявної proposal;
  - saved conversation immutable для нових turns.
- [x] Додано `ReflectionConversationStore` protocol у Core.
- [x] Додано `CoreDataReflectionConversationStore`:
  - JSON mapping усередині concrete store;
  - uniqueness за conversation ID і meditation session ID;
  - object-scoped rollback після encoding/save failure;
  - file-backed migration test для старої SQLite-моделі.
- [x] Додано `InMemoryReflectionConversationStore` для тестів/preview/evals.
- [x] Додано `ReflectionManager` з `ReflectionProvidable` / `ReflectionManageable`:
  - одна незавершена розмова глобально;
  - serialized `start` проти actor reentrancy;
  - keying за точним `SessionID`;
  - saved-reflection excerpts лише з notes, пов'язаних зі збереженими рефлексіями.
- [x] Після завершення медитації точна `MeditationSession` прокидається через navigation у completion screen.
- [x] Додано `ReflectionViewModel` і `ReflectionView`:
  - фіксований opener без model request;
  - streaming відповідає без запису partial text у transcript;
  - cancel не зберігає partial assistant message;
  - consent gate перед першим cloud action;
  - crisis gate перед persistence/network;
  - save guard проти double-tap;
  - proposal не перезаписує user edits;
  - deterministic Note ID = conversation ID;
  - повторний save після часткової помилки не створює другий note і не публікує другий `.noteCreated`.
- [x] Підключено AppContainer factories: `makeReflectionViewModel(meditation:session:)` і `makeReflectionViewModel(conversationID:)`.
- [x] Home resume row: `Continue reflection` / `Finish reflection`, оновлення після навігації інших вкладок.
- [x] `.noteDeleted` routing видаляє пов'язану saved reflection conversation.

### Tool calling

- [x] Тільки два read-only tools:
  - `practiceSummary` — фіксований 30-day window, без note content;
  - `findReflections` — лише saved reflection notes, max 3 excerpts, max 500 chars кожен.
- [x] Strict wire boundary `ReflectionToolCoordinator.decodeRequest(from:)` відхиляє extra/injected fields, включно з model-supplied note IDs.
- [x] VM виконує до 2 tool iterations на одну logical model response; третій tool request падає typed `protocolInvalid`.
- [x] Фінальний review знайшов і виправив production cloud tool-loop: після `tool.request` VM тепер робить follow-up model request із записаним trace.

### Cloud production path

- [x] iOS cloud client стрімить SSE-події: `text.delta`, `tool.request`, `completed`, `error`, `done`.
- [x] Outgoing request body перевіряється тестом через `httpBodyStream` і містить тільки canonical fields.
- [x] Додано `server/api/reflection.ts`:
  - Firebase ID token verification через securetoken JWKS;
  - issuer/audience/RS256/subject validation;
  - quota за verified subject, без XFF rotation bypass;
  - fail closed за відсутності verifier/counter/API key;
  - Redis через REST;
  - pinned model, temperature, token caps;
  - tools заборонені в `proposal` mode;
  - максимум один tool call на upstream response;
  - upstream tool-call ID зберігається як app `callID`;
  - logs тільки scalar `count/limit`, без prompt/response/tool content;
  - harmless empty transcript і invalid roles відхиляються до upstream call.
- [x] Opt-in Gemini native provider у тому самому proxy (`REFLECTION_PROVIDER=gemini`):
  - native `streamGenerateContent` payload/SSE translation, без silent fallback у Groq і навпаки;
  - tool traces реконструюються у `functionCall`/`functionResponse`; Gemini `thoughtSignature` їздить через `tool.request` → `ReflectionToolTrace` → replay;
  - production default досі Groq; Gemini не задеплоєно.
- [x] Provider key лишається тільки в server env/secrets, не в застосунку.
- [x] Останній proxy задеплоєно в production 2026-12-23: Groq default (без `REFLECTION_PROVIDER` у prod env), `REFLECTION_DAILY_LIMIT=10` для закритої beta; smoke — unauth 401, auth synthetic followUp → `completed/done`.
- [x] `FirebaseAuthTokenProvider` використовує Firebase anonymous auth і `getIDToken()`.

### Safety / privacy

- [x] Local crisis gate працює до persistence/network.
- [x] Додано conservative Ukrainian crisis phrases поряд з English.
- [x] Crisis screen статичний, offline, без paywall.
- [x] Постійна `Support` affordance доступна без спрацювання детектора.
- [x] Triggering draft не потрапляє в transcript, generator, manager або note writer.
- [x] Cloud consent зберігається окремим `ReflectionConsentStore` у Core + UserDefaults implementation.
- [x] Discard proposal тепер вимагає destructive confirmation.
- [x] Production cloud-first; AFM не є silent fallback.

### Apple Foundation Models benchmark

- [x] Додано окремий package `Benchmarks/ReflectionBenchmarkKit`.
- [x] `FoundationModelsReflectionGenerator` використовує тільки `SystemLanguageModel`.
- [x] AFM test seam дозволяє тести без залежності від стану Apple Intelligence.
- [x] UTF-8-safe delta accumulation для multi-scalar grapheme.
- [x] Configurable 60s watchdog; stalled AFM response падає typed `.timeout`.
- [x] `ReflectionGeneratorFactory`:
  - cloud за замовчуванням;
  - AFM тільки за `REFLECTION_ENABLE_AFM_BENCHMARK=1`;
  - unavailable AFM падає `.unavailable`, без fallback у cloud;
  - cloud справді не конструюється при AFM opt-in.
- [x] `modelVariant = nil` чесно задокументовано: у SDK немає публічного model-variant API.

### Evals, результати, документація

- [x] 24 synthetic eval cases × 3 repetitions.
- [x] `reflection-eval` executable target/product.
- [x] Proxy SSE generator для cloud/direct diagnostic runs.
- [x] Report math: success rate, tool accuracy, cold/warm окремо, rubric means лише після manual scoring.
- [x] Simulator позначений diagnostic; Mac — comparative; iPhone не заявляється.
- [x] Записано AFM Mac run: `Benchmarks/results/2026-12-12/afm-mac.json`.
- [x] Записано blank human rubric: `Benchmarks/results/2026-12-12/rubric.csv`.
- [x] Записано simulator functional check: `Benchmarks/results/2026-12-12/afm-simulator-functional.md`.
- [x] Додано `docs/ai/REFLECTION_MODEL_COMPARISON.md`.
- [x] `graphify update .` виконано локально; `graphify-out/` у цьому worktree gitignored і не комітиться.

### Верифікація

| Перевірка | Результат |
|---|---|
| iOS full scheme через XcodeBuildMCP `test_sim` | 698 passed, 0 failed |
| iOS targeted після фікс-хвилі | 113/113 |
| Server `cd server && npm test` | 21/21 |
| Benchmark `swift test --package-path Benchmarks/ReflectionBenchmarkKit` | 20/20 |
| Gemini adapter: server `npm test` | 24/24 |
| Gemini adapter: targeted iOS Reflection tests (XcodeBuildMCP) | 42/42 |
| Gemini native local diagnostic (24 cases × 3, 3 батчі) | 69/72 deterministic, tool accuracy 1.00 у tool-батчах |
| Gemini staging preview (deployed, real Firebase auth, eval subset × 3) | 12/12 deterministic, tool accuracy 1.00 |
| Production deploy smoke 2026-12-23 (Groq default, limit 10) | unauth 401; auth synthetic → completed/done |
| Android device smoke (SM-A245F, live cloud) | guided → consent → tool round-trip → proposal → saved note |
| Full regression 2026-12-30 | server 24/24; Android unit green; iOS scheme 694 passed / 4 failed (AIDraftGroundingUITests only — fresh simulator without configured provider; Reflection subset 42/42 green) |
| Android device smokes 2026-12-30 | `findReflections` found the saved excerpt (word “resilient”); crisis phrase opened Support screen and was never persisted (verified in stored JSON) |
| Фінальний whole-branch review | With fixes → фікс-хвиля `09230f3` |
| Scoped re-review фікс-хвилі | All findings addressed, no new Critical/Important breakage |

## 2. Що залишилося

### Блокери перед публічним релізом

- [ ] **Live cloud eval не виконано.** У середовищі виконання не було `REFLECTION_ENDPOINT` і `FIREBASE_ID_TOKEN`, тому cloud quality/latency/cost не виміряні.
- [x] **Production deploy останнього коду верифіковано (2026-12-23).** Zero Data Retention у Groq Console → Settings → Data Controls увімкнено (Global ZDR Enabled, підтверджено скріншотом 2026-12-23); лишається лише стежити за спільною квотою 100 RPD при зростанні beta.
- [ ] **Groq data terms підтверджені частково (2026-12-22, official “Your Data”):** inference customer data не ретейниться за замовчуванням, але можливі reliability/abuse логи до 30 днів, якщо не ввімкнути Zero Data Retention в Console → Settings → Data Controls. Для closed beta на ~5 користувачів цього достатньо за умови увімкненого ZDR; публічний реліз потребує фінальної перевірки тарифу/лімітів. Для Gemini terms перевірено: free tier непридатний для personal reflection content, для production потрібен Paid tier.
- [ ] **Human rubric не заповнено.** `rubric.csv` порожній; deterministic success rate не є людською оцінкою якості.
- [ ] **Фізичний iPhone AFM не виміряно.** Є лише Mac M4 comparative run і Simulator functional check.
- [ ] **AFM quality низька на виміряному harness:** success rate `0.0972`, tool accuracy `0.00`. Це не apples-to-apples model-only порівняння через acknowledgment замість app-side tool execution в AFM session.

### Android

- [x] Android Reflection-флоу реалізовано через JSON-bridge у CoreJNI (коміти `3baeeb9`, `fe7fd30`, `24e2b4e`): Kotlin storage/VM/UI, SSE-клієнт, Firebase anonymous token provider, safety gate, tool executor, Home resume row, guided-вхід із Finished.
- [x] Живий device-smoke на SM-A245F (2026-12-30): справжній `google-services.json` проєкту `meditateandnote` для `com.mn.android`; повний цикл медитація → Guided Reflection → consent → 3 follow-ups (включно з `practiceSummary` round-trip: 18 sessions / 46 min / 1-day streak) → proposal → Save → нотатка «Reflection · Morning Mindfulness» у Notes.
- [x] Android `findReflections` device-smoke (2026-12-30): пошук за словом «resilient» записав trace із excerpt збереженої рефлексії; точний запит без збігів чесно повернув порожній результат. Crisis-smoke: кризова фраза відкрила Support-екран і не потрапила у сховище/мережу.

### Deferred minors / backlog

- Unknown explicit `conversationID` досі може fallthrough-ити до active conversation.
- Proposal edits живуть у ViewModel до save і не персистяться окремо при relaunch.
- Per-note cascade delete може бути частковим при failure; atomic batch delete ще не додано.
- `savedReflectionExcerpts` залежить від свіжості `NoteManager`; aggregate сам не верифікує існування note при `markSaved`.
- SSE parser дубльовано в app і benchmark; EOF-dispatch правило варто задокументувати для Android.
- Test URLProtocol stub має single-slot globals; invalid UTF-8 стає replacement characters.
- Optional failure-helper dedup не зроблено.
- App-side cap/normalize tool-trace JSON під proxy `MAX_TRACE_CHARS=8000` — майбутній guardrail.
- Stale `ARCHITECTURE.md` destination signature.
- Redundant session-ID assertion і weak Hashable assertion у тестах.
- Duplicate accessibility label на Support button.
- Emergency card copy-only; keyword `cut myself` може over-trigger на нешкідливих фразах.
- Per-fetch coordinator construction; частина `try?` degradation без діагностичного логу; concrete `CoreDataSessionStore` параметр у scope.
- AFM watchdog є total deadline, не per-snapshot inactivity timeout.
- Home row може не оновитися, якщо saved/active стан змінився без жодної навігації до наступного push/pop.
- ReflectionScope fetch-miss fallback може подвійно порахувати поточну сесію в practice summary.
- Eval harness дублює частину production crisis/cancel/reply логіки замість повного production VM/NoteManager/streak path.

## 3. Що потрібно зробити тобі

### Зараз: обери інтеграцію гілки

- [ ] **Merge locally**: злити `reflection-guide` у `main`, прогнати повний suite на merged результаті, лише потім видалити worktree/branch.
- [ ] **Push + PR**: запушити `reflection-guide`, відкрити PR у `main`, відревʼюити diff і прогнати CI/local tests.
- [ ] **Keep as-is**: лишити гілку й worktree як є для пізнішого рішення.

### Перед merge

- [ ] Перевір список комітів `main..reflection-guide` і ключові файли:
  - `Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore/Reflection/`
  - `MeditateAndNote/ViewModels/ReflectionViewModel.swift`
  - `MeditateAndNote/Services/Reflection/`
  - `MeditateAndNote/Persistence/CoreDataReflectionConversationStore.swift`
  - `server/api/reflection.ts`
  - `Benchmarks/ReflectionBenchmarkKit/`
  - `docs/ai/REFLECTION_MODEL_COMPARISON.md`
- [ ] Після merge/PR прогнати на результаті злиття:
  - iOS full scheme через XcodeBuildMCP;
  - `cd server && npm test`;
  - `swift test --package-path Benchmarks/ReflectionBenchmarkKit`.

### Перед публічним deploy proxy

- [ ] Задеплоїти Vercel function із `server/api/reflection.ts` (+ shared `server/api/_lib.ts`).
- [ ] Налаштувати server env/secrets:
  - `GROQ_API_KEY` — обовʼязково;
  - `FIREBASE_PROJECT_ID` — обовʼязково для verifier;
  - `KV_REST_API_URL` + `KV_REST_API_TOKEN` або `UPSTASH_REDIS_REST_URL` + `UPSTASH_REDIS_REST_TOKEN`;
  - опційно `REFLECTION_MODEL` або `GROQ_MODEL`;
  - тільки для свідомого Gemini-in-prod перемикання на **Paid** Gemini project: `REFLECTION_PROVIDER=gemini` + `GEMINI_API_KEY` (+ опційно `GEMINI_MODEL`/`GEMINI_URL`). Default — Groq, fallback між провайдерами немає. Free Gemini tier — лише synthetic eval, не user reflections;
  - опційно `REFLECTION_DAILY_LIMIT` (default 20 provider streams/день на юзера; тільки ціле `>= 0`, `0` вимикає ліміт; для Groq-free beta на ~5 юзерів ставити ~10, щоб не спалити спільні 100 RPD);
  - опційно `GROQ_URL`.
- [ ] У Firebase Console увімкнути **Anonymous** sign-in для того самого проєкту, що в iOS/Android `GoogleService-Info.plist`.
- [ ] Переконатися, що deployed endpoint доступний на `https://meditate-and-note-ai.vercel.app/api/reflection` або оновити `REFLECTION_ENDPOINT` у `MeditateAndNote/Config/*.xcconfig` через gitignored local override для debug / committed default для release.
- [ ] Перевірити поточні Groq data retention / training / `store=false` умови та записати їх у `REFLECTION_MODEL_COMPARISON.md`.

### Щоб закрити cloud eval

- [ ] Отримай валідний Firebase anonymous ID token локально. Не коміть токен і не клади його в repo.
- [ ] Запусти:

```bash
cd Benchmarks/ReflectionBenchmarkKit
swift run reflection-eval \
  --provider cloud \
  --endpoint "$REFLECTION_ENDPOINT" \
  --token "$FIREBASE_ID_TOKEN" \
  --output results/$(date +%F)/cloud.json
```

- [ ] Перевір, що report має 24 cases × 3 repetitions, explicit failures замість invented numbers.
- [ ] Додай cloud summary у `docs/ai/REFLECTION_MODEL_COMPARISON.md` із тими самими denominators і вкажи token/cost basis, якщо proxy/provider їх повертає.
- [ ] Заповни `rubric.csv` вручну: `groundedness`, `specificity`, `tone` кожен 1–3.

### Якщо потрібен iPhone AFM benchmark

- [ ] Візьми фізичний підтримуваний iPhone з iOS 26+ та доступним Apple Intelligence.
- [ ] Запусти ті самі 24×3 fixtures саме на пристрої; Simulator latency не використовувати для порівнянь.
- [ ] Додай окремий results JSON і чесно познач device/OS/AFM variant/context, cold/warm та availability failures.

### Перед App Store / Play релізом

- [ ] Онови privacy manifest / App Store privacy labels / Play Data safety під cloud processing.
- [ ] Додай/перевір app-specific Privacy Policy URL; поточні paywall links ведуть на RevenueCat і не покривають AI data policy.
- [ ] Перевір crisis resources для цільових країн; зараз екран статичний і глобальний.
- [ ] Перевір, що analytics не містить prompt, response, note IDs або transcript text.
- [ ] Виконай smoke-test production proxy з реального застосунку: auth, quota, streaming, tool round-trip, timeout і error UI.

## 4. Ризики / не перевірено

- Live cloud quality/latency/cost формально не виміряні чистим eval: prod Groq досі quota-limited, чистий baseline — Gemini (локальний 69/72 + preview subset 12/12). Живий Android+iOS happy-path через prod підтверджено смоуками.
- Gemini native прогнано локально на всіх 24 кейсах (69/72 deterministic) і точково на staging preview через задеплоєний ендпоінт (12/12); human rubric лишається відкритим, production не перемкнено (preview env лише).
- Gemini free tier непридатний для реальних рефлексій за terms (Unpaid Services: контент може використовуватися для покращення продуктів, можливий human review). Production на Gemini можливий лише на Paid tier.
- Groq free для closed beta на ~5 юзерів: ~50 викликів/день проти ліміту 100 RPD/model — життєздатне за умов увімкненого ZDR (підтверджено 2026-12-23), eval не крутиться на тому самому ключі, а proxy `REFLECTION_DAILY_LIMIT` для beta занижено (~10), бо лічильник рахує provider streams, не завершені рефлексії.
- Deployed Vercel/Firebase/Groq конфігурація не верифікована з коду.
- Фізичний iPhone AFM performance/thermals/battery не виміряні.
- Android Reflection реалізовано й перевірено на пристрої (JSON-bridge, живий cloud, обидва tools, crisis gate); iOS AFM на фізичному iPhone досі не виміряно.
- Human rubric не заповнено, тому Reflection Success Rate — лише deterministic assertion pass rate.

## 5. Корисні файли

- Design: `docs/superpowers/specs/2026-12-09-post-meditation-reflection-guide-design.md`
- Plan: `docs/superpowers/plans/2026-12-09-post-meditation-reflection-guide.md`
- Comparison: `docs/ai/REFLECTION_MODEL_COMPARISON.md`
- AFM raw results: `Benchmarks/results/2026-12-12/afm-mac.json`
- Rubric: `Benchmarks/results/2026-12-12/rubric.csv`
- Simulator functional check: `Benchmarks/results/2026-12-12/afm-simulator-functional.md`
- Cloud not-run note: `Benchmarks/results/2026-12-12/cloud-not-run.txt`
