# NeuroSense X — Development Execution Status Ledger

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Branch:** `main`  
**Last Updated:** 2026-11-28

---

## 1. Current Checkpoint & Storage Snapshot

- **Current Stage:** All 12 bundled local AI models/indices, **MindPicture 2.0**, **SafePath 2.0**, **GestureMind Live ISL Conversation Platform + Recorded Video Subtitle Architecture** (`SignCandidate` candidate/label sync, `115`-dim `isl-multimodal-holistic-v1` Python/Dart parity, `ContinuousSignSegmenter`, `TranslationSanityGuard`, camera-first `LIVE ENGLISH TRANSLATION` card, transcript undo/edit/speak, `RecordedVideoTranslationService` SRT/VTT/TXT export, two-way typed/voice replies, and Research Lab `isl-continuous-translator-v1` entry — with continuous sentence model honestly `Unavailable` awaiting dataset/training approval), **BioSense Deaf Sound Radar**, **SharedContext ICE / Cannot Speak Card**, **Multilingual TTS**, **Screen-Reader Audio Ducking**, **Simple / Care Mode**, **Volume-Button Hold Voice Mic**, and **Caregiver SOS** are **Implemented & Automated-Verified**; **Physical-Device Testing** and **Continuous ISL Dataset/Training + Updated Release APK** await owner approval.
- **Storage Observed:**
  - `/` (`/dev/nvme0n1p1`): `70G` total, `60G` used, `6.3G` free (`91%` used)
  - `/home` (`/dev/nvme0n1p6`): `55G` total, `42G` used, `11G` free (`81%` used)
  - `/run/media/irfan/0ADF-7DAE` (`/dev/sda1`): `60G` total, `45G` used, `15G` free (`75%` used)
- **App Config:** `version: 0.1.0+1`, `applicationId = com.neurosense.neurosense_x`, `minSdk = 28`, `compileSdk = 37`
- **Latest Release APK:** `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk` (`400 MiB` / `418.6 MB`, SHA-256 `5d96d2f1abfe60211c5e3a0449103a82cb4662d349e59bc843e3a777bec36084`, built incrementally in `435.1s` with all 14 model/index assets and 8 reports packaged)

---

## 2. Bundled Model & Asset Inventory (12 Models/Indices)

| Asset / Model | Path | Status & Verified Metrics |
|---|---|---|
| **GestureMind Generic MLP** | `models/manifests/hagridv2-singlehand-mlp-v1.json` (+ `assets/models/`) | **Trained & Bundled** (`93.90%` acc / `0.9399` macro-F1, `951` test samples), parity `2.029e-09`, device-unverified on latest fix |
| **MediaPipe HandLandmarker** | `apps/flutter_app/assets/mediapipe/hand_landmarker.task` | **Bundled** (`7.5 MB`), device re-test pending |
| **MindPicture + BioSense 2.0 Object Detector** | `apps/flutter_app/assets/models/object_detector.tflite` | **Bundled / Experimental** EfficientDet-Lite0 (`13.8 MiB`, 80 COCO classes including `person` + 10 animal classes; 2D only), device re-test pending |
| **MindPicture 2.0 Open-Vocab (MobileCLIP-S2)** | `apps/flutter_app/assets/models/mobileclip_s2_image.tflite` + `mindpicture_vocab_index_v1.json` | **Bundled / Experimental** (`138 MiB` TFLite + `1.7 MiB` float16 1,254-class index across 11 domains via `MobileClipChannel.kt`), device-unverified |
| **BioSense ESC-50 MLP** | `models/manifests/biosense-esc50-mlp-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`43.37%` acc / `0.4300` macro-F1, `83` test clips, `CC BY-NC 3.0`), parity `4.920e-09`, device-unverified |
| **SafePath MiDaS v2.1 Small** | `apps/flutter_app/assets/models/midas_v2_1_small.tflite` | **Bundled / Experimental** (`63.3 MiB`, MIT, 256×256 relative inverse disparity only), device-unverified |
| **ISL Alphabet/Number Model** | `models/manifests/isl-bimanual-mlp-v1.json` (+ `assets/models/`) | **Trained & Bundled** (`75.63%` acc / `0.7621` macro-F1 across 36 classes, 12,960 Singh et al. 2022 samples), parity `4.788e-09`, device-unverified |
| **ISL Isolated-Word Model** | `models/manifests/isl-temporal-seq-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`22.47%` acc / `24.01%` balanced acc / `0.1805` macro-F1 across 50 classes, 869 INCLUDE-50 clips, `CC BY 4.0`), parity `4.732e-09`, device-unverified |
| **ISL Prototype Encoder (10K Ready)** | `models/manifests/isl-proto-encoder-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`23 MiB`, 64-dim cosine encoder, 50 prototypes, `39.89%` Recall@1 / `73.03%` Recall@5 on 178 INCLUDE-50 test clips), device-unverified |
| **ASL Communication Words** | `models/manifests/asl-temporal-seq-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`16.63%` acc / `0.1694` macro-F1 across 36 classes, 475 unseen-signer ASL Citizen test clips, MSRLA non-commercial), parity `4.706e-09`, device-unverified |
| **ASL Prototype Encoder** | `models/manifests/asl-proto-encoder-v1.json` (+ `assets/models/`) | **Trained & Experimental** (`23 MiB`, 64-dim cosine encoder, 36 prototypes, `18.32%` cls acc / `15.37%` Recall@1 / `44.21%` Recall@5 on 475 ASL Citizen test clips), device-unverified |
| **BioSense YAMNet AudioSet** | `apps/flutter_app/assets/models/yamnet.tflite` | **Bundled / Experimental** (`4.0 MiB`, Apache 2.0, 521 AudioSet multi-label classes via `YamnetAudioChannel.kt` + Deaf Sound Radar), device-unverified |
| **BioSense Human Posture** | `apps/flutter_app/assets/mediapipe/pose_landmarker_lite.task` | **Bundled / Experimental** (`5.5 MiB`, Apache 2.0, 33 body landmarks via `MediaPipePoseEstimator`), device-unverified |

---

## 3. Verified Test & Parity Baseline (2026-11-28)

| Suite | Result | Notes |
|---|---|---|
| `flutter analyze --no-pub --no-fatal-infos` | **0 errors, 0 warnings** | 40 `info` notices (`package:flutter/material.dart` Flutter 3.47 deprecation) |
| `flutter test --no-pub --enable-impeller` | **308 / 308 passed** | Hardware/plugins mocked; includes `isl_continuous_translation_test.dart`, synchronized `pendingCandidateRecord`, `Live ISL Conversation` (`LIVE ENGLISH TRANSLATION`, transcript undo/edit, `2.0x` scale), `Video` SRT/VTT view, Research Lab `isl-continuous-translator-v1`, plus all existing modules |
| Python `unittest` | **95 / 95 passed** | Includes NN, BioSense, BioSense 2.0 benchmark, HaGRID, Singh ISL, INCLUDE-50, ASL Citizen, ISL 10K prototype, MobileCLIP index, and `115`-dim continuous ISL multimodal/evaluation pipeline tests |
| C++ `ctest` | **2 / 2 passed** | `engines/cpp/build` |
| JavaScript `node --test` | **3 / 3 passed** | `tests/javascript/*.test.js` |
| Backend integration `unittest` | **8 / 8 passed** | FastAPI TestClient |
| Android Kotlin compilation | **BUILD SUCCESSFUL** | `./gradlew compileDebugKotlin --no-daemon` |
