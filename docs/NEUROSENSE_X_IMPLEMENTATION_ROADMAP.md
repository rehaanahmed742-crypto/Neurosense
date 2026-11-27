# NeuroSense X — Implementation Roadmap & Redesign Specification (Milestone 1)

**Date:** 2026-11-27  
**Target Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x` (`HEAD ae65128`)  
**Status:** Milestone 1 deliverable — **awaiting user approval before any application source edits.**

---

## 1. Engineering & Delivery Rules

1. **One milestone / one feature at a time:** No broad sweeping rewrites across untouched modules. Each milestone ends with file diffs, test outputs, device-test checklist, storage check, and explicit user review before advancing.
2. **Honesty first:** Preserve real model pipelines (HaGRIDv2 11-class MLP, BioSense 10-class ESC-50 MLP, EfficientDet-Lite0 80-class COCO TFLite, MediaPipe HandLandmarker). Never fake predictions, ISL translation, distances, or obstacle proximity.
3. **Structured per-feature gate:** Every feature repair will be proposed and verified using:
   `CURRENT PROBLEM` → `ROOT CAUSE` → `PROPOSED SOLUTION` → `FILES TO CHANGE` → `EXPECTED USER EXPERIENCE` → `ACCEPTANCE CRITERIA` → `TESTING PROCEDURE` → `ACTUAL RESULT`.
4. **Disk safety:** Never run `flutter clean` or delete Gradle/Pub caches or models/datasets without explicit approval. Keep incremental build footprint minimal on `/run/media/irfan/0ADF-7DAE` (29 GB free) and avoid writing to `/` (3.1 GB free).

---

## 2. Screen-by-Screen Redesign & Repair Proposal

### A. Reusable Design System & Midnight Theme (`app_tokens.dart`, `app_theme.dart`, `shared/widgets/*`)
- **Visual Direction:** Midnight-first interface (`#080D18` deep navy ground, `#0F1626` surface, `#18233A` elevated surface, `#22D3EE` electric cyan primary, `#2DD4BF` teal secondary, subtle cyan glow only on active hero/recording states, consistent `12/16/24 px` radii, `16/24 px` gutters, zero unnecessary card borders except High Contrast mode).
- **Theme Policy:** Midnight Dark default (`darkMode = true`), synchronized with Android `LaunchTheme`/`NormalTheme` dark window background (`#080D18`) so cold starts never flash blinding white, plus clean Light and High Contrast modes.
- **Button & Typography Fixes:**
  - Fix `minimumSize: Size.fromHeight(52)` -> `Size(AppTokens.minTouchTarget, AppTokens.primaryButtonHeight)` so buttons work safely inside `Row`, `Wrap`, and `Column` without crashing layout (`expand: true` opt-in for full-width CTAs).
  - Fix double text scaling (`fontScale²`) by applying scaling in one place (`MediaQuery.textScaler`) and defining complete `TextTheme` roles (`displayLarge` through `labelSmall`).
  - Optionally bundle a clean sans-serif font (e.g., Inter / Plus Jakarta Sans) or document reliance on system font so OEM Android custom fonts do not distort readability for low-vision users.
  - Eliminate raw `Card`/`FilledButton`/`OutlinedButton` usage in BioSense, Settings, and Router fallback; standardize on `AppCard`, `PrimaryAction`, `SecondaryAction`, `IconAction`, `StatusPill`, `ConfidenceMeter`, and `StateView`.

### B. Application Shell & Navigation (`app_router.dart`, `app_shell.dart`, `app.dart`, `shake_detector.dart`)
- **Router Shell (`ShellRoute`):**
  - Wrap `ShellRoute` body in `SafeArea(bottom: false)` (or `Scaffold` top inset handling) so no screen title, photo, or card ever enters the Android status bar/notch.
  - Replace default `MaterialPage` transitions on flat sibling tabs with `NoTransitionPage` (or opaque `150 ms` cross-fade over `scaffoldBackgroundColor`) to eliminate blank white flashes during navigation.
  - Provide a clean 5-destination mobile bottom bar: `Dashboard`, `GestureMind`, `SharedContext` (rendered cleanly—either a styled raised center pill/icon that properly owns index 2 without an invisible ghost `NavigationDestination` pill sticking out behind it, respecting `MediaQuery.padding.bottom`), `MindPicture`, and `More` sheet (`SafePath`, `VisualMemory`, `BioSense`, `Research Lab`, `Settings`).
  - Tablet/Desktop (`>= 600 px` / `>= 1000 px`): Persistent `NavigationRail` (compact vs extended) with identical `AppNavigation` single source of truth.
  - Android Back handling: When on a non-Dashboard route, system Back returns to `Dashboard` before exiting; clean `ErrorState` router fallback.
- **Shake Gesture Repair:**
  - Gate in-app `ShakeDetector` behind an explicit preference, switch to `userAccelerometerEventStream()` (gravity excluded) with multi-reversal burst detection so normal phone tilting never hijacks navigation to GestureMind.

### C. Dashboard (`dashboard_screen.dart`, `providers.dart`)
- **Header:** Brand badge (`NeuroSense X`), dynamic greeting, settings quick-access button, and compact readiness status pill (`Offline Ready · 3 On-Device Models`).
- **Hero Card:** Refined `OrbHero` (restrained radial cyan glow, zero busy clutter) with prominent `Start Assistance` CTA and direct quick-launch row for `GestureMind`, `MindPicture`, `SharedContext`.
- **Real System Status Card:**
  - **Bundled Models:** Dynamically list all 3 bundled offline models: `GestureMind (HaGRIDv2 MLP, 11 classes, 93.90%)`, `MindPicture (EfficientDet-Lite0 TFLite, 80 COCO classes)`, and `BioSense (ESC-50 MLP, 10 classes, 43.37% experimental)`. Remove hardcoded `"No vision model bundled yet"`.
  - **Live Permissions & Offline Readiness:** Query camera & microphone permission states (`granted` / `not requested` / `denied`) + confirm 100% offline local inference capability.
- **7 Module Cards (Consistent Hierarchy):** Grid/list covering `GestureMind`, `MindPicture`, `SharedContext`, `SafePath`, `VisualMemory`, `BioSense`, `Research Lab`—each with distinct icon, honest capability summary, live status pill (`Ready`, `Experimental`, `Local Only`, `2D Awareness`), and 1-tap action.
- **Live Recent Activity Card:** Reads latest items from persisted `PreferencesObservationStore` (VisualMemory) and `PreferencesConversationStore` (SharedContext), updating immediately whenever the user saves an observation or message.

### D. Module 1 — GestureMind (`gesturemind_*`)
- **Layout Fix & UX:** Replace unbounded `Row` buttons with responsive header/action bar (`Wrap`/`Expanded`), keeping camera preview spacious (~65% height on portrait, split-pane on tablet/desktop).
- **Workflow:** Request camera permission (`PermissionState` with `Open Settings` if permanently denied) -> live `CameraPreview` + front/back camera switch button -> MediaPipe `HandLandmarker` 21-point skeleton overlay -> verify upright coordinate transform before `flattenHandLandmarks` (42 features) -> HaGRIDv2 MLP inference -> prediction card showing gesture label, confidence threshold selector (`50%–80%`), `ConfidenceMeter`, clear 11-class non-ISL badge, `Speak`, `Repeat`, and `Clear` buttons.
- **Lifecycle & Throttling:** Pause/resume cleanly with `AppLifecycleListener`; guard async awaits against `_generation`/disposal; throttle auto-TTS & haptics per gesture change + cooldown (`>= 1.5s`) instead of firing every frame; preserve error state instead of letting `stop()` overwrite it with `idle`.

### E. Module 2 — MindPicture (`mindpicture_*`)
- **Workflow:** Live back-camera preview (`AspectRatio` single-nested) -> `Capture and analyse` -> real `EfficientDet-Lite0` inference (`object_detector.tflite`) -> **render crisp `CustomPaint` bounding boxes + confidence labels** scaled using actual `result.imageWidth` & `result.imageHeight` (fixing hardcoded `640`) -> detected object cards sorted by confidence with `left / middle / right` image position -> accessible spoken summary (`Read result aloud` / `Stop` / `Repeat`) + `Clear` (always visible even on 0 detections) + optional `Save to VisualMemory` action.
- **Lifecycle & Honesty:** Add `AppLifecycleListener` pause/release; add `PermissionState` with `Open Settings`; clearly note 2D image positions are not distance/depth measurements.

### F. Module 3 — SharedContext (`sharedcontext_*`)
- **Persistence:** Wire `PreferencesConversationStore` via Riverpod provider so messages persist across navigation and restarts, and feed Dashboard `Recent activity`.
- **Two-Way Accessible Workflow:**
  - **Mode Switch (`Speech` vs `Text`):** Selecting `Text` focuses an immediate message composer (`Send` + `Speak aloud` buttons) and disables/collapses live mic capture; `Speech` shows big `Start/Stop listening` CTA, live mic status pill, editable transcript (cursor-safe, preserved on mic stop), `Confirm & add`, `Speak draft`, `Stop speaking`, and speech-rate quick toggle.
  - **STT Lifecycle Fix:** Subscribe to `_recognizer.statuses` so Android auto-stop on silence resets `Listening` -> `Ready` immediately.
  - **STT Unavailable Fallback:** `unsupported` status displays a dismissible banner while keeping full text typing + TTS conversation active.
  - **Future Gesture Bridge:** Display explicit, honest note that GestureMind supports 11 static gestures (not continuous sign-language translation) and include a clean optional "Insert last GestureMind label" or quick-phrase helper only if backed by real GestureMind output, without rewriting user intent.

### G. Module 4 — SafePath (`safepath_*`)
- **Honest Visual Awareness Workflow (No Fake Depth/Obstacles):**
  - Upgrade from static placeholder screen to a working **2D Visual Awareness** mode backed by the verified `EfficientDet-Lite0` detector: manual or interval camera scan listing detected objects (`person`, `chair`, `car`, `bicycle`, etc.) grouped by horizontal zone (`Left`, `Ahead / Center`, `Right`) with optional spoken summary.
  - **Strict Safety Guardrails:** Prominent persistent banner stating *"Supplementary 2D visual awareness only — cannot measure distance, depth, drop-offs, or collisions. Not a replacement for a white cane, guide dog, or mobility aid."* Zero proximity vibration alerts without a validated depth model.
  - Isolate a `DepthEstimator` domain interface so a future validated monocular depth TFLite model can plug in cleanly later.

### H. Module 5 — VisualMemory (`visualmemory_*`)
- **Persistence & Integration:** Switch default store from `InMemoryObservationStore` to `PreferencesObservationStore` (or `sqflite` with schema migration) shared with Dashboard `Recent activity`.
- **UX & Bug Fixes:**
  - Remove duplicate empty-state `Add observation` button.
  - Fix `_AddObservationForm` (`onChanged` on `Object name` + `SingleChildScrollView` + `MediaQuery.viewInsets.bottom` padding on `showAppSheet`) so `Save observation` activates immediately and `100%` stays `100%`.
  - Allow attaching a local camera snapshot or importing directly from a MindPicture detection (`objectName`, `relativePosition`, `confidence`, optional local `imagePath`).
  - Render full timestamp (`date + HH:MM`), relative age (`"5m ago"`, `"8h ago"`), and prominent amber warning pill (`"May be outdated — verify before relying on it"`) for observations older than 6 hours.

### I. Module 6 — BioSense (`biosense_*`) & Module 7 — Research Lab (`research_lab_screen.dart`)
- **BioSense:** Migrate UI to shared `AppCard`/`PrimaryAction`/`ConfidenceMeter`/`PermissionState` + `SafeArea`; list the 10 supported ESC-50 animal classes (`cat..sheep`) clearly; add live recording elapsed timer; stop & delete temp WAV cleanly in `dispose()` and `AppLifecycleListener`; guard truncated WAV chunks in `_parseWav`; persist local experiment log (kept separate from accessibility claims) with clear `Experimental · 43.37% test accuracy` framing.
- **Research Lab:** Fix `trainedAt` extraction (`raw['trained_at']`), show full class names (no 4-char truncation), surface dataset metadata (`hagridv2_singlehand.jsonl`, `biosense_esc50.jsonl`, `WLASL_v0.3.json` stats) and MindPicture EfficientDet-Lite0 model metadata, and add genuine `Export Report (JSON / Markdown)` + copy/share actions. Also align stale per-class rows in `research/evaluation/BIOSENSE_BASELINE_REPORT.md` with `biosense-esc50-mlp-v1.json`.

### J. Settings, Accessibility & Android Native (`settings_screen.dart`, `android/**`)
- Add `FOREGROUND_SERVICE_SPECIAL_USE` permission and Android 11+ `<queries>` (`TTS_SERVICE`, `RecognitionService`) to `AndroidManifest.xml`; handle Android 10–16 BAL restrictions gracefully (use full-screen / high-priority notification intent or keep shake opt-in clearly scoped to in-app / foreground-notification flow); reconcile `backgroundShakeEnabled` on startup; wrap `BackgroundShakeService` channel calls in `try/catch`; expand Text Size slider to `0.8×–2.0×`; update `Delete local data` to wipe VisualMemory and SharedContext stores if chosen; run full TalkBack semantics, touch-target (`>= 48dp`), and contrast audit.

---

## 3. Recommended Implementation Order

| Milestone | Scope | Key Dependencies | Est. Effort |
|---|---|---|---|
| **Milestone 1** *(Current)* | Complete Audit & Roadmap (`docs/NEUROSENSE_X_COMPLETE_AUDIT.md`, `docs/NEUROSENSE_X_IMPLEMENTATION_ROADMAP.md`) | None | Done |
| **Milestone 2** | Design System, Midnight Theme, `ShellRoute`/`SafeArea`, Shake Fix & Live Dashboard | Fixes `Size(infinity, 52)` crash & white flashes blocking everything else | Medium |
| **Milestone 3** | GestureMind Repair & UX Improvement (camera, landmarks, MLP, throttled TTS, lifecycle) | Milestone 2 button/theme fix | Medium |
| **Milestone 4** | MindPicture Repair & UX Improvement (bounding boxes, real `imageWidth`, lifecycle, spoken output) | Milestone 2 | Medium |
| **Milestone 5** | SharedContext Complete Communication Workflow (persisted store, `statuses`, Speech vs Text composer, TTS) | Milestone 2 | Medium |
| **Milestone 6** | VisualMemory Genuine Storage & Retrieval (persisted store, form fix, age/stale warnings, photo/MindPicture link, Dashboard feed) | Milestone 2 + 4 | Medium |
| **Milestone 7** | BioSense & Research Lab Improvements (design system, lifecycle WAV cleanup, experiment history, report export, doc metric sync) | Milestone 2 | Medium |
| **Milestone 8** | SafePath Improvements Within Validated Capabilities (honest 2D visual awareness via EfficientDet-Lite0 + `DepthEstimator` seam) | Milestone 4 | Small–Medium |
| **Milestone 9** | Accessibility (TalkBack/contrast/2.0× scale), Android 14+ Service Hardening, Performance & Full Regression Suite | Milestones 2–8 | Medium |
| **Milestone 10** | SafePath MiDaS v2.1 Small Depth, Bilingual ISL + ASL Translation (`isl-bimanual-mlp-v1`, `isl-temporal-seq-v1`, `asl-temporal-seq-v1`), & BioSense 2.0 Multimodal Living-Being Intelligence (+ Pose Landmarker & YAMNet) | Milestones 7–9 | **Completed (All 9 On-Device Models Bundled, Automated Suites Verified, Android APKs/AAB Built)** |

*(Note: After approval, Milestone 2 should come first because the `AppTheme` `Size.fromHeight(52)` bug and missing `SafeArea`/opaque transitions affect every screen, OR if you prefer tackling GestureMind's crash immediately alongside the button fix, let us know which screen/milestone to start with.)*

---

## 4. Risks & Storage Requirements

### Current Disk Inventory (Verified)
| Location / Volume | Total | Used | Free | Notes |
|---|---|---|---|---|
| `/` & `/storage` (`/dev/nvme0n1p1`) | 70 GB | 63 GB | **3.1 GB** | Holds `/storage/flutter` (2.4 GB), `/storage/.gradle` (7.1 GB), `/storage/Android` (3.2 GB), `/storage/.pub-cache` (397 MB), `/storage/Projects/neurosense-x` (112 KB stray copy) |
| `/home` (`/dev/nvme0n1p6`) | 55 GB | 48 GB | **3.9 GB** | Home & agent caches |
| USB `/run/media/irfan/0ADF-7DAE` (`/dev/sda1`) | 60 GB | 31 GB | **29.0 GB** | Holds full `neurosense-x` repo (7.7 GB total: `apps/flutter_app/build` = 6.9 GB, `.dart_tool` = 719 MB, `.python_pkgs` = 338 MB, assets = 23 MB) |

### Build Storage Impact & Safety Plan
- **Existing build outputs (`apps/flutter_app/build`):** `6.9 GB` (`build/app` 4.2 GB + plugin intermediates; contains `app-debug.apk` 253 MB and `app-release.apk` 108 MB).
- **Incremental Dart/Flutter edit + `flutter test`:** `< 50 MB` additional storage on USB drive; ~0 MB on `/`.
- **Incremental `flutter build apk --debug` or `--release` (without `flutter clean`):** ~`100–350 MB` temporary Gradle/DEX churn in `/storage/.gradle` and USB `build/`. **Safe** as long as `/` stays above `~1.5 GB` free and Gradle daemon memory does not dump large heap files (`gradle.properties` allows `-Xmx8G`, watch `/` free space before APK builds!).
- **DO NOT run `flutter clean`:** Rebuilding from scratch would re-create `~6.9 GB` of intermediates and stress `/storage/.gradle` / `/` free space.
- **No dataset/model downloads:** WLASL videos or new large TFLite models will NOT be downloaded without explicit user approval.

### Key Engineering Risks
1. **Unrotated vs Rotated MediaPipe Landmarks (`GestureMind`):** Must verify on a real Android phone whether `mediapipe_vision` returns landmarks in sensor coordinates or upright coordinates; feeding unrotated `(x, y)` into the HaGRIDv2 MLP in portrait mode would degrade accuracy dramatically.
2. **Android 14+ Foreground Service & BAL Restrictions:** Even after adding `FOREGROUND_SERVICE_SPECIAL_USE`, Android 10–16 blocks silent `startActivity()` from background services when screen is locked/off; lock-screen shake behavior must be tested on physical Android 14/15/16 hardware and documented honestly if Android only allows posting a heads-up/full-screen notification.
3. **Physical-Device Gap:** Unit/widget tests mock camera, MediaPipe, TFLite, STT, TTS, and microphone hardware. Every milestone must track a clear list of **Device-Only Verification Steps** until run on a real Android phone via `adb`.
