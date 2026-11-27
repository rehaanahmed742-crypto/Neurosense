# NeuroSense X — Development Execution Status Ledger

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Branch:** `master`  
**Base HEAD at Recovery:** `d91d476`  
**Last Updated:** 2026-11-27

---

## 1. Current Checkpoint & Storage Snapshot

- **Current Milestone:** Step 0–2 Stabilization & Bug-Fix Checkpoint (awaiting commit after InkSparkle verification)
- **Storage Observed:**
  - `/` & `/storage` (`/dev/nvme0n1p1`): `70G` total, `3.0G` free (`96%` used) — holds `/storage/flutter`, `/storage/.gradle`, `/storage/.pub-cache`, `/storage/Android`, `/storage/jdk21`
  - `/run/media/irfan/0ADF-7DAE` (`/dev/sda1`): `60G` total, `29G` free (`53%` used) — holds repository, datasets, models, Flutter `build/`
- **Toolchain:** Flutter `3.50.0` / Dart `3.14.0`, JDK 21 (`/storage/jdk21`), Android SDK 36 (`compileSdk 37`, `minSdk 28`, `targetSdk 36`), Python `3.14.8`, GCC/CMake, Node `26.12.1`.

---

## 2. Bundled Model & Asset Inventory (Verified SHA-256)

| Asset / Model | Path | SHA-256 (prefix) | Status |
|---|---|---|---|
| **GestureMind MLP** | `models/manifests/hagridv2-singlehand-mlp-v1.json` (+ `assets/models/`) | `17ba6c7ef67badf2...` | Trained, evaluated (`93.90%` acc / `0.940` macro-F1), parity verified (`2.029e-09`) |
| **MediaPipe HandLandmarker** | `apps/flutter_app/assets/mediapipe/hand_landmarker.task` | `fbc2a30080c3c557...` | Bundled (`7.8 MB`), device-verified in walkthrough (orientation fix pending device re-test) |
| **MindPicture Object Detector** | `apps/flutter_app/assets/models/object_detector.tflite` | `40338edf5ec70d43...` | Bundled EfficientDet-Lite0 (`13.8 MB`, 80 COCO classes, 2D only) |
| **BioSense ESC-50 MLP** | `models/manifests/biosense-esc50-mlp-v1.json` (+ `assets/models/`) | `cb7a8bd72f306efc...` | Trained, evaluated (`43.37%` acc / `0.4300` macro-F1), parity verified (`4.920e-09`) |
| **ISL Alphabet/Number Model** | — | — | Not yet trained / blocked on dataset acquisition & approval |
| **ISL Isolated-Word Model** | — | — | Not yet trained / blocked on dataset acquisition & approval |
| **SafePath Depth Model** | — | — | Not bundled / planned research |

---

## 3. Step Progress Ledger

| Step | Title | Status | Notes |
|---|---|---|---|
| **0** | Repository Recovery & Checkpoint | **Done** | Verified Git HEAD `d91d476`, model hashes, toolchain, and uncommitted bug-fix milestone |
| **1** | Storage & Development Safety | **Done** | Verified `3.0G` free on `/` and `29G` free on USB; no `flutter clean`, no cache deletions |
| **2** | Stabilize Existing Application | **Done** | Committed `d00132f`. Fixed `InkSparkle` via `InkRipple.splashFactory`; `flutter test` (`122/122` both default & Impeller), `analyze` (`0` errors/warnings), Python (`36/36`), C++ (`2/2`), JS (`3/3`), Backend (`8/8`) pass |
| **3** | Indian Sign Language Research | **Done** | Created `docs/ISL_DATASET_RESEARCH.md`, `docs/ISL_MODEL_ARCHITECTURE.md`, `docs/ISL_IMPLEMENTATION_PLAN.md`. Verified INCLUDE (`52.85 GB`, `CC BY 4.0`), CISLR (`AFL-3.0`, ISLRTC caveat), ISL-CSLTR (`CC BY 4.0`), ISLRTC/RKMVERI licensing, and Singh et al. 2022 (`CC BY 4.0`, 102K images, 33 signers). Large dataset downloads gated on user approval; proceeding with independent Steps 4–26 |
| **4** | Multi-Hand Landmark Engine | **Done** | Implemented `isl-bimanual-static-v1` (93 features) and `TemporalLandmarkBuffer` (`T=30`, monotonic/stale checks, left zero-padding, masks) in both Python (`engines/python/neurosense_isl/`) and Dart (`multi_hand_landmarks.dart`, `temporal_landmark_buffer.dart`) with shared parity fixture (`isl_landmark_parity.json`); Python 51/51 & Dart 19/19 pass |
| **5** | ISL Alphabet & Number Recognition | **Blocked (Dataset Approval)** | Reproducible signer/video-grouped training, evaluation (`balanced_accuracy`, `macro_f1`, `unknown_rejection_rate`), & JSON v1 export pipeline ready (`neurosense_isl.pipeline`); `[no_dataset]` clean exit verified; real training gated on downloading Singh et al. 2022 (`CC BY 4.0`, ~3–10 GB) |
| **6** | GestureMind Dual-Mode Integration | **In Progress** | Building dual-mode GestureMind (`HaGRIDv2` vs `ISL`), `TemporalSignStabilizer`, `IslInferenceService`, vocabulary browser, and unavailable-model handling |
| **7** | ISL Isolated-Word Recognition | **Blocked (Dataset Approval)** | Temporal sequence schema (`isl-temporal-seq-v1`) & pipeline ready; dataset download (`INCLUDE-50` ~10–15 GB) gated on approval |
| **8–11** | ISL Workflows & Continuous Research | **In Progress** | Step 11 Python CTC/WER/non-manual utilities implemented & tested; building Steps 8–10 Flutter ISL composition, reference lookup, and learning center |
| **12–26** | Core Module Upgrades, Architecture, Lab, UI, Accessibility, Perf, Privacy, Testing, Build, Handoff | **Pending** | — |

---

## 4. Test & Build Baseline

| Suite | Result | Notes |
|---|---|---|
| `flutter test --no-pub --enable-impeller` | **122/122 passed** | Hardware/plugins mocked |
| `flutter test --no-pub` (default SkSL) | **122/122 passed** | Fixed `InkSparkle` Vulkan shader failure with `InkRipple.splashFactory` in `AppTheme` |
| `flutter analyze --no-pub` | **0 errors, 0 warnings** | 39 `info` (`package:flutter/material.dart` Flutter 3.47 deprecation notice) |
| Python `unittest` | **36/36 passed** | — |
| C++ `ctest` | **2/2 passed** | — |
| JavaScript `node --test` | **3/3 passed** | — |
| Backend integration `unittest` | **8/8 passed** | — |
| `verify_exported_model.py` | **Passed** | Both HaGRIDv2 & BioSense parity confirmed |
| `flutter build apk --debug --no-pub` | **Succeeded** | `apps/flutter_app/build/app/outputs/flutter-apk/app-debug.apk` (`253 MB`) |

---

## 5. Deferred Physical-Device Tests & Blockers

- **ADB Device Status:** No Android device attached (`adb devices -l` empty). Physical device verification is deferred to the owner.
- **Pending Device Checks:** Midnight Dark cold start + Background Shake FGS stability on Android 14+; GestureMind upright palm classification & skeleton alignment; MindPicture bounding-box alignment on camera captures; SharedContext live Android STT auto-stop & restart persistence; VisualMemory restart persistence; BioSense live mic recording & cleanup; TalkBack & 2.0× scale walkthrough.
