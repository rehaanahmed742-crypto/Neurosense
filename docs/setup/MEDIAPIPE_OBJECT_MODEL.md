# MediaPipe object detector model

Verified 2026-11-27 from the official `mediapipe_vision` model registry
(`packages/mediapipe-task-vision/lib/models.dart` in
`https://github.com/google/flutter-mediapipe`).

- Asset: EfficientDet-Lite0 float32, 80 COCO classes, version 1
- URL: `https://huggingface.co/litert-community/MediaPipe-ObjectDetector-EfficientDet-Lite0/resolve/2c3b3e2fc45b9fddf8ef8ad03a63ca874458add6/efficientdet_lite0_float32.tflite`
- Expected SHA-256: `40338edf5ec70d43e318b0a716a84d4564cd1802759a7a07170c7e43796dbf58`
- Downloaded size: 13,836,895 bytes (≈13.2 MiB)
- Actual SHA-256 after download: **matches expected exactly**
- Local path: `apps/flutter_app/assets/models/object_detector.tflite` (git-ignored binary)

Reproduce:

```bash
curl -L -o apps/flutter_app/assets/models/object_detector.tflite "<URL above>"
sha256sum apps/flutter_app/assets/models/object_detector.tflite
```

The app loads the model from the bundled asset at startup. No runtime download
occurs.

## Limits
This model reports 2D bounding boxes and class labels. It does **not** provide
distance, depth, obstacle proximity or safety guarantees. MindPicture shows
only "left/middle/right of image" as an approximate, clearly labelled
inference from the bounding box centre.
