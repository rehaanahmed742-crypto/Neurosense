# Obstacle / nearby-object haptics research

Goal: for blind users, vibrate when an object is nearby. **Not implemented.**

## Why the current app cannot do this safely
- No depth sensor is available on typical phones; the accelerometer only
  measures phone motion, not the distance to surrounding objects.
- The Android proximity sensor only detects whether the screen is covered
  (phone at the ear) — it is not an environmental obstacle sensor.
- Guessing distance from a 2D camera frame without a depth model would create
  dangerous false alerts. NeuroSense X must not do that.

## Realistic options
1. **On-device object detector + relative position** (e.g. MediaPipe Object
   Detector / EfficientDet-Lite0, Apache-2.0 model). Detects what is in frame,
   but **not distance**. Can support "object detected left/right/front"
   descriptions with a confidence score, not proximity alerts.
   Official pinned asset (from `mediapipe_task_vision/lib/models.dart`):
   `https://storage.googleapis.com/mediapipe-models/object_detector/efficientdet_lite0/float32/1/efficientdet_lite0.tflite`
   SHA-256 `40338edf5ec70d43e318b0a716a84d4564cd180275bf64e605e6c43796dbf58`.
   **Status:** EfficientDet-Lite0 (`apps/flutter_app/assets/models/object_detector.tflite`, `13.8 MB`)
   **is bundled** and used in **MindPicture** for 2D bounding-box detection only
   (no distance estimation).
2. **Monocular depth model** (e.g. a licensed depth-estimation TFLite model).
   Needed for genuine relative proximity estimates. Size and licence must be
   reviewed; inference cost on phone hardware must be measured.
3. **External depth hardware** — out of scope for this software project.

## Lightweight monocular depth research candidates
Zero large model download is performed without explicit approval. No depth
model is bundled in NeuroSense X today.

| Candidate | Licence | Estimated Android Footprint | Calibration & Output Constraints |
| --- | --- | --- | --- |
| **MiDaS v2.1 Small (TFLite)** | MIT (verify exact TFLite release card) | ~16–20 MB FP32 (~5–8 MB INT8 quantized), `256x256` input, moderate CPU/NNAPI memory | Outputs **relative inverse depth / disparity**, not metric meters; scale and shift vary per frame and scene. |
| **Depth Anything V2 Small (ViT-S)** | Apache 2.0 | ~95–100 MB FP32 (~25–30 MB INT8 if converted to TFLite), higher peak tensor RAM | Outputs **relative affine-invariant depth**; requires conversion, quantization validation, and mobile thermal benchmarking. |

### Android size, memory, and calibration constraints
- **Relative inverse depth != metric meters:** Monocular depth models predict
  relative disparity/ordering rather than calibrated distance in meters. Without
  camera intrinsics, ground-plane calibration, or known-scale anchoring, an
  app cannot reliably distinguish "0.6 m away" from "1.8 m away" across devices
  with different focal lengths.
- **APK & memory budget:** Bundling a large vision transformer or FP32 depth
  network alongside `hand_landmarker.task` (`7.8 MB`) and
  `object_detector.tflite` (`13.8 MB`) substantially increases APK size and peak
  runtime RAM on entry-level Android phones.
- **Environmental failure modes:** Monocular depth models frequently fail or
  produce noisy disparity on low-light scenes, glass doors, mirrors/reflective
  floors, uniform walls, and sudden downward drop-offs (curbs, stairs, holes).
- **Non-navigation boundary:** Even if a validated monocular depth model is
  approved and benchmarked in the future, SafePath must remain strictly
  supplementary awareness only — never a navigation system, collision-prevention
  guarantee, or replacement for a white cane, guide dog, or other mobility aid.

## Recommendation
Keep MindPicture scoped to honest 2D bounding-box detection with relative
left/centre/right labels. Only enable SafePath relative obstacle guidance after
a validated monocular depth candidate is approved for download, quantized/sized
for mid-range Android hardware, and benchmarked against real failure modes. No
validated depth model is bundled for SafePath today.

## Not done
- No large model download is performed without approval.
- No depth model is bundled, no depth training, and no haptic proximity alerts.
- SafePath remains under development (`Planned / Unavailable`); existing haptics
  are limited to confirmations and recognition results.
