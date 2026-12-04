# cropsify/ — Flutter app

One binary, three roles: landowner, manager, worker. Flutter 3.24 / Dart 3.5, `provider`.
Root rules: [../CLAUDE.md](../CLAUDE.md). API contract: [../docs/API.md](../docs/API.md).

## Commands

```bash
flutter pub get
flutter analyze                 # must be clean before a change is done
flutter test test/<file>.dart
flutter run                                       # Android emulator
flutter run --dart-define=BACKEND_HOST=127.0.0.1  # phone over USB, after: adb reverse tcp:5000 tcp:5000
flutter run --dart-define=BACKEND_HOST=192.168.1.20  # phone over Wi-Fi
```

Default host is `10.0.2.2` (emulator → host loopback). `.vscode/launch.json` has all three configurations.

## What is real and what is not

**This is the single most important thing to check before working here.**

| Wired to the API | Still `SampleData` |
|---|---|
| auth, parcels (list + detail + crop history), tasks — landowner, manager (proof + submit) and worker | |
| AI assistant chat (`ai_chat_screen`, opened from the gold header button in the landowner and manager shells; `advisor_tab` is no longer in a shell) via `AssistantRepository`: streamed answers (SSE, `ApiService.authPostEvents`), cited sources, diagnosis quick replies. Canned replies only before sign-in | |
| managers (search, assign, invite, rate, performance), manager salary — parcel → manager screen (`parcel_manager_screen.dart`) and the manager's My pay (`my_pay_screen.dart`) | |
| paying a manager through Cropsify (`/payouts`, sandbox): "Pay through Cropsify" opens Safepay like Pro billing and is re-checked on resume; the manager's Payout details (`payout_account_screen.dart`) and Received / Not received in My pay; "I paid myself" on an expense (`add_expense_screen.dart`) | |
| workers, attendance, wages — incl. the worker's own record and jobs (`/tasks/subtasks/mine`) | |
| expenses, budgets, notifications (feed has no sample fallback once signed in) | |
| messaging — landowner ↔ manager ↔ worker, text + voice (`thread_screen.dart`, `widgets/voice_message.dart`); no sample threads once signed in | |
| phone push — `data/push/push_service.dart` (FCM), off until Firebase is set up: [../docs/PUSH-SETUP.md](../docs/PUSH-SETUP.md) | |
| weather, seasonal plans & calendar, risks, dashboard & briefing, satellite health map (no sample fallback) | |
| disease scan (on-device model + `/scan`) | |
| settings: Help & support (`screens/support/`, `/support`; Call/Email use `url_launcher`) | |
| settings: Security & devices, Billing & plan (Safepay checkout opened in the browser via `url_launcher`): [../docs/BILLING-SETUP.md](../docs/BILLING-SETUP.md) | |

**But "wired" does not mean "showing real data right now."** Every getter on `AppState` falls back to
`SampleData` until its first successful load — `tasks`, `expenses`, `workers`, `parcels` all read
`_serverList ?? _sampleList`. That fallback is deliberate (a farmer on a dead connection sees the app,
not a crash) and it means **a screen rendering convincing data proves nothing**. Check whether the
matching `load*()` has run. `lib/state/app_state.dart` is the authority. See
[../docs/SRS-COVERAGE.md](../docs/SRS-COVERAGE.md).

## Layering

```
screen → AppState → repository → ApiService
```

```
lib/data/api/          ApiService (envelope + token refresh), ApiConfig, AppException, TokenStorage
lib/data/models/       fromJson; snake_case in, camelCase fields out
lib/data/repositories/ one per backend module; returns models, throws AppException
lib/data/ml/           on-device TFLite inference; reaches no network, held by AppState like a repository
lib/state/app_state.dart   single ChangeNotifier, provided at the root
lib/screens/, lib/screens/tabs/, lib/widgets/, lib/theme.dart
```

Entry: `main.dart` → `SplashScreen` → `AppShell` → `landowner_shell` / `manager_shell` / `worker_shell`.
Navigation is imperative `MaterialPageRoute` — **no named routes**.

## Traps

- **Offline data is real data from the last sync; sample data only appears before the first ever load.**
  `ApiService.authGet` saves every good GET and serves it on a network failure (`OfflineCache`), so a
  getter's `?? SampleData` fallback is now rarely reached. Field actions that can run offline catch
  `AppException.isNetwork`, queue an `OutboxItem` (its id is the request's `Idempotency-Key`) and keep the
  optimistic state; `_overlayQueuedWork()` re-applies queued work after a reload from the cache. Anything new
  that must work without signal follows that pattern; decisions (approvals) stay online-only.

- **Notification taps route on `type`, never on the display tag.** `screens/notification_router.dart`
  `targetFor(type, role)` is the one mapping, used by the list and by tapped phone notifications. The old
  screen matched `'Weather'` against tags that are `'WEATHER'`, and every tap silently went "back".
- **`record` is pinned to 5.2.0 / `record_android` 1.3.0 / `record_platform_interface` <1.3.** Newer
  `record_android` reads `flutter.compileSdkVersion`, which the Flutter 3.24 Gradle plugin does not give
  plugins, and the APK build fails. Lift the pins together after a Flutter upgrade.
- **`device_info_plus`** names the phone for Security & devices (`data/device/device_label.dart`), sent as
  `deviceName` on login/OTP sign-in. A 401 with `code: SESSION_ENDED` means this phone was logged out from
  another one: `ApiService` clears the tokens and `main.dart` returns to the login screen with a message.
- **Pro is paid on Safepay's page in the browser, not in the app.** `AppState.startCheckout()` gets the
  link from the server and the Billing screen opens it with `launchUrl(externalApplication)`. The app
  never decides a payment went through: when it comes back to the front (`WidgetsBindingObserver` on
  the Billing screen) or on "Check payment" it calls `/billing/refresh`, and the server asks Safepay.
  A 402 `code: PLAN_LIMIT` (`AppException.isPlanLimit`) goes to `screens/plan_limit_prompt.dart`, never a
  plain toast, so the landowner is offered the way to Pro.
- **`lib/firebase_options.dart` is a placeholder** until `flutterfire configure` replaces it. Push code must
  keep working when Firebase is absent (`initFirebase()` returns false) — the app has to build and run
  without anyone's Firebase project.
- **`DECIMAL` arrives as a String.** The `pg` driver stringifies decimals, so `area_acres` is `"1.040"`,
  not `1.04`. Every numeric field goes through `_d()` / `double.tryParse`. Skipping this gives silently
  wrong comparisons, not a crash.
- **Payload keys are snake_case, request keys are camelCase.** `ParcelModel.fromJson` reads `area_acres`;
  `ParcelRepository.createParcel` sends `areaAcres`. Renaming either side breaks the other.
- **Show the field-specific error.** `e.errorFor('coordinates') ?? e.message` — the generic message is
  "Validation failed", which tells a farmer nothing. The backend returns
  `errors: [{ field, message }]` for exactly this.
- **The server's area wins.** `polygonAcres()` in `parcel_model.dart` drives the live readout while the
  user taps points; after a successful save, the value from the response replaces it. Do not use the
  local estimate as the stored truth.
- **`AppState` is a shared edit surface.** Run `python ../tools/repo-index/repograph.py shared AppState`
  and read the real dependents before changing it.
- **A button that shows a toast is not a feature.** Several screens once "created" a task, "sent" an
  invitation, "saved" a rating and "submitted" an expense by calling `showToast` and popping. The backend
  endpoint existed in every case. When touching a form, check what its submit handler actually calls
  before assuming the flow works.
- **Pickers must not offer `SampleData` rows.** A sample parcel id is not a UUID, so a form built on one
  can only produce a failed request — or, worse, one that matches a real row by *name*. `AppState`
  exposes [ParcelChoice] via `parcelChoices` for exactly this; it deliberately does **not** fall back to
  sample data the way `parcels` does.
- **Worker and shared screens read every string from `lib/l10n/app_{en,ur}.arb`** (`AppLocalizations.of(context)`,
  generated into `lib/l10n/` by `flutter gen-l10n`, which `pub get` runs). Add new text to **both** ARB files,
  never as a literal. The locale is Urdu only for a worker (`appLocale` in `l10n/l10n.dart`); RTL follows
  from it, so do not wrap screens in a hand-set `Directionality`. Landowner/manager screens are still
  English literals. `test/worker_shell_urdu_test.dart` fails if English appears in the Urdu worker shell.
  Server text is never translated on the phone — the backend answers in Urdu for `Accept-Language: ur`.
- **Read aloud never falls back to another language's voice.** `data/device/speech_service.dart`
  (`flutter_tts`, pinned 4.0.2 — 4.2+ needs minSdk 24 / compileSdk 36 / Kotlin 2.2). With no Urdu voice
  on the phone, `widgets/listen_button.dart` explains how to install one instead of reading Urdu in English.
- **The disease model's weights are gitignored here.** `assets/ml/label.json` is committed;
  `assets/ml/*.tflite` is not, because the same 21 MB already lives in `ml/model/`. A fresh clone must
  run `cp ml/model/cropsify_disease_b3_fp16.tflite cropsify/assets/ml/` before `flutter run`, or the
  scan screen shows a "model unavailable" panel naming that exact command.
- **Never normalise the scan input.** `label.json` says `[0,255] float32`. Dividing by 255 the way most
  TFLite examples do silently halves accuracy — no error, just worse answers.
- **Crop conditioning renormalises inside one crop.** Passing `crop:` narrows the model to that crop's
  classes and rescales the scores, which turns a wrong crop into a *confident* wrong answer. That is why
  `ScanResultModel.openTopCrop` exists and why the screen prints a warning when it is set. Do not drop it
  to simplify the model.

## Static-analysis blind spots

The repo graph misses: callbacks that navigate indirectly (a screen passed through a `VoidCallback`),
role-dependent widget trees, `showDialog`/`showModalBottomSheet` bodies, and capitalised *function* calls
read as constructions. Inspect these by hand.
