# NeuroSense X — BioSense 2.0 Evaluation Report

**Date:** 2026-11-27  
**Benchmark Schema:** `biosense_v2_benchmark_v1`  
**Reproducible Script:** [`scripts/evaluate_biosense_v2.py`](file:///run/media/irfan/0ADF-7DAE/neurosense-x/scripts/evaluate_biosense_v2.py)  
**Committed Artifact:** [`research/evaluation/biosense_v2_benchmark.json`](file:///run/media/irfan/0ADF-7DAE/neurosense-x/research/evaluation/biosense_v2_benchmark.json) (mirrored in `apps/flutter_app/assets/reports/biosense-v2-benchmark.json`)

---

## 1. Real Held-Out Audio Classification (`biosense-esc50-mlp-v1`)

Evaluated strictly from the committed held-out ESC-50 report (`research/evaluation/biosense-esc50-mlp-v1.json`, source-recording-grouped split, `data_is_synthetic: false`):

- **Test Samples:** `83` held-out clips across `10` animal classes (`cat`, `cow`, `crow`, `dog`, `frog`, `hen`, `insects`, `pig`, `rooster`, `sheep`)
- **Accuracy:** `43.37%` (`0.43373493975903615`)
- **Macro-F1:** `0.4300` (`0.4300336519046978`)
- **Licence:** ESC-50 (`CC BY-NC 3.0`, non-commercial research only)
- **Known Gap:** Studio 5 s clips differ significantly from mobile microphone acoustics; near-silence (`< -55 dBFS`) and sub-threshold (`< 50%`) predictions are explicitly flagged uncertain rather than forced.

---

## 2. Synthetic Multi-Object Tracking, Counting, Filtering & Motion Benchmark

Evaluated deterministically in Python (`tests/python/test_biosense_v2_eval.py`) and mirrored in Dart (`test/unit/biosense_vision_tracking_test.dart`) across **8 synthetic sequences (`66` frames)** covering empty scenes, single/multiple people, mixed people + animals, crossing trajectories, temporary 2-frame occlusion, duplicate overlapping detections, and screen-contained photo suppression (`tv`, `laptop`, `cell phone`).

| Metric | Observed Result | Notes |
|---|---|---|
| **Mean Absolute Count Error (MAE)** | `0.1970` | `data_is_synthetic_for_tracking: true` |
| **Exact Frame Count Accuracy** | `89.39%` (`0.8939`) | Reflects intentional 2-frame track confirmation delay (`minHitsToConfirm = 2`) |
| **Overcount Rate** | `0.00%` (`0.0`) | Zero duplicate or phantom overcounts across all 66 frames |
| **Undercount Rate** | `10.61%` (`0.1061`) | Exclusively from initial confirmation frame (`hit 1` before `hit 2`) and occluded frames |
| **ID Switches** | `0` | Maintained across crossing tracks and 2-frame occlusion |
| **Track Fragmentation** | `0` | — |
| **Association Precision / Recall / F1** | `1.0000` / `0.8796` / `0.9360` | — |
| **Suppressed Screen Detections** | `12` | Living-class boxes `>= 70%` inside `tv`/`laptop`/`cell phone` boxes |
| **Suppressed NMS Detections** | `16` | Overlapping duplicate detections suppressed (`iou >= 0.45`) |

> **Honesty Disclosure:** These tracking/counting numbers measure the deterministic tracker and filter logic on synthetic box sequences only. On-device `EfficientDet-Lite0` visual detection precision, recall, and mAP on physical mobile camera footage remain **`not_measured_device_and_annotated_mobile_set_pending`**.

---

## 3. Voice Activity Detection (DSP) & Pose Estimation

- **Voice Activity Detection (`VoiceActivityDetector`):** Verified `4 / 4` deterministic synthetic DSP cases (`speech_band_modulated`, `silence`, `low_snr_borderline`, `out_of_band_high_freq_tone`). Real noisy mobile microphone evaluation remains pending (`synthetic_dsp_verified_real_mobile_pending`).
- **Human Posture Estimation (`PoseEstimator` seam):** `model_not_bundled`. No MediaPipe Pose Landmarker or MoveNet model was downloaded without approval; posture reports `Unavailable` (`BioSensePosture.unknown`) in production builds while `CoarsePostureClassifier` and unambiguous box-to-pose association are verified on synthetic 33-landmark inputs in Dart unit tests.

---

## 4. Measured Automated Verification Results

| Suite | Result | Notes |
|---|---|---|
| `python3 -m unittest discover -s tests/python -p "test_*.py" -v` | **78 / 78 passed** | Includes 5 `test_biosense_v2_eval.py` tests |
| `python3 -m unittest discover -s tests/integration -p "test_*.py" -v` | **8 / 8 passed** | FastAPI TestClient |
| `ctest --test-dir engines/cpp/build --output-on-failure` | **2 / 2 passed** | C++ engine + parity |
| `node --test tests/javascript/*.test.js` | **3 / 3 passed** | JS engine + parity |
| `scripts/verify_exported_model.py` (4 manifests) | **Passed** | `hagridv2` (`2.029e-09`), `biosense-esc50` (`4.920e-09`), `isl-bimanual` (`4.788e-09`), `asl-temporal` (`4.706e-09`) |
| `flutter analyze --no-pub --no-fatal-infos` | **0 errors, 0 warnings** | 40 SDK `package:flutter/material.dart` infos |
| `flutter test --no-pub --enable-impeller` | **223 / 223 passed** | Hardware channels mocked; includes BioSense vision, audio, VAD, fusion, UI, VisualMemory & Research Lab tests |

---

## 5. Known Field Limitations

1. **Low light, glare & motion blur:** Reduces `EfficientDet-Lite0` detection recall and confidence.
2. **Crowded scenes & prolonged occlusion:** Occlusion exceeding `3` missed frames or `1.8 s` expires a track; re-entry receives a new session-local ID (`Person #N`).
3. **Small or distant entities:** Boxes smaller than `8 px` or below `0.45` (`person`) / `0.40` (`animal`) score are filtered out.
4. **Camera motion:** Apparent horizontal motion (`left` / `right` / `stationary`) mixes object motion with handheld camera pan; `camera_motion_unseparated: true` is always surfaced.
5. **Unsupported animal species & reflections:** Only the 10 verified COCO animal classes are supported; reflections in glass/mirrors without a detected screen box cannot be optically distinguished.
6. **Hardware validation deferred:** Mocked tests do **not** prove physical Android camera, MediaPipe `RunningMode.liveStream` FPS, thermal impact, or microphone behavior.
