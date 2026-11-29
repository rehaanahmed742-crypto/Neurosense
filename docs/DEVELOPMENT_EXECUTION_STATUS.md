# NeuroSense X — Development Execution Status Ledger

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Branch:** `main`  
**Last Updated:** 2026-11-28

---

## 1. Current Checkpoint & Storage Snapshot

- **Current Stage:** P0 ISL translation-accuracy correction is **in progress**. The continuous model
  `isl-continuous-translator-v1` is **trained and bundled** (not "Unavailable") but is a **closed set of 100
  memorised ISL-CSLTR sentences** — not unrestricted translation, and not medical-capable. Root cause of the
  reported unrelated sentences is confirmed and documented in
  `docs/ISL_TRANSLATION_CRITICAL_AUDIT.md`. A no-sign rejection gate and confirmation/TTS gating have been
  applied. All 12 other bundled models/indices and the rest of GestureMind, BioSense, SharedContext and
  accessibility features are unchanged. **Physical-device testing, verified OOD data, retraining and the
  final incremental APK build remain blocked/pending approval.**
- **Storage Observed:**
  - `/` (`/dev/nvme0n1p1`): `70G` total, `60G` used, `6.2G` free (`91%` used)
  - `/home` (`/dev/nvme0n1p6`): `55G` total, `46G` used, `6.1G` free (`89%` used)
  - `/run/media/irfan/0ADF-7DAE` (`/dev/sda1`): `60G` total, `48G` used, `12G` free (`81%` used)
- **App Config:** `version: 0.1.0+1`, `applicationId = com.neurosense.neurosense_x`, `minSdk = 28`, `compileSdk = 37`
- **Final APK (built 2026-11-28 22:49, with all P0 safety corrections):**
  `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk`, `402 MB` on disk (`420.8 MB` reported),
  SHA-256 `3d989cf8c1f92700f3e92a49b49d56da50a570be3f773bf9716cf22c9858479c`. Verified via `unzip -l` to
  contain `isl-continuous-translator-v6.json` (2,237,255 B), its report, the v6 OOD head, and v1–v5 retained for rollback/comparison. Build log:
  `docs/dev_logs/2026-11-28_apk_build.log`. **Physical-device verification still deferred to owner.**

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

## 3. Historical Test Baseline (2026-11-28 — prior claims, no retained log)

| Suite | Result | Notes |
|---|---|---|
| `flutter analyze --no-pub --no-fatal-infos` | **0 errors, 0 warnings** | 40 `info` notices (`package:flutter/material.dart` Flutter 3.47 deprecation) |
| `flutter test --no-pub --enable-impeller` | **308 / 308 passed** | Hardware/plugins mocked; includes `isl_continuous_translation_test.dart`, synchronized `pendingCandidateRecord`, `Live ISL Conversation` (`LIVE ENGLISH TRANSLATION`, transcript undo/edit, `2.0x` scale), `Video` SRT/VTT view, Research Lab `isl-continuous-translator-v1`, plus all existing modules |
| Python `unittest` | **95 / 95 passed** | Includes NN, BioSense, BioSense 2.0 benchmark, HaGRID, Singh ISL, INCLUDE-50, ASL Citizen, ISL 10K prototype, MobileCLIP index, and `115`-dim continuous ISL multimodal/evaluation pipeline tests |
| C++ `ctest` | **2 / 2 passed** | `engines/cpp/build` |
| JavaScript `node --test` | **3 / 3 passed** | `tests/javascript/*.test.js` |
| Backend integration `unittest` | **8 / 8 passed** | FastAPI TestClient |
| Android Kotlin compilation | **BUILD SUCCESSFUL** | `./gradlew compileDebugKotlin --no-daemon` |

> The totals above are historical. They were **re-run after the P0 corrections** on 2026-11-28 using the
> existing toolchain at `/storage/flutter` (Flutter 3.50.0, Dart 3.14.0) and the Android SDK/JDK21 at
> `/storage/Android/Sdk` and `/storage/jdk21`:
> - `flutter analyze --no-pub --no-fatal-infos`: exit 0, **0 errors, 0 warnings**, 40 `info` notices
>   (`material.dart` deprecation) — log: `docs/dev_logs/2026-11-28_flutter_analyze.log`
> - `flutter test --no-pub --enable-impeller`: exit 0, **316 / 316 passed** (v6 active model) — log: `docs/dev_logs/2026-11-28_flutter_test.log`
> - Python `unittest discover`: **100 / 100 passed** (includes new P0 mapping/no-sign regressions)

---

## 4. Current P0 checkpoint (this session)

- **HEAD:** `9f2db76`; working tree has the pre-existing uncommitted work plus this session's corrections.
  No history was rewritten and no user changes were discarded.
- **Confirmed root cause:** closed-set 100-sentence ISL-CSLTR training, training-only 100-way sentence head,
  forced beam-search decoding with uncalibrated confidence, no OOD abstention; all six reported outputs are
  training labels or a one-token near-miss.
- **Implemented:** model output is draft-only; transcript and TTS require explicit signer confirmation;
  edits no longer fabricate confidence; no-sign frames are rejected; rejection messages are explicit;
  `supported_domains` no longer claims medical support (manifest SHA `5145f86b…258fea`, weights unchanged);
  Research Lab wording corrected; two regression tests added/updated.
- **Verified this session:** Python reference reproduction (no-sign → "Congratulations." before guard);
  manifest copies byte-identical; JSON parses; 0/90 held-out clips affected by the no-sign guard.
- **Not verified:** Flutter analyze/test (toolchain absent), APK build, physical device, human ISL review.
- **Approved items completed:** Flutter tests/analyze run with retained logs; dataset access checked (iSign
  poses ~170 GB, ISLTranslate HTTP 401 — blocked by volume/credentials); no local retrain performed because
  no data improvement is possible and retraining cannot remove the 100-sentence ceiling; final APK built
  with SHA `3d989cf8…858479c`. Remaining: owner physical-device checklist and human ISL expert review.

## 5. OpenAI integration checkpoint (2026-11-29)

- Implemented: secure credential tooling, secret scan, FastAPI cloud endpoints with token auth, consent
  gate, budget/rate/session controls, versioned prompt + strict schema, Flutter engine selection and
  mocked-client tests. Cloud is **disabled by default**; offline v6 remains active.
- Verification: Python **100/100**, backend integration **18/18**, Flutter **320/320**, analyzer
  0 errors/warnings, `scripts/scan_secrets.py` clean. No APK rebuilt for this phase (approval pending).
- Blocked: replacement credential entry (private), paid-API authorization, annotated ISL benchmark with
  qualified reviewers, and physical-device verification.

## 6. Final OpenAI-integration APK (2026-11-29)

Built with approval: `apps/flutter_app/build/app/outputs/flutter-apk/app-release.apk`, SHA-256
`852c8408af04d83c52d6cd0c7ecd72a1353c1e41677b29d515b799da9af40be0`, 430,004,150 bytes.
Binary scan found **0** credential-pattern matches; no cloud credentials are bundled. Cloud engine remains
disabled by default. Download link: `http://192.168.1.2:8000/NeuroSenseX-ISL.apk`.

## 7. Hardened APK (2026-11-29, after handoff merge)

Rebuilt with the merged cloud hardening: SHA-256
`a28df31fdb98d63d82029ae6eb37f064611ab3a6fa38872d2cbf616b8443b25b`, 430.1 MB. Binary scan found zero
credential patterns. Hosted at `http://192.168.1.2:8000/NeuroSenseX-ISL.apk`.
