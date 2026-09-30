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
| auth (register, OTP, login, refresh, logout, password reset) | tasks, manager tasks, worker tasks |
| parcels (list, create — with server-measured area) | workers, attendance, payments |
| crop recommendations (repository exists) | expenses, budgets |
| | messages/threads, notifications |
| | weather, health map, AI assistant |

`lib/state/app_state.dart` is the authority: fields initialised from `SampleData.*` are not real.
A screen that renders convincing data proves nothing. See
[../docs/SRS-COVERAGE.md](../docs/SRS-COVERAGE.md).

## Layering

```
screen → AppState → repository → ApiService
```

```
lib/data/api/          ApiService (envelope + token refresh), ApiConfig, AppException, TokenStorage
lib/data/models/       fromJson; snake_case in, camelCase fields out
lib/data/repositories/ one per backend module; returns models, throws AppException
lib/state/app_state.dart   single ChangeNotifier, provided at the root
lib/screens/, lib/screens/tabs/, lib/widgets/, lib/theme.dart
```

Entry: `main.dart` → `SplashScreen` → `AppShell` → `landowner_shell` / `manager_shell` / `worker_shell`.
Navigation is imperative `MaterialPageRoute` — **no named routes**.

## Traps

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
- **Urdu worker strings are hardcoded.** There is no i18n layer, no TTS, no voice guidance yet. Do not
  introduce a partial localisation for one screen — either do it properly across the worker role or
  stay consistent with what exists.
- **The TFLite disease model is not wired in.** `ml/model/*.tflite` and `ml/flutter/*.dart` exist, there
  is no `tflite_flutter` dependency in `pubspec.yaml` and nothing in `lib/` imports it. The scan screen
  is a shell.

## Static-analysis blind spots

The repo graph misses: callbacks that navigate indirectly (a screen passed through a `VoidCallback`),
role-dependent widget trees, `showDialog`/`showModalBottomSheet` bodies, and capitalised *function* calls
read as constructions. Inspect these by hand.
