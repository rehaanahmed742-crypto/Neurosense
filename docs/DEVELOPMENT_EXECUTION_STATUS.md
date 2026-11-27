# NeuroSense X — Development Execution Status Ledger

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Branch:** `master`  
**Last Updated:** 2026-11-27

---

## 1. Current Checkpoint & Storage Snapshot

- **Current Stage:** SafePath MiDaS v2.1 Small, ISL Alphabet (`isl-bimanual-mlp-v1`), **ISL Isolated Words (`isl-temporal-seq-v1`)**, ASL Communication Words (`asl-temporal-seq-v1`), and **BioSense 2.0 Complete Multimodal Upgrade (including Pose Landmarker Lite & YAMNet 521-class AudioSet)** are **Implemented, Bundled & Automated-Verified**; **Physical-Device Testing** is deferred to owner.
- **Storage Observed:**
  - `/` & `/storage` (`/dev/nvme0n1p1`): `70G` total, `63G` used, `3.0G` free (`96%` used)
  - `/run/media/irfan/0ADF-7DAE` (`/dev/sda1`): `60G` total, `39G` used, `22G` free (`65%` used)
- **App Config:** `version: 0.1.0+1`, `applicationId = com.neurosense.neurosense_x`, `minSdk = 28`, `compileSdk = 37`

---

## 2. Bundled Model & Asset Inventory

| Asset / Model | Path | Status & Verified Metrics |
|---|---|---|
| **GestureMind Generic MLP** | `models/manifests/hagridv2-singlehand-mlp-v1.json` (+ `assets/models/`) | **Trained & Bundled** (`93.90%` acc / `0.9399` macro-F1, `951` test samples), parity `2.029e-09`, device-unverified on latest fix |
| **MediaPipe HandLandmarker** | `apps/flutter_app/assets/mediapipe/hand_landmarker.task` | **Bundled** (`7.5 MB`), device re-test pending |
| **MindPicture + BioSense 2.0 Object Detector** | `apps/flutter_app/assets/models/object_detector.tflite` | **Bundled / Experimental** EfficientDet-Lite0 (`13.8 MiB`, 80 COCO classes including `person` + 10 animal classes; 2D only), device re-test pending |
| **BioSense ESC-50 MLP** | `models/manifests/biosense-esc50-mlp-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`43.37%` acc / `0.4300` macro-F1, `83` test clips, `CC BY-NC 3.0`), parity `4.920e-09`, device-unverified |
| **SafePath MiDaS v2.1 Small** | `apps/flutter_app/assets/models/midas_v2_1_small.tflite` | **Bundled / Experimental** (`63.3 MiB`, MIT, 256×256 relative inverse disparity only), device-unverified |
| **ISL Alphabet/Number Model** | `models/manifests/isl-bimanual-mlp-v1.json` (+ `assets/models/`) | **Trained & Bundled** (`75.63%` acc / `0.7621` macro-F1 across 36 classes, 12,960 Singh et al. 2022 samples), parity `4.788e-09`, device-unverified |
| **ASL Communication Words** | `models/manifests/asl-temporal-seq-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`16.63%` acc / `0.1694` macro-F1 across 36 classes, 1,155 ASL Citizen clips, zero signer overlap, MSRLA non-commercial), parity `4.706e-09`, device-unverified |
| **BioSense YAMNet AudioSet** | `apps/flutter_app/assets/models/yamnet.tflite` | **Bundled / Experimental** (`3.9 MiB`, Apache 2.0, 521 AudioSet multi-label classes via `YamnetAudioChannel.kt`), device-unverified |
| **BioSense Human Posture** | `apps/flutter_app/assets/mediapipe/pose_landmarker_lite.task` | **Bundled / Experimental** (`5.5 MiB`, Apache 2.0, 33 body landmarks via `MediaPipePoseEstimator`), device-unverified |
| **ISL Isolated-Word Model** | `models/manifests/isl-temporal-seq-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`22.47%` acc / `24.01%` balanced acc / `0.1805` macro-F1 across 50 classes, 869 INCLUDE-50 clips, `CC BY 4.0`), parity `4.732e-09`, device-unverified |

---

## 3. Verified Test & Parity Baseline (2026-11-27)

| Suite | Result | Notes |
|---|---|---|
| `flutter analyze --no-pub --no-fatal-infos` | **0 errors, 0 warnings** | 40 `info` notices (`package:flutter/material.dart` Flutter 3.47 deprecation) |
| `flutter test --no-pub --enable-impeller` | **223 / 223 passed** | Hardware/plugins mocked; includes BioSense 2.0 vision, tracking, audio, VAD, fusion, UI, VisualMemory & Research Lab suites |
| Python `unittest` | **78 / 78 passed** | Includes NN, BioSense, BioSense 2.0 benchmark, HaGRID, Singh ISL, INCLUDE-50, and ASL Citizen tests |
| C++ `ctest` | **2 / 2 passed** | `engines/cpp/build` |
| JavaScript `node --test` | **3 / 3 passed** | `tests/javascript/*.test.js` |
| Backend integration `unittest` | **8 / 8 passed** | FastAPI TestClient |
| `verify_exported_model.py` | **Passed (4/4)** | HaGRIDv2 (`2.029e-09`), BioSense (`4.920e-09`), ISL Alphabet (`4.788e-09`), ASL Temporal (`4.706e-09`) |
