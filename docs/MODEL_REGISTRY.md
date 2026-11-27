# NeuroSense X — Model Registry & Asset Integrity

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Last Verified:** 2026-11-27  

---

## 1. Bundled Models & Runtimes

| Model / Asset | ID / Version | Asset Path(s) | Size | SHA-256 | License | Architecture & Input | Evaluation / Status |
|---|---|---|---|---|---|---|---|
| **GestureMind Generic MLP** | `hagridv2-singlehand-mlp-v1` | `assets/models/hagridv2-singlehand-mlp-v1.json`<br>`models/manifests/hagridv2-singlehand-mlp-v1.json` | 71 KB | `17ba6c7ef67badf2a87f10b9ea56710ac50d7a8d01a6758e7c005a0aa1011c57` | HaGRIDv2 (`CC BY-SA 4.0` variant) | 42-float upright single-hand landmarks → Dense(32, ReLU) → Dense(16, ReLU) → Softmax(11) | **Trained & Bundled** · Test acc `93.90%`, macro-F1 `0.9399` (`951` test samples) · Cross-language parity `2.029e-09` · **Device-unverified** after orientation fix |
| **MediaPipe HandLandmarker** | `hand_landmarker.task` | `apps/flutter_app/assets/mediapipe/hand_landmarker.task` | 7.5 MB (`7.8 MB` decimal) | `fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1` | Apache 2.0 (Google MediaPipe) | Live stream RGB/YUV frames (`numHands: 2` supported) | **Bundled** · Extracted 21 landmarks/hand on device during M2 walkthrough; re-test pending |
| **MindPicture Object Detector** | `efficientdet-lite0-fp32-v1` | `apps/flutter_app/assets/models/object_detector.tflite` | 14 MB (`13.8 MB` MiB) | `40338edf5ec70d43e318b0a716a84d4564cd1802759a7a07170c7e43796dbf58` | Apache 2.0 | EfficientDet-Lite0 TFLite (`320×320`, 80 COCO classes, 2D bounding boxes only) | **Bundled / Experimental** · No metric depth/distance · **Device-unverified** on latest overlay/timeout fixes |
| **BioSense Audio MLP** | `biosense-esc50-mlp-v1` | `assets/models/biosense-esc50-mlp-v1.json`<br>`models/manifests/biosense-esc50-mlp-v1.json` | 39 KB | `cb7a8bd72f306efc4f86671adc9b461f6804d6e44f202888fca9e2e0fcff0e57` | ESC-50 (`CC BY-NC 3.0`, non-commercial research only) | 26 MFCC stats → Dense(24, ReLU) → Dense(12, ReLU) → Softmax(10) | **Trained & Experimental** · Test acc `43.37%`, macro-F1 `0.4300` (`83` test samples) · Parity `4.920e-09` · **Device-unverified** |

---

## 2. Unbundled / Pipeline-Ready / Planned Models

| Model / Capability | Planned ID / Schema | Implementation Status | Blocker / Gate |
|---|---|---|---|
| **ISL Alphabet & Numbers** | `isl-bimanual-mlp-v1` (`isl-bimanual-static-v1`, 93 floats) | Python training/split/eval/export pipeline (`engines/python/neurosense_isl/pipeline.py`) & Dart `IslInferenceService` implemented and unit-tested (`[no_dataset]` clean exit verified) | **Unavailable / Blocked on Dataset Approval** — Requires downloading Singh et al. 2022 (`CC BY 4.0`, ~3–10 GB) and training |
| **ISL Isolated-Word Temporal** | `isl-temporal-seq-v1` (`T=30 × 93` floats) | Python sequence research & Dart `TemporalLandmarkBuffer` + parity fixture implemented and tested | **Unavailable / Blocked on Dataset Approval** — Requires downloading `INCLUDE-50` (`CC BY 4.0`, ~10–15 GB) and training |
| **SafePath Monocular Depth** | Relative-depth seam (`DepthEstimator` interface researched) | Research & capability separation documented (`docs/OBSTACLE_MODEL_RESEARCH.md`); UI uses Honest 2D/Unavailable disclosure | **Planned / Unavailable** — Requires depth model selection/approval and physical calibration |

---

## 3. Supported Class Inventories

- **HaGRIDv2 (`11` classes):** `call`, `fist`, `four`, `like`, `no_gesture`, `ok`, `one`, `palm`, `stop`, `three`, `two_up`. *(Generic gestures only — NOT ISL or ASL.)*
- **BioSense ESC-50 (`10` classes):** `cat`, `cow`, `crow`, `dog`, `frog`, `hen`, `insects`, `pig`, `rooster`, `sheep`.
- **EfficientDet-Lite0:** 80 COCO object categories (`person`, `chair`, `bottle`, etc.).
- **ISL Reference Catalog (Offline Guide, non-ML):** 26 letters (`A–Z`, flagging 1-hand vs 2-hand and dynamic `J`/`Z`), 10 digits (`0–9`), and 12 common vocabulary entries (`Hello / Namaste`, `Thank you`, `Help`, `Water`, `Yes`, `No`, `Please`, `Sorry`, `Home`, `Hospital`, `Food`, `Stop`).
