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
   Not downloaded yet.
2. **Monocular depth model** (e.g. a licensed depth-estimation TFLite model).
   Needed for genuine proximity/distance estimates. Size and licence must be
   reviewed; inference cost on phone hardware must be measured.
3. **External depth hardware** — out of scope for this software project.

## Recommendation
Start with option 1 for honest relative-position awareness, clearly labelled as
supplementary. Only add vibration "nearby object" alerts after option 2 is
validated with real measurements. No such model is bundled today.

## Not done
No model download, no training, no haptic proximity alerts. The existing
haptics are limited to confirmations and recognition results.
