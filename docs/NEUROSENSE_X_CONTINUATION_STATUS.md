# NeuroSense X — Continuation Status Ledger

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Branch:** `main`  
**Baseline Commit:** `8d99a0d` (*Add 10K+ ISL metric-learning prototype encoder and Dart Top-K retrieval service*)  
**Latest Code Commits:** `2e01ea9`, `0687f63`  
**Updated:** 2026-11-28

---

## 1. Checkpoint & Storage Snapshot

- **Root (`/` - `/dev/nvme0n1p1`):** `70G` total, `60G` used, **`6.3G` free (`91%`)**
- **Home (`/home` - `/dev/nvme0n1p6`):** `55G` total, `41G` used, **`11G` free (`80%`)**
- **USB Workspace (`/run/media/irfan/0ADF-7DAE` - `/dev/sda1`):** `60G` total, `45G` used, **`16G` free (`75%`)**
- **Latest Release APK Built:** `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk` (`400 MiB` / `418.6 MB`, Nov 28 19:03, build duration `435.1s` Gradle / `7m19.4s` wall, SHA-256 `5d96d2f1abfe60211c5e3a0449103a82cb4662d349e59bc843e3a777bec36084`) — verified via `unzip -l` to bundle all 14 model/index assets and 8 evaluation reports.
- **Note on Debug APK:** `app-debug.apk` (`544M`, Nov 28 11:49) predates `2e01ea9`/`0687f63`; use `app-release.apk` for physical-device testing.

## 2. Final Automated Verification Snapshot (2026-11-28)

| Suite | Command | Result |
|---|---|---|
| `flutter analyze --no-pub --no-fatal-infos` | `apps/flutter_app` (`PUB_CACHE=/storage/.pub-cache`) | **0 errors, 0 warnings** (40 `info` notices from Flutter 3.47+ `material.dart` deprecation) |
| `flutter test --no-pub --enable-impeller` | `apps/flutter_app` | **299 / 299 passed** (hardware/plugins mocked) |
| GestureMind Targeted Suite | `preview_transform_test.dart`, `frame_scheduler_test.dart`, `gesturemind_controller_test.dart`, `isl_features_test.dart`, `gesturemind_screen_test.dart` | **51 / 51 passed** (subset of 299; `isl_prototype_service_test.dart` also verified inside full 299/299 run) |
| Android Kotlin Compilation | `./gradlew compileDebugKotlin --no-daemon` (`JAVA_HOME=/storage/jdk21`) | **BUILD SUCCESSFUL** (27s, 124 tasks) |
| Python `unittest` | `PYTHONPATH=engines/python python3 -m unittest discover -s tests/python -p "test_*.py"` | **90 / 90 passed** |
| Backend Integration `unittest` | `PYTHONPATH=.python_pkgs python3 -m unittest discover -s tests/integration -p "test_*.py"` | **8 / 8 passed** |
| C++ `ctest` | `ctest --test-dir engines/cpp/build --output-on-failure` | **2 / 2 passed** |
| JavaScript `node --test` | `node --test tests/javascript/*.test.js` | **3 / 3 passed** |

## 3. Completed Milestones & Corrections

- **P0 GestureMind Camera Layout & Coordinate Pipeline (`C-01`, `C-02`, `C-05`):**
  - Camera-first responsive UI with compact header, horizontal task strip, collapsible **Settings & Diagnostics Sheet**, `Contain (Full Hands)` / `Cover (Fill)` toggle, optional aligned framing guide, and full-screen immersive preview.
  - Portrait `360×780` allocates full available width (`>= 340 dp`) and ~60% usable viewport height; wide tablet/landscape (`maxWidth >= 700 && usableHeight >= 460`) uses a 7:4 split; short landscape phones (`780×360` at `2.0x` scale) and small phones (`320×568`) render cleanly without overflow.
  - Verified against `mediapipe_vision-0.4.0` native C FFI layer (`native_hand_landmarker.dart` + `native_vision_task.dart`) that `HandLandmarkerResult` returns sensor-space normalized coordinates; `PreviewTransform` applies single authoritative rotation + optional front-camera mirroring.
- **P0 GestureMind Real-Time Performance & Lifecycle (`C-03`, `C-06`):**
  - Bounded `LatestFrameScheduler` (`maxInFlight = 1`, adaptive `45–220 ms` interval, `1500 ms` stall recovery, monotonic timestamps, stale result rejection).
  - Fixed-point integer `yuv420ToRgb` (`VisionPixelFormat.rgb`) with zero per-frame allocations (`_reusableRgbBuffer`) and adaptive `maxDimension` (`640`/`480`) when EMA latency `> 90 ms`.
  - Isolated `RepaintBoundary` for `CameraPreview` and `_LandmarksPainter`, targeted `ValueNotifier` updates (`overlayListenable`, `predictionListenable`, `performanceListenable`), and `compute()` isolate JSON parsing (>512 KB).
  - Fixed `_ensureIslLoaded` rapid submode-switch race condition and deduplicated concurrent `load()` calls in `IslInferenceService` and `IslPrototypeService`.
- **Full Application & Multimodal AI Stack:**
  - GestureMind Generic (`HaGRIDv2`, `93.90%` acc) + ISL Static (`36` classes, `75.63%` acc) + ISL Temporal (`50` INCLUDE-50 words, `22.47%` acc) + ISL/ASL 10K-ready cosine prototype encoders + Two-Way Deaf <-> Speaking Bridge + Offline Reference/Learn.
  - MindPicture 2.0 (`EfficientDet-Lite0` + `MobileCLIP-S2` 1,254-class open-vocab + personal item teaching + ML Kit Latin OCR + Find-My-Item + light/color + advisory crosswalk cues).
  - SafePath 2.0 (`MiDaS v2.1 Small` relative inverse disparity + foreground obstacle cue + hardware vibration/tone + explicit non-metric disclaimer).
  - BioSense 2.0 (`EfficientDet-Lite0` living-being tracking + `MediaPipe Pose Landmarker Lite` + `YAMNet` 521-class + `ESC-50` MLP + VAD + Deaf Sound Radar).
  - SharedContext + 1-tap ICE / "I Cannot Speak" Quick Card, VisualMemory persistence, Dashboard, Research Lab (12 bundled models + BioSense 2.0 benchmark + diagnostic JSON export), Settings (Midnight Dark/Light/High Contrast, `0.8×–2.0×` text scaling, 8 TTS locales, Simple/Care Mode, Volume-hold Voice Mic, Caregiver SOS, hardened `ShakeForegroundService`).

## 4. Model Integrity & Pending Owner Gates

- **Model SHA-256 Integrity:** Verified via `sha256sum` across all 14 files in `apps/flutter_app/assets/models/` and `apps/flutter_app/assets/mediapipe/`; all hashes match `docs/MODEL_REGISTRY.md` and all 14 model/index files + 8 report JSONs are confirmed packaged inside `app-release.apk`.
- **Final APK Build:** **Completed** (`apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk`, incremental `flutter build apk --release --no-pub`, `435.1s`).
- **Pending Owner Physical-Device Testing (`docs/PHYSICAL_DEVICE_TEST_CHECKLIST.md`):** Real-device camera FPS, thermal behavior, MediaPipe CPU latency, real-hand landmark alignment, TalkBack navigation, background shake, volume-button hold, and hardware vibration/audio.
