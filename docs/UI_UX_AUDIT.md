# NeuroSense X — UI/UX and functionality audit

**Date:** 2026-11-26
**Phase:** 1 — audit only. No source files were changed.
**Method:** static inspection of all Dart sources, router, tests, dependency
usage, APK archive contents and manifest; user-supplied screenshots were used
as UI evidence. No physical-device test was run by the assistant, so runtime
claims below are explicitly marked as *verified in tests* or *unverified*.

## 0. Verified baseline facts

- Git: clean at `edd9920`, branch `master`.
- Flutter 3.50.0 / Dart 3.14.0; Android SDK 36, JDK 21, release APK built and
  verified (`app-release.apk`, 112,968,579 bytes, CRC clean).
- APK contains both trained manifests and the MediaPipe model:
  - `assets/flutter_assets/assets/models/hagridv2-singlehand-mlp-v1.json` (72,700 B)
  - `assets/flutter_assets/assets/models/biosense-esc50-mlp-v1.json` (39,612 B)
  - `assets/flutter_assets/assets/mediapipe/hand_landmarker.task` (7,819,105 B)
- APK permissions: `CAMERA`, `RECORD_AUDIO`, `VIBRATE`, read/write external
  storage, network state. minSdk 28, targetSdk 36.
- Last verified test run (before this audit): `flutter analyze` 0 errors /
  0 warnings; `flutter test` 33 passed; Python 36, C++ 2, JS 3, backend 8.

---

## 1. Navigation and information architecture

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| N1 | Each screen builds its own `AppShell`, producing a separate `Scaffold` and navigation widget per route; no shared shell/animation. | `app_shell.dart`; every feature screen wraps itself in `AppShell` | `AppShell` was placed inside screens instead of in the router via `ShellRoute`. | High | Move the shell to a `ShellRoute` in `app_router.dart`; screens return only their body. |
| N2 | On mobile, secondary screens (SafePath, VisualMemory, BioSense, Research Lab) show **Dashboard** as the selected bottom item. | `app_shell.dart:64-97` | `mobileIndices.contains(selectedIndex) ? index : 0` maps any secondary route to index 0. | Medium | Keep all nine destinations reachable from the bottom bar via a "More" sheet, or show the correct active item from an explicit route→tab map. |
| N3 | Error route is a bare `Scaffold` with no app navigation or branding. | `app_router.dart:42-50` | `errorBuilder` was never designed with the shell. | Low | Use the same shell and branded empty/error state. |
| N4 | Desktop rail uses a generic `auto_awesome` icon with no product wordmark or section grouping. | `app_shell.dart:39-55` | No branding component in the design system. | Low | Add a branded rail header and grouped primary/secondary destinations. |

## 2. Dashboard

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| D1 | "Inference models: **None loaded** — train with real data first" is factually wrong; two real models ship in the APK. | `dashboard_screen.dart:41` | Hardcoded copy from the pre-model phase was never updated. | **High** | Read bundled manifest metadata at runtime; show real model names/versions and test metrics. |
| D2 | Seven identical feature tiles in a grid — explicitly the visual pattern the user rejects. | `dashboard_screen.dart:58-74` | Dashboard iterates `AppShell.destinations` mechanically. | High | Replace with one primary action, three quick actions, recent activity, then a compact secondary list. |
| D3 | No "Start Assistance" action, no prioritisation, no recent activity, no saved observations. | `dashboard_screen.dart` entire body | Dashboard was built as a status page, not a task launcher. | High | Add prominent primary CTA + priority actions + real recent items from local storage. |
| D4 | Static greeting "Good to see you." with no name, time or personalisation. | `dashboard_screen.dart:27` | No user profile/settings model for a name. | Low | Add optional display name to settings; use time-of-day greeting as default. |
| D5 | Disclaimer repeated on dashboard and nearly every module, occupying prime vertical space. | `module_page.dart:83`, most screens | Copy was duplicated instead of surfaced once in Settings/About. | Medium | Keep a single short line on dashboard; move full text to Settings → About/Safety. |

## 3. GestureMind

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| G1 | Every frame result calls `notifyListeners()`, rebuilding the whole screen at camera cadence. | `gesturemind_controller.dart:184-214` | No throttling/debouncing of UI updates. | Medium | Throttle updates to ~5–10 Hz; only rebuild the prediction panel, not the whole tree. |
| G2 | `_engineCache.then(...)` can deliver an inference result for a frame captured **before** camera switch/stop. | `gesturemind_controller.dart:207-211` | No session/generation guard on async result callbacks. | Medium | Increment a generation counter on start/stop/switch; ignore stale results. |
| G3 | No app lifecycle handling: backgrounding the app leaves camera stream and MediaPipe task running. | `gesturemind_controller.dart` (no `WidgetsBindingObserver`) | Lifecycle was never wired to camera disposal. | High | Pause/stop on `AppLifecycleState.paused/detached`; resume only on explicit user action. |
| G4 | `dispose()` calls `unawaited(_releaseResources())`; camera disposal may outlive the widget. | `gesturemind_controller.dart:315-319` | `dispose` cannot be async. | Medium | Add an explicit `close()` called from route exit/lifecycle; keep `dispose` as fallback. |
| G5 | Landmark overlay alignment depends on `FittedBox(BoxFit.cover)` matching `PreviewTransform`; never validated on a device. | `gesturemind_screen.dart:188-236`, `preview_transform.dart` | Two independent cover-fit implementations; no device test. | Medium | Keep one transform implementation shared by preview and painter; add a widget test with synthetic landmarks. |
| G6 | TTS rate is hardcoded `0.5`; the Settings speech-speed value is ignored. | `gesturemind_screen.dart:45-49`, `providers.dart:16` | Settings value never reaches the controller. | Medium | Inject settings into the controller and call `setSpeechRate` from `AccessibilitySettings.speechRate`. |
| G7 | Status text in the shared `ModulePage` says "No trained model is loaded" even though GestureMind loads a real model. | GestureMind screen does not use `ModulePage`, but the copy constant is shared | Copy was written pre-model. | Medium | Replace with accurate model/capability status. |
| G8 | Camera-error UI shows a message but no recovery action other than the top Start button; no "open settings" deep link. | `gesturemind_screen.dart:118-136` | No dedicated permission-denied state with system-settings action. | Medium | Add distinct permission-denied / camera-unavailable states with actionable buttons. |

## 4. SharedContext

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| S1 | The module is **entirely informational**: no buttons, no input, no state, no conversation. | `sharedcontext_screen.dart` (whole file) | Not implemented beyond an explainer card. | **Critical** | Implement speech-to-text → editable text → text input → TTS with a real controller. |
| S2 | `speech_to_text` is declared in `pubspec.yaml` but imported by zero Dart files. | `pubspec.yaml:33`, grep result 0 imports | Dependency added in the initial scaffold, integration never done. | High | Wire it into a `SharedContextController` with permission and error states. |
| S3 | No conversation storage; backend conversation API exists but is not used by the app. | `lib/` has no repository/service; `backend/fastapi` has conversation endpoints | No local repository layer was built. | High | Add a local-first conversation repository (SQLite/SharedPreferences), with optional backend sync. |
| S4 | Requirements (editable transcript, clear, speak, message confirmation) have no UI. | `sharedcontext_screen.dart` | See S1. | High | Build the full flow described in the product spec. |

## 5. MindPicture

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| M1 | No capture, no image analysis, no OCR, no scene description — only explanatory text and a settings button. | `mindpicture_screen.dart` | No vision model or camera pipeline implemented for this module. | **Critical** | Clearly label as "not implemented"; implement only after a licensed, compatible model is chosen. |
| M2 | The single button navigates to Settings, unrelated to the module's core task. | `mindpicture_screen.dart:57-61` | Placeholder action. | Medium | Replace with "Capture image" once implemented; otherwise remove the misleading CTA. |
| M3 | Claims "Understand your surroundings through object detection, text reading..." in the description while nothing does that. | `mindpicture_screen.dart:19-22` | aspirational copy from the scaffold. | High | Rewrite copy to state current status honestly. |

## 6. SafePath

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| P1 | No obstacle detection, alerts or haptics; the `vibration` package is unused. | `safepath_screen.dart`, `pubspec.yaml:34` | Feature never implemented. | High | Label "under development"; add a real camera/obstacle pipeline only with a validated model. |
| P2 | Single button navigates to Settings ("Alert and speech settings") for a feature that does not exist. | `safepath_screen.dart:55-60` | Placeholder action. | Medium | Remove or replace with an honest "How it will work" sheet. |
| P3 | Copy implies alerts are minimised and uncertainty is shown, but no alerts exist. | `safepath_screen.dart:44-50` | aspirational copy. | Medium | Make copy future-tense and explicit about current status. |

## 7. VisualMemory

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| V1 | No storage at all: `sqflite` and `sqflite_common_ffi` are declared but unused. | `visualmemory_screen.dart`, `pubspec.yaml:25-26` | Repository layer never built. | **Critical** | Implement local observation repository (save/search/delete/clear) with timestamps and staleness labels. |
| V2 | Screen claims entries "can be searched, edited or deleted" while no entry can be created. | `visualmemory_screen.dart:38-46` | aspirational copy. | High | Rewrite copy; add an empty state with a real "Add observation" action. |

## 8. Research Lab

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| R1 | Status says "**No experiment has been run in this workspace**" — false; two real experiments produced committed reports and manifests. | `research_lab_screen.dart:19` | Hardcoded pre-experiment copy. | **High** | Read committed reports/manifest metadata and display real accuracy, macro-F1, labels and versions. |
| R2 | No metrics, confusion matrix, model list or experiment history shown. | `research_lab_screen.dart` | Static explainer card only. | High | Build a data-driven research dashboard from `research/evaluation/*.json` and bundled manifests. |
| R3 | No comparison between the two real models (HaGRID 11-class vs ESC-50 10-class). | — | No aggregation layer. | Medium | Add a small model comparison table with provenance and licence notes. |

## 9. Settings and persistence

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| T1 | Speech-speed slider is persisted but never applied to TTS. | `settings_screen.dart:113-120`, `gesturemind_screen.dart:48` | Missing provider→controller wiring. | Medium | See G6. |
| T2 | Text size max is 1.6×; accessibility users may need up to 2.0×. | `settings_screen.dart:104-111` | Arbitrary range. | Low | Extend range and add semantic labels/values on sliders. |
| T3 | No semantics labels on sliders or custom controls; no screen-reader hints for state changes. | `settings_screen.dart`, all screens | No `Semantics`/`Tooltip` anywhere in `lib/`. | High | Add semantic labels, tooltips and live-region announcements for state changes. |
| T4 | "Delete local preferences" clears only four SharedPreferences keys, not observations/conversations (none exist yet). | `settings_screen.dart:52-64` | Only settings are implemented. | Medium | Extend to all local data when repositories exist; show confirmation summary. |

## 10. Design system and visual quality

| ID | Problem | File / component | Root cause | Severity | Recommended solution |
|---|---|---|---|---|---|
| U1 | Palette is violet/electric blue on navy; user wants midnight/charcoal with **cyan/teal/electric blue** accents and restrained gradients. | `app_colors.dart`, `app_theme.dart` | Original palette choice never revisited. | High | New token set: midnight/charcoal backgrounds, cyan/teal primary, subtle gradients, no neon. |
| U2 | Every card has a visible border, producing "too many borders" and a dense feel. | `app_theme.dart:35-43` | `side: BorderSide` on global card theme. | Medium | Use elevation/tinted surfaces instead; reserve borders for high-contrast mode. |
| U3 | No reusable component library beyond `ModulePage` and `AppShell`; no states for loading, empty, error, permission, bottom sheets or dialogs. | `shared/widgets/` | Components were never built. | High | Create `AppButton`, `AppCard`, `StatusPill`, `StateView`, `PermissionState`, `AppSheet`, `AppDialog`, `LoadingView`. |
| U4 | Raw `TextStyle(fontSize: 18, ...)` used in several screens instead of theme typography. | `mindpicture_screen.dart:44`, `safepath_screen.dart:44`, `visualmemory_screen.dart:38`, etc. | Ad-hoc styling. | Medium | Use `theme.textTheme.*` everywhere. |
| U5 | Padding/radius values inconsistent (24/20/18/16/14, radii 20/16/14). | across screens | No spacing/radius tokens. | Medium | Introduce `AppSpacing` (4/8/12/16/24/32) and `AppRadius` (12/16/24). |
| U6 | No microanimations or smooth transitions; navigation replaces screens instantly. | `app_router.dart` | No page transitions configured. | Low | Add subtle `PageTransition`/fade+scale, respecting reduced-motion setting. |

## 11. Accessibility of the UI itself

| ID | Problem | Root cause | Severity | Recommended solution |
|---|---|---|---|---|
| A1 | No explicit `Semantics` labels/tooltips anywhere. | Not implemented | High | Add labels to icon buttons, status chips, sliders and result cards; use `Semantics` for hand/prediction state. |
| A2 | No haptic feedback despite `vibration` dependency and SafePath promise. | Not wired | Medium | Add `HapticFeedback` on important actions/results (with user setting). |
| A3 | Voice feedback exists only as a manual button in GestureMind; no voice feedback for errors/results elsewhere. | No shared TTS service | Medium | Add a shared TTS service honoring settings, with opt-in announcements. |
| A4 | State changes (permission denied, no hand, low confidence) are visual-only. | No announcements | High | Use `Semantics(liveRegion: true)` / TTS announcements. |
| A5 | High-contrast mode only changes card borders; no contrast-aware text/icon tokens. | `app_theme.dart:26-28` | Partial implementation. | Medium | Provide full high-contrast color scheme and remove translucent overlays in that mode. |

## 12. Error handling and lifecycle

| ID | Problem | File / component | Severity | Recommended solution |
|---|---|---|---|---|
| E1 | No global `FlutterError.onError` / zone error handler; unhandled exceptions just show Flutter's red screen. | `main.dart` | Medium | Install a global error handler with a safe recovery UI and structured logging. |
| E2 | Silent `catch (_) {}` blocks in camera disposal and result deletion hide failures. | `gesturemind_controller.dart:234,297,310`, `biosense_controller.dart:125` | Low–Medium | Log failures; show a non-blocking notice where user action matters. |
| E3 | No app lifecycle observer for camera/audio release on background. | controllers | High | Add `WidgetsBindingObserver` and stop capture when backgrounded. |
| E4 | Model parse errors are thrown into UI error strings rather than typed states. | controllers `catch (error)` | Low | Use the existing `Result` type (currently unused) or typed exceptions. |

## 13. Dependencies and dead code

| ID | Problem | Evidence | Severity | Recommendation |
|---|---|---|---|---|
| X1 | 11 declared packages are unused: `google_fonts`, `flutter_svg`, `animations`, `sqflite`, `sqflite_common_ffi`, `speech_to_text`, `vibration`, `dio`, `web_socket_channel`, `crypto`, `intl`. | grep imports = 0 | Medium | Remove unused dependencies in Phase 2; keep `speech_to_text` only if SharedContext is implemented in the same milestone. |
| X2 | `core/error/result.dart` (`Result`, `whenResult`) is never imported. | grep | Low | Use it in controllers or delete it. |
| X3 | `core/permissions/permission_service.dart` is never used; controllers call `permission_handler` directly. | grep | Low | Adopt the interface or delete it. |
| X4 | `speech_to_text` unused while `RECORD_AUDIO` is already granted for BioSense. | manifest + grep | Medium | Reuse the permission pattern for SharedContext. |
| X5 | `flutter_tts` 4.2.5 is the latest release and still applies the Kotlin Gradle Plugin; build warning remains. | pub.dev API + build log | Low | Document; replacing the plugin is out of scope for UI redesign. |

## 14. Unverified / not tested

- On-device camera focus, orientation, mirror alignment and real-time FPS: **not verified by the assistant** (no device access). User screenshots confirm the app installs and the camera preview renders.
- Microphone classification quality on a real device: **not verified**. Unit tests use synthetic/fixture audio only.
- Background/foreground camera behaviour: **not tested**.
- Light theme rendering on a device: **not tested**.
- TalkBack/VoiceOver screen-reader behaviour: **not tested**.

## 15. Priority order for the redesign

1. **P0 (honesty + core flows):** D1, R1, S1–S4, M1/M3, P1/P3, V1/V2; fix misleading "no model" copy everywhere.
2. **P1 (architecture/navigation):** N1–N3, G3, E3, X1.
3. **P2 (design system):** U1–U6, T1–T3, A1–A5.
4. **P3 (polish/performance):** G1, G2, G4–G8, E1/E2, X2/X3.

No source changes were made in this phase. The next milestone should begin with
an approved design specification for the new shell, design tokens and dashboard.
