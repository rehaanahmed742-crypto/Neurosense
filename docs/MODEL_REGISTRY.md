# NeuroSense X — Model Registry & Asset Integrity

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Last Verified:** 2026-11-27  

---

## 1. Bundled Models & Runtimes

| Model / Asset | ID / Version | Asset Path(s) | Size | SHA-256 | License | Architecture & Input | Evaluation / Status |
|---|---|---|---|---|---|---|---|
| **GestureMind Generic MLP** | `hagridv2-singlehand-mlp-v1` | `assets/models/hagridv2-singlehand-mlp-v1.json`<br>`models/manifests/hagridv2-singlehand-mlp-v1.json` | 71 KB | `17ba6c7ef67badf2a87f10b9ea56710ac50d7a8d01a6758e7c005a0aa1011c57` | HaGRIDv2 (`CC BY-SA 4.0` variant) | 42-float upright single-hand landmarks → Dense(32, ReLU) → Dense(16, ReLU) → Softmax(11) | **Trained & Bundled** · Test acc `93.90%`, macro-F1 `0.9399` (`951` test samples) · Parity `2.029e-09` · **Device-unverified** |
| **MediaPipe HandLandmarker** | `hand_landmarker.task` | `apps/flutter_app/assets/mediapipe/hand_landmarker.task` | 7.5 MiB | `fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1` | Apache 2.0 (Google MediaPipe) | Live stream RGB/YUV frames (`numHands: 2` supported) | **Bundled** · Re-test pending |
| **MindPicture + BioSense 2.0 Object Detector** | `efficientdet-lite0-fp32-v1` | `apps/flutter_app/assets/models/object_detector.tflite` | 13.8 MiB | `40338edf5ec70d43e318b0a716a84d4564cd1802759a7a07170c7e43796dbf58` | Apache 2.0 | EfficientDet-Lite0 TFLite (`320×320`, 80 COCO classes; BioSense filters to `person` + 10 animal classes + IoU/centroid tracker) | **Bundled / Experimental** · 2D boxes only · **Device-unverified** |
| **BioSense Audio MLP** | `biosense-esc50-mlp-v1` | `assets/models/biosense-esc50-mlp-v1.json`<br>`models/manifests/biosense-esc50-mlp-v1.json` | 39 KB | `cb7a8bd72f306efc4f86671adc9b461f6804d6e44f202888fca9e2e0fcff0e57` | ESC-50 (`CC BY-NC 3.0`, non-commercial research only) | 26 MFCC stats → Dense(24, ReLU) → Dense(12, ReLU) → Softmax(10) | **Trained & Experimental** · Test acc `43.37%`, macro-F1 `0.4300` (`83` test clips) · Parity `4.920e-09` · **Device-unverified** |
| **BioSense Voice Activity Detector (DSP)** | `biosense-vad-dsp-v1` | `lib/features/biosense/domain/voice_activity_detector.dart` | Pure Dart | — | Apache 2.0 (project code) | 25 ms Hamming frame RMS, ZCR, and `300–3400 Hz` speech-band ratio | **Bundled / Experimental** · `4/4` synthetic DSP checks passed; **Device-unverified** |
| **SafePath Monocular Depth** | `midas-v2-1-small-fp32` | `apps/flutter_app/assets/models/midas_v2_1_small.tflite` | 63.3 MiB | Verified in `docs/setup/MIDAS_DEPTH_MODEL.md` | MIT (`isl-org/MiDaS`) | 256×256 relative inverse disparity TFLite | **Bundled / Experimental** · Relative disparity only (never metric meters) · **Device-unverified** |
| **ISL Alphabet & Numbers** | `isl-bimanual-mlp-v1` | `assets/models/isl-bimanual-mlp-v1.json`<br>`models/manifests/isl-bimanual-mlp-v1.json` | 710 KB | Verified on export | Singh et al. 2022 (`CC BY 4.0`) | 93-float bimanual landmarks → 36 classes (`0–9`, `A–Z`) | **Trained & Bundled** · Test acc `75.63%`, macro-F1 `0.7621` (`12,960` samples, 6 cohorts) · Parity `4.788e-09` · **Device-unverified** |
| **ASL Communication Words** | `asl-temporal-seq-v1` | `assets/models/asl-temporal-seq-v1.json`<br>`models/manifests/asl-temporal-seq-v1.json` | 11.5 MiB | `6a9cb0112e9c446c3c9e2f523de6f406e3244c5012cf63d198f256f1f2545b8d` | Microsoft ASL Citizen (`MSRLA` Non-Commercial Research) | `30×93 = 2790` temporal landmarks → 36 everyday/emergency words | **Trained & Experimental** · Test acc `16.63%`, macro-F1 `0.1694` (`475` unseen-signer clips, 44 signers) · Parity `4.706e-09` · **Device-unverified** |
| **BioSense YAMNet AudioSet** | `yamnet-audioset-tflite` | `apps/flutter_app/assets/models/yamnet.tflite` | 3.9 MiB | `4d8b4a53282dc83ef04e3e7dbc4fbc98082e34e44ed798e16c3a0cdd4c584faf` | Apache 2.0 (Google AudioSet YAMNet) | `16 kHz / 15,600`-sample sliding window → 521 multi-label AudioSet classes | **Bundled / Experimental** · Android TFLite native channel (`YamnetAudioChannel.kt`) · **Device-unverified** |
| **BioSense Human Posture** | `pose-landmarker-lite-fp16-v1` | `apps/flutter_app/assets/mediapipe/pose_landmarker_lite.task` | 5.5 MiB | `59929e1d1ee95287735ddd833b19cf4ac46d29bc7afddbbf6753c459690d574a` | Apache 2.0 (Google MediaPipe) | 33 body landmarks → `CoarsePostureClassifier` (`standing`, `sitting`, `other`, `unknown`) | **Bundled / Experimental** · Snapshot + throttled live pose (`>= 800 ms` when people visible) · **Device-unverified** |

---

## 2. Unbundled / Pipeline-Ready Models

| Model / Capability | Planned ID / Schema | Implementation Status | Blocker / Gate |
|---|---|---|---|
| **ISL Isolated-Word Temporal** | `isl-temporal-seq-v1` (`T=30 × 93` floats) | `scripts/prepare_include50.py` + `temporal_pipeline.py` running in background (`isl_include50_temporal.jsonl`) | Extracting remaining INCLUDE-50 clips before training & bundling |

---

## 3. Supported Class Inventories

- **BioSense Visual Living Classes (`11` verified COCO classes):** `person`, `bird`, `cat`, `dog`, `horse`, `sheep`, `cow`, `elephant`, `bear`, `zebra`, `giraffe`.
- **BioSense ESC-50 (`10` classes):** `cat`, `cow`, `crow`, `dog`, `frog`, `hen`, `insects`, `pig`, `rooster`, `sheep`.
- **HaGRIDv2 (`11` classes):** `call`, `fist`, `four`, `like`, `no_gesture`, `ok`, `one`, `palm`, `stop`, `three`, `two_up`. *(Generic gestures only — NOT ISL or ASL.)*
- **EfficientDet-Lite0 (`80` COCO classes):** Full object list used by MindPicture (`person`, `chair`, `bottle`, etc.).
- **ISL Alphabet & Digits (`36` classes):** `0–9`, `A–Z`.
- **ASL Communication Words (`36` classes):** `BAD`, `BATHROOM`, `CALL`, `DOCTOR`, `DRINK`, `EAT`, `FAMILY`, `FRIEND`, `GOOD`, `GOODBYE`, `HAPPY`, `HELLO`, `HELP`, `HOME`, `HOSPITAL`, `HUNGRY`, `LOVE`, `MEDICINE`, `MONEY`, `MORE`, `NEED`, `NO`, `PAIN`, `PHONE`, `PLEASE`, `READ`, `SAD`, `SICK`, `SORRY`, `STOP`, `THANKYOU`, `TIRED`, `WAIT`, `WATER`, `WORK`, `YES`.
