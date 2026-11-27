# NeuroSense X — Complete Audit (Milestone 1)

**Date:** 2026-11-27  
**Audited Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x` (`HEAD` commit `ae65128`, branch `master`)  
**Visual Evidence Reviewed:** `/storage/Downloads/WhatsApp Video 2026-11-27 at 10.49.19 AM (1).mp4` (`720×1608`, 140s, recorded `10:46:39–10:48:58` against the `10:32` `app-debug.apk` build)  
**Note on Repository Path:** `/storage/Projects/neurosense-x` only contains a single stale copy of `apps/flutter_app/lib/features/mindpicture/presentation/mindpicture_screen.dart` (with two unused extra imports) and empty `build/` directories. The full 7.7 GB repository lives on the mounted USB drive at `/run/media/irfan/0ADF-7DAE/neurosense-x` due to low internal disk space (`/` has 3.1 GB free).

---

## 1. Executive Summary

NeuroSense X has solid Python/C++/JS/Dart neural network foundations, real trained HaGRIDv2 and ESC-50 MLP manifests, verified cross-language parity, and an integrated EfficientDet-Lite0 (`object_detector.tflite`) pipeline in MindPicture. However, the **Flutter Android app currently suffers from critical UI crashes, broken persistence, missing UX states, and unverified device behavior**:

1. **GestureMind is completely unusable on device:** Tapping GestureMind triggers a `RenderBox` layout crash (`minimumSize: Size.fromHeight(52)` = `Size(double.infinity, 52)` inside an unbounded `Row` in `GestureMindScreen._buildHeader` and `_predictionPanel`), turning the entire body into a blank white screen (`00:01–00:03`, `02:16` in the recording).
2. **Navigation flashes blank white screens and steals focus:** Sibling `GoRoute` transitions cross-fade over empty transparent pages (`450 ms`), the `AppShell` bottom center mic slot causes a visible phantom selection pill behind the floating mic button, `ShakeDetector` triggers on normal phone movement (`threshold: 18.0` on raw gravity-included accelerometer values), and there is **no `SafeArea`** anywhere in `AppShell` or any of the 9 screens—causing titles and content to collide with the Android status bar and clock.
3. **Persistence is wired to in-memory stores instead of disk:** Both `SharedContextController` and `VisualMemoryController` instantiate `InMemory*Store` by default instead of the already-written `Preferences*Store` classes, causing saved messages (`"hello"`) and observations (`"book"`) to vanish when navigating away. Dashboard's `Recent activity` card is hardcoded to `"Nothing saved yet."`.
4. **Dashboard contradicts bundled models:** Dashboard still displays hardcoded `"No vision model bundled yet"` for MindPicture on both Quick Actions and Start Assistance, and omits EfficientDet-Lite0 from `Model status`.
5. **VisualMemory modal form breaks confidence entry:** `_AddObservationForm` omits `onChanged` on the `Object name` `TextField`, leaving `Save observation` disabled until the user touches the `Confidence` slider (`setState`), which caused `100%` to snap to `90%` in the recording (`01:15–01:17`).
6. **Android 14+ ForegroundService crash risk:** `AndroidManifest.xml` declares `android:foregroundServiceType="specialUse"` on `ShakeForegroundService` (`targetSdk 36`) **without** declaring `<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />`.
7. **Core features missing from modules:** MindPicture does not draw bounding boxes on the captured image; SafePath is an informational placeholder despite a verified 2D detector being bundled; BioSense lacks supported-class disclosure, history, and background cleanup; Research Lab lacks report export/share; SharedContext lacks `statuses` stream handling and a dedicated text-composer workflow.

---

## 2. Feature Verification Matrix (Honest Status Distinction)

| Feature / Component | Implemented | Unit/Widget Tested | Physical-Device Verified | Current Status |
|---|---|---|---|---|
| **Python / C++ / JS / Dart MLP Engines** | Yes | Yes (`36` Py, `2` C++, `3` JS, `58` Flutter, parity `<= 4.92e-9`) | N/A (logic parity) | **Working & Verified** |
| **FastAPI Backend (`backend/fastapi`)** | Partial (`X-User-Id` dev header; `/recognize` returns `501`) | Yes (`8` integration tests) | N/A | **Working Foundation (Unused by Flutter)** |
| **Design System & Theme (`app_tokens.dart`, `app_theme.dart`)** | Partial | Partial (`design_system_test.dart` omits `Row` button test) | **Broken in video** | **Broken (`Size(infinity, 52)` crash, `fontScale²`, light theme stuck in prefs)** |
| **AppShell & Routing (`app_shell.dart`, `app_router.dart`)** | Partial | Partial (`app_shell_test.dart` without `GoRouter`) | **Broken in video** | **Broken (no `SafeArea`, white route flashes, phantom FAB pill, oversensitive shake)** |
| **Dashboard (`dashboard_screen.dart`)** | Partial | Smoke render only | **Flawed in video** | **Partially Working (hardcoded `"No vision model"`, static `"Nothing saved yet"`, status bar overlap)** |
| **GestureMind (`gesturemind_*`)** | Yes (pipeline coded) | Logic only (`landmark_features`, `preview_transform`) | **Crashes on launch in video** | **Broken (layout crash prevents opening; unthrottled TTS/haptics; error state overwritten by `stop()`)** |
| **MindPicture (`mindpicture_*`)** | Partial | Mocked controller + static widget smoke | **Partially working in video** | **Partially Working (detects objects on-device, but no bounding boxes drawn, hardcoded `imageWidth=640`, no lifecycle pause)** |
| **SharedContext (`sharedcontext_*`)** | Partial | Mocked controller + static widget smoke | **Partially working in video** | **Partially Working (STT & TTS run, but loses messages on navigation, stuck `Listening` state, broken `Text` mode)** |
| **SafePath (`safepath_screen.dart`)** | Placeholder only | Static sheet test only | **Placeholder in video** | **Missing / Placeholder (no camera awareness mode)** |
| **VisualMemory (`visualmemory_*`)** | Partial | Mocked `InMemoryObservationStore` only | **Flawed in video** | **Partially Working (data lost on navigation, `100%->90%` slider bug, duplicate button, no photo/MindPicture link, no age string)** |
| **BioSense (`biosense_*`)** | Yes | Mocked capture + real MFCC fixture (`audio_features_test`) | **Partially working in video** | **Partially Working (records & classifies on device, but misses supported class list, history, lifecycle stop, permission settings CTA)** |
| **Research Lab (`research_lab_screen.dart`)** | Partial | Mocked `fakeReport()` override only | Not shown in video | **Partially Working (reads 2 JSON pairs; truncates labels to 4 chars; no export/share)** |
| **Settings & Accessibility (`settings_screen.dart`)** | Partial | Static text smoke test only | **Partially checked in video** | **Partially Working (persists prefs, but missing SafeArea, `fontScale²` bug, `1.6×` cap instead of `2.0×`, `BackgroundShake` lacks try/catch & Android 14 permission)** |

---

## 3. Visual Evidence from Screen Recording (`WhatsApp Video 2026-11-27 at 10.49.19 AM (1).mp4`)

| Timestamp | Screen / Action | Observed Problem in Recording | Verified Root Cause in Code |
|---|---|---|---|
| `00:00–00:03` | Dashboard -> Tap GestureMind | **Blank white screen** for 3s (`NavigationBar` stays visible with `GestureMind` highlighted; `Scaffold.body` empty white). | `AppTheme.buildTheme` (`app_theme.dart:65,75,84`) sets `minimumSize: Size.fromHeight(52)` (`Size(double.infinity, 52)`). `GestureMindScreen._buildHeader` (`gesturemind_screen.dart:88-112`) places `PrimaryAction` directly inside an unbounded `Row`, throwing a `performLayout()` infinite-width exception. `Scaffold.body` fails layout (`hasSize == false`), exposing white Android `NormalTheme` (`styles.xml:15`). |
| `00:00–02:19` | Entire App | **Light theme** displayed (`#F5F8FC`/`#FFFFFF`) instead of Midnight Dark (`#080D18`), and handwritten OEM system font appears everywhere. | `SharedPreferences` retained `dark_mode = false` from a prior device run (`providers.dart:108`); `AppTypography.build` (`app_tokens.dart:151`) uses unbundled `fontFamily: 'Roboto'`, which OEM Android overrides with the device font. |
| `00:04–00:05` | Dashboard (scrolled) | `"Quick actions"` & eye icon collide with top status bar clock `10:46:44`. | `SafeArea` is absent from `AppShell` (`app_shell.dart:121,168`) and all 9 screens; fixed `24 px` top padding sits underneath Android's status bar / display cutout. |
| `00:04–00:05` | Dashboard Quick Actions | MindPicture card states `"No vision model bundled yet"`; `Model status` omits MindPicture; `Recent activity` says `"Nothing saved yet."`. | Hardcoded strings in `dashboard_screen.dart:67,138,221`; `modelStatusProvider` (`providers.dart:70-73`) only reads 2 JSON files. |
| `00:06–00:07` | Leaving Dashboard | **Blank white flash** with `GestureMind` selected before landing on `SharedContext` (`00:08`). | `ShakeDetector` (`app.dart:28-29`) fires on normal phone tilt (`threshold: 18.0` on gravity-inclusive `accelerometerEvents`), crashing into GestureMind; tapping center mic transitions via `450 ms` `FadeForwardsPageTransitionsBuilder` over screenless routes (`app_router.dart:44-52`), exposing bare background during fade-in (`00:08`). |
| `00:08–00:31` | SharedContext | Faint teal indicator pill sticks out above the center mic button; `Speech`/`Text`/`Blind user`/`Non-speaking user` chips wrap awkwardly; action buttons stretch 100% wide; after saying `"hello"` and confirming (`00:15–00:16`), status stays stuck on `Listening` / `Stop listening` (`00:17–00:31`); tapping `Text` (`00:28`) keeps `Start/Stop listening` active with no dedicated text workflow. | `navDestinations[2]` (`app_shell.dart:161`) is an empty `NavigationDestination` whose indicator paints behind the `56×56` FAB (`app_shell.dart:189`). `SharedContextController` (`sharedcontext_controller.dart:25-26`) never listens to `_recognizer.statuses`. `minimumSize: Size.fromHeight(52)` stretches `Wrap` buttons full width. `_channel` (`sharedcontext_screen.dart:29,187-196`) only sets message metadata and does not adapt composer/listening UI. |
| `00:32–00:47` | MindPicture | Detects `laptop (0.84)`, `mouse (0.50)`, `handbag (0.39–0.59)`, `book (0.33)`, `cell phone (0.31)`, **but draws zero bounding boxes on the image**; captured photo scrolls directly into status bar clock (`00:44`). | `mindpicture_screen.dart:114-122` only renders `Image.file(...)` without `Stack`/`CustomPaint`. `MediaPipeObjectDetectorService.detect` (`object_detection.dart:71-81`) discards `result.imageWidth`, leaving `MindPictureController.imageWidth` hardcoded at `640` (`mindpicture_controller.dart:11,20`). Missing `SafeArea`. |
| `00:50–01:27` | VisualMemory | Two `Add observation` buttons stacked in empty state; after typing `book` + `table` and setting Confidence to `100%`, `Save observation` stays disabled (`01:15`); tapping slider enables Save (`01:16`) but saves `90%` (`01:17`); no photo option or age text. | `visualmemory_screen.dart:129-133, 157-165` renders `PrimaryAction` twice. `_AddObservationForm` (`lines 231-269`) lacks `onChanged` on `_name`, so only `AccessibleSlider.onChanged` triggers `setState()`, forcing a slider tap (`01:16`) that snaps `1.0 -> 0.9`. |
| `01:31–01:38` | Return to Dashboard -> Start Assistance -> SharedContext | Top subtitle `Communication and awareness...` collides with clock `10:48:10`; Start Assistance repeats `"no model bundled yet"`; returning to `SharedContext` (`01:37`) shows `"No messages yet"` (earlier `"hello"` vanished!). | `SharedContextScreen` (`sharedcontext_screen.dart:35`) uses `SharedContextController()` defaulting to `InMemoryConversationStore()` (`sharedcontext_controller.dart:23`); `PreferencesConversationStore` is unwired. |
| `01:40–02:06` | BioSense | Top text crowds status bar; classifies noise as `Uncertain` (`28.2%`, `22.5%`, `30.6%`) and `cow` (`63.2%`); no supported class list or history. | `BioSenseScreen` uses raw `Card`/`FilledButton`/`LinearProgressIndicator` (`biosense_screen.dart:73-214`), omits supported ESC-50 classes, and stores only one transient prediction. |
| `02:10–02:13` | Settings -> Dashboard | Settings lacks top `SafeArea`; returning to Dashboard (`02:11–02:13`) still shows `Recent activity: Nothing saved yet` despite `book` being saved in VisualMemory. | `VisualMemoryScreen` (`visualmemory_screen.dart:29`) defaults to `InMemoryObservationStore()`; `DashboardScreen` (`dashboard_screen.dart:67`) hardcodes static text. |
| `02:14–02:17` | SafePath -> GestureMind | SafePath is a static placeholder (`Under development`). Tapping `GestureMind` (`02:16`) hits the **blank white screen** again until user taps `Dashboard` (`02:16` tap ripple visible on `Dashboard`). | SafePath has no implementation (`safepath/data` empty); GestureMind hits the `Size(double.infinity, 52)` `Row` layout crash. |

---

## 4. Detailed Findings by Area

### 4.1 Design System, Theme & Core Architecture
- **UI/UX & Layout Bugs:**
  - `app_theme.dart:65, 75, 84`: `Size.fromHeight(AppTokens.primaryButtonHeight)` sets `width = double.infinity`, causing crashes in `Row` and unwanted 100%-width stretching in `Wrap` (`SharedContextScreen`, `MindPictureScreen`). Fix: use `Size(AppTokens.minTouchTarget, AppTokens.primaryButtonHeight)` or explicit `expand: true` parameter on `PrimaryAction`/`SecondaryAction`.
  - `app.dart:58-75`: **Double text scaling (`fontScale²`)** — `AppTheme.buildTheme(scale: current.fontScale)` multiplies `AppTypography` and nav label sizes by `fontScale`, AND `MaterialApp.router.builder` wraps the app in `MediaQuery(textScaler: TextScaler.linear(current.fontScale))`.
  - `app_tokens.dart:149-167`: `AppTypography.build` omits `displayMedium`, `headlineSmall`, `titleSmall`, `bodySmall`, `labelSmall` (all used across screens, leaving them unscaled or falling back to Material defaults) and relies on system `'Roboto'` without bundled font files.
  - `app_tokens.dart:41-56` vs `docs/superpowers/specs/2026-11-26-ui-ux-redesign-design.md:54`: Minor token variance (`#080D18/#0F1626` in code vs `#0A0F1A/#111827` in earlier spec). Both are dark midnight palettes; standardize on `AppTokens` and adopt reusable `AppCard`, `PrimaryAction`, `SecondaryAction`, `ConfidenceMeter`, `StatusPill`, and `StateView` consistently (currently `BioSenseScreen`, `SettingsScreen`, and `app_router.dart` error page still use raw `Card`/`FilledButton`/`OutlinedButton`/`LinearProgressIndicator`).
  - Dead unused code & dependencies: `lib/core/constants/app_colors.dart`, `lib/core/error/result.dart`, `lib/core/permissions/permission_service.dart`, `lib/shared/widgets/module_page.dart`; plus unused packages in `pubspec.yaml` (`google_fonts`, `flutter_svg`, `animations`, `sqflite`, `sqflite_common_ffi`, `vibration`, `dio`, `web_socket_channel`, `crypto`, `intl`).
- **Required Tests:** `flutter test` theme/layout test placing `PrimaryAction` & `SecondaryAction` inside `Row` and `Wrap`; `MediaQuery` textScaler single-application test up to `2.0×`.

### 4.2 Navigation, Shell & Sensors
- **Broken Interactions & Lifecycle:**
  - `app_shell.dart:121, 168`: No `SafeArea` around `body` (top content collides with status bar/notch).
  - `app_shell.dart:161, 189-220`: Empty `NavigationDestination` at index `2` displays a truncated pill behind the center mic button; `Positioned(bottom: 14)` ignores `MediaQuery.padding.bottom`; FAB only calls `context.go(AppRoutes.sharedContext)` without starting voice mode or highlighting cleanly.
  - `app_router.dart:44-52`: Flat `GoRoute` `builder:` wraps each screen in `MaterialPage` with Android's `450 ms` `FadeForwardsPageTransitionsBuilder`, flashing blank background while previous route vanishes immediately. Using `NoTransitionPage` or a shared-axis/crossfade `CustomTransitionPage` inside an opaque `ShellRoute` body eliminates blank flashes.
  - `app_router.dart:56-64`: `errorBuilder` uses raw `Scaffold` / `FilledButton`.
  - `app.dart:28-30` & `shake_detector.dart:7-36`: `ShakeDetector` listens unconditionally regardless of settings, uses raw `accelerometerEvents` (includes 9.81 m/s² gravity), and triggers on a single sample (`>= 18.0`), falsely hijacking navigation on device pickup/tilt. Fix: use `userAccelerometerEventStream()` (gravity removed) or high-pass filter, require multi-peak shake window (e.g., 2–3 reversals within 600 ms), gate behind user preference, and cancel stream errors safely.
- **Required Tests:** End-to-end `GoRouter` + `AppShell` widget tests verifying tab highlights across all 9 routes, `SafeArea` padding, Back navigation behavior, and multi-sample `ShakeDetector` filtering.

### 4.3 Dashboard (`dashboard_screen.dart`)
- **Incorrect Outputs & Missing Features:**
  - `dashboard_screen.dart:138, 221`: Hardcodes `'Image analysis — no model bundled yet'` and `'No vision model bundled yet'` despite `assets/models/object_detector.tflite` being bundled and active.
  - `providers.dart:69-95`: `modelStatusProvider` omits `object_detector.tflite` (EfficientDet-Lite0, 80 classes).
  - `dashboard_screen.dart:58-73`: `Recent activity` is hardcoded (`'Nothing saved yet...'`), disconnected from VisualMemory and SharedContext stores.
  - **Missing Dashboard Requirements from Product Vision:** Real-time camera & microphone permission indicators, offline availability status, and all 7 module cards with distinctive visual hierarchy, honest status badges, and direct quick actions.
- **Required Tests:** Widget test with mocked `SharedPreferences` containing saved observations/messages and mocked `Permission` states verifying live `Recent activity`, live permission pills, and accurate 3-model status.

### 4.4 GestureMind (`lib/features/gesturemind/**`)
- **Critical Layout Crash:** `gesturemind_screen.dart:88-112` & `329-342` put `PrimaryAction`/`SecondaryAction` directly inside unbounded `Row`s.
- **Error / Lifecycle / Model Integration Problems:**
  - `_onResultError` (`gesturemind_controller.dart:249-255`) sets `status = GestureMindStatus.error`, then calls `unawaited(stop())` which resets `status = GestureMindStatus.idle` (`line 315`), silently hiding the error behind `EmptyState`.
  - `.catchError` on `_loadEngine()` (`lines 241-246`) sets `errorCode`/`errorMessage` without setting `status = GestureMindStatus.error`, making model load failures invisible.
  - `start()` (`lines 129-156`) awaits `camera.initialize()` and `HandLandmarker.create()` without re-checking `_generation` or `_disposed` between awaits (race condition if user navigates away or stops mid-start).
  - `AppLifecycleListener` (`lines 350-358`) calls `stop()` on `paused`/`detached`, leaving user in idle state with no resume banner; does not hook `inactive`/`hidden`.
  - **Unthrottled Feedback (`lines 235-239`):** While UI updates are throttled (`100 ms`), `AppFeedback.light()` and `AppVoice.announce()` fire on **every frame**, creating audio/vibration spam when Spoken Feedback is on.
  - **Coordinate-Frame Mismatch Risk (`lines 179-189, 225`):** `HandLandmarker.detectAsync` receives unrotated camera frames with `rotationDegrees`; verify on physical device whether MediaPipe returns normalized landmarks in unrotated sensor coordinates or rotated upright coordinates—if unrotated, `flattenHandLandmarks` feeds sideways/upside-down coordinates into the HaGRIDv2 MLP whenever sensor orientation != 0!
  - **UX Gaps:** Prediction panel has cramped `Expanded(flex: 4)` space on portrait phones; no explicit "Repeat speech" + "Clear prediction" workflow; `PreviewTransform` lacks `==` override (`shouldRepaint` always returns `true`).
- **Required Tests:** Widget test rendering `GestureMindScreen` under `AppTheme.buildTheme(...)` in all states (`idle`, `starting`, `running`, `error`, `permission`, `unsupported`), controller tests for `_onResultError` preservation, `_generation` cancellation mid-`start()`, TTS throttling, and coordinate rotation parity test on physical device.

### 4.5 MindPicture (`lib/features/mindpicture/**`)
- **Missing Functionality & Model Integration Bugs:**
  - **No bounding box overlay:** `mindpicture_screen.dart:114-122` only draws `Image.file(...)` with `fit: BoxFit.cover` and never paints `DetectedObject(left, top, right, bottom)` boxes or labels over the photo.
  - **Hardcoded image width (`640`):** `MediaPipeObjectDetectorService.detect` (`object_detection.dart:71-81`) discards `result.imageWidth` and `result.imageHeight`, so `MindPictureController.imageWidth` remains `640` (`mindpicture_controller.dart:11, 20`), distorting `horizontalPosition()` whenever the JPEG width != 640 (and making scaled bounding boxes impossible without actual pixel dimensions).
  - **AspectRatio double-nesting:** `_previewBox` (`mindpicture_screen.dart:156-160`) wraps `CameraPreview` in `AspectRatio`, which already wraps itself in `AspectRatio` internally.
  - **Missing `AppLifecycleListener`:** Camera & `ObjectDetector` are never paused/released when backgrounded (`mindpicture_controller.dart`).
  - **Empty-detection trap:** When 0 objects are detected (`!hasResult`), `Clear` and `Read result aloud` are hidden (`mindpicture_screen.dart:135, 141`), stranding the captured photo on screen; also lacks a distinct `PermissionState` with `openAppSettings()` and a "Save to VisualMemory" action.
- **Required Tests:** Controller tests using actual `imageWidth`/`imageHeight` from detector results; widget test verifying `CustomPaint` bounding boxes render over captured image, empty-detection state still exposes Clear + spoken `"No supported objects detected"`, and camera permission denial renders `PermissionState`.

### 4.6 SharedContext (`lib/features/sharedcontext/**`)
- **Persistence Bug:** `SharedContextScreen:35` instantiates `SharedContextController()` using `InMemoryConversationStore()` instead of `PreferencesConversationStore`. All conversation history vanishes on navigation.
- **Broken State & Composer Interactions:**
  - `SharedContextController` (`lines 25-26`) ignores `_recognizer.statuses`; when Android `speech_to_text` ends on silence (`'done'`/`'notListening'`), UI stays stuck showing `Listening` and `Stop listening`.
  - `Text` vs `Speech` chip (`lines 187-196`) only sets a label string; selecting `Text` leaves `Start listening` enabled and provides no dedicated text composer workflow or send action.
  - `startListening()` (`sharedcontext_controller.dart:81`) clears `draft = ''` unconditionally, and `_onChanged` (`sharedcontext_screen.dart:51-53`) overwrites `_draftController.text` without preserving cursor selection.
  - `SharedContextStatus.unsupported` (`sharedcontext_screen.dart:107-111`) replaces the entire screen with `ErrorState(..., retryLabel: 'Dismiss')` (no `onRetry` callback -> button doesn't even render, and text communication is completely blocked!).
  - No speech settings quick access (rate/stop speaking) and no `stopSpeaking()` method on `SpeechSynthesizer` / `SharedContextController`.
- **Required Tests:** `PreferencesConversationStore` roundtrip tests, `statuses` auto-stop transition test, `unsupported` STT still allowing text chat + TTS, `Text` vs `Speech` mode widget test, and `GoRouter` navigation persistence test.

### 4.7 SafePath (`lib/features/safepath/**`)
- **Missing Implementation:** `safepath/data` and `safepath/domain` contain only `.gitkeep`. `safepath_screen.dart` is purely static informational copy despite `EfficientDet-Lite0` (`object_detector.tflite`) now being verified and bundled.
- **Scope Boundary:** No validated monocular depth model exists yet (`docs/OBSTACLE_MODEL_RESEARCH.md`). SafePath MUST NOT fake distances, collision prevention, or proximity vibration alerts. Instead, it can deliver genuine **supplementary 2D visual awareness** (live/periodic camera object framing with `left / middle / right` position cues + spoken option + explicit mobility-aid disclaimer) and cleanly isolate a `DepthEstimationService` interface for future depth integration.
- **Required Tests:** Unit tests for awareness frame throttling and non-depth safety wording; widget tests verifying honest visual-awareness disclaimer and absence of distance/collision claims.

### 4.8 VisualMemory (`lib/features/visualmemory/**`)
- **Persistence Bug:** `VisualMemoryScreen:29` constructs `VisualMemoryController()` with `InMemoryObservationStore()` instead of `PreferencesObservationStore` (or `sqflite`, which is in `pubspec.yaml` unused). Data disappears on route switch or app restart.
- **Form Bug (`100% -> 90%` in video):** `_AddObservationForm` (`visualmemory_screen.dart:231-270`) omits `onChanged` on `_name`, leaving `Save observation` disabled after typing until another widget calls `setState()` (the slider). Plus `showAppSheet` (`app_sheet.dart:11-38`) lacks `viewInsets.bottom` padding & scroll wrapper, causing keyboard resize collisions.
- **UX & Feature Gaps:**
  - Duplicate `Add observation` buttons (`lines 129-133` + `lines 157-165`) when list is empty.
  - No image capture / photo thumbnail attachment or one-tap save from MindPicture detections.
  - Displays only `HH:MM` (`line 198`)—no date or human-readable age (`"2h ago"`, `"3 days ago"`) and no prominent stale explanation when `isStale()` (`> 6h`) triggers.
- **Required Tests:** `PreferencesObservationStore` persistence roundtrip, `Observation.isStale()` and `toJson`/`fromJson` tests, widget test typing into `_AddObservationForm` enabling `Save observation` immediately without touching the slider while keeping `100%`, and keyboard-inset sheet layout test.

### 4.9 BioSense (`lib/features/biosense/**`)
- **UI & Lifecycle Bugs:**
  - `biosense_screen.dart` bypasses shared design tokens/widgets (`Card`, `FilledButton`, `LinearProgressIndicator`), lacks `SafeArea`, and lacks `PermissionState` + `openAppSettings()` when mic access is denied.
  - `BioSenseController` (`biosense_controller.dart`) has no `AppLifecycleListener` (backgrounding mid-recording never stops the mic), and `dispose()` (`lines 148-152`) does not stop active capture or delete orphaned `neurosense_biosense.wav`.
  - `_parseWav` (`audio_features.dart:53`) trusts `dataLength` without clamping to `bytes.length - dataOffset`.
  - **Missing Features:** Does not display the 10 supported ESC-50 animal classes (`cat`, `cow`, `crow`, `dog`, `frog`, `hen`, `insects`, `pig`, `rooster`, `sheep`), lacks live recording duration / timer, and does not save local experiment history (while keeping results separate from accessibility claims). Also update stale per-class table in `research/evaluation/BIOSENSE_BASELINE_REPORT.md` to match `research/evaluation/biosense-esc50-mlp-v1.json` (`0.4337` acc / `0.4300` macro-F1).
- **Required Tests:** `_parseWav` truncated-chunk guard test, `dispose()` mid-recording cleanup test, history store tests, widget tests for supported classes and `PermissionState`.

### 4.10 Research Lab (`lib/features/research_lab/**`)
- **Gaps & Incorrect Fields:**
  - `experimentReportsProvider` (`research_lab_screen.dart:106`) assigns `manifest.metrics['source']` to `trainedAt` instead of `raw['trained_at']` or `metadata['trained_at']`.
  - `DataTable` (`lines 241, 246-247`) truncates class labels to 4 characters (`roos`, `inse`, `no_g`).
  - Does not surface bundled dataset metadata (`hagridv2_singlehand.jsonl` / `biosense_esc50.jsonl` provenance, WLASL100 metadata summary) or MindPicture `object_detector.tflite` model card.
  - **Missing Functionality:** No export or share report action (JSON/Markdown/CSV).
- **Required Tests:** Real asset bundle loading test (replacing `fakeReport()` override), export formatting unit test, and confusion matrix rendering test.

### 4.11 Settings & Android Native (`settings_screen.dart`, `android/**`)
- **Bugs & Risks:**
  - `AndroidManifest.xml:41` sets `android:foregroundServiceType="specialUse"` on `ShakeForegroundService` with `targetSdk = 36`, **missing** `<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />` (throws `SecurityException` on Android 14+).
  - `ShakeForegroundService.kt:94-99` calls `startActivity` from a background service, which Android 10–16 Background Activity Launch (BAL) restrictions block when `!MainActivity.isForeground`.
  - `SettingsNotifier.build()` and `NeuroSenseApp.initState()` never reconcile `backgroundShakeEnabled == true` on app start; `SettingsScreen` (`lines 149-151`) has no `try/catch` around `BackgroundShakeService().start()/stop()`.
  - `SettingsScreen` Text Size slider caps at `1.6×` (`line 108`) despite `AppTokens.maxTextScale = 2.0`, uses plain `SwitchListTile`/`Slider` instead of `AccessibleToggle`/`AccessibleSlider`, and `"Delete local preferences"` does not clear VisualMemory or SharedContext local stores.
  - `AndroidManifest.xml` `<queries>` lacks `android.intent.action.TTS_SERVICE` and `android.speech.RecognitionService` (needed on Android 11+ for reliable package visibility).
- **Required Tests:** `BackgroundShakeService` error-handling tests, manifest permission check, Settings `2.0×` scale + delete-all-local-data widget test, and physical Android 14+ foreground service test.

---

## 5. Baseline Verification Results (Observed Command Output at `HEAD ae65128`)

| Suite | Command | Result | Scope / Limitations |
|---|---|---|---|
| **Python Unit Tests** | `PYTHONPATH=engines/python python3 -m unittest discover -s tests/python -v` | **36 passed in 0.134s** (`OK`) | Pure Python NN, Bio features, HaGRID loader, training pipeline |
| **Backend Integration** | `PYTHONPATH=backend/fastapi:.python_pkgs python3 -m unittest discover -s tests/integration -v` | **8 passed in 0.107s** (`OK`) | FastAPI `TestClient` w/ SQLite; Flutter does not call backend |
| **C++ Engine** | `ctest --test-dir engines/cpp/build --output-on-failure` | **2/2 passed in 0.01s** | `cpp_engine_unit` + `cpp_parity` |
| **JS Engine** | `node --test tests/javascript/` | **3/3 passed in 72.3ms** | Unit + fixture parity |
| **Flutter Tests** | `PUB_CACHE=/storage/.pub-cache /storage/flutter/bin/flutter test --no-pub -r expanded` | **58 passed in ~4s** | **Mocks** camera, MediaPipe, TFLite, STT, record, stores; never uses `AppTheme.buildTheme` on `GestureMindScreen` or `GoRouter` shell integration |
| **Dart Parity CLI** | `PUB_CACHE=/storage/.pub-cache /storage/flutter/bin/dart run tool/parity_check.dart` | **Passed** (`dart_vs_expected_max_abs_diff=0.000e+0`) | Synthetic fixture |
| **Exported Model Parity** | `verify_exported_model.py` (HaGRID + BioSense) | **Passed** (`max |diff| = 2.029e-09`, `4.920e-09`) | Zero-vector synthetic input |
| **Flutter Analyze** | `flutter analyze --no-pub` | **Exited 1 — 47 `info` issues** (0 errors, 0 warnings) | Flutter 3.50 `material_ui` migration deprecations (`40`), `accelerometerEvents` deprecated (`1`), `prefer_const_constructors` (`3`), `unnecessary_import` (`2`), `sort_child_properties_last` (`1`) |
| **Physical Android Device** | None (`adb` not connected; video evidence only) | **Not Run (Device-only)** | Camera FPS/rotation/mirroring, MediaPipe live landmarks, EfficientDet-Lite0 box alignment, live STT/TTS, BioSense mic, TalkBack, Android 14+ `ShakeForegroundService` |
