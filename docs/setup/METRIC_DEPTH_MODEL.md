# Depth Anything V2 Metric (Hypersim) — SafePath accurate nearby-obstacle model

SafePath's accurate nearby-obstacle path uses **Depth Anything V2 Small metric depth**
fine-tuned on Hypersim (indoor). Unlike MiDaS v2.1 Small (relative inverse
disparity), this model outputs **metric metres**, so haptic/voice thresholds
are real distances (e.g. "obstacle 1.2 m ahead").

## Source
- HF repo: `litert-community/Depth-Anything-V2-Metric-Hypersim-Small`
- Base checkpoint: `depth-anything/Depth-Anything-V2-Metric-Hypersim-Small`
- File: `Depth-Anything-V2-Metric-Hypersim-Small-fp32.tflite` (98.9 MB, FP32)
- License: Apache 2.0

## Destination
`apps/flutter_app/assets/models/depth_anything_v2_metric_hypersim_small.tflite`
(git-ignored binary).

## Tensor spec
- Input `pixel_values`: `[1, 3, 518, 518]` float32 NCHW, ImageNet-normalized.
  Preprocessing: center-crop to square, RGB, /255, resize 518 (cubic),
  normalize mean=[0.485,0.456,0.406] std=[0.229,0.224,0.225], NCHW.
- Output `depth_metres`: `[1, 518, 518]` float32, metric metres (max_depth=20).
- TFLite signature: `main`.

## Native channel
`MetricDepthChannel` (`com.neurosense.neurosense_x/metric_depth`) runs the
model off the UI thread, center-crops, and block-averages the 518x518 output
to a 32x32 metre grid sent to Dart.

## Safety boundaries
- Indoor-trained (Hypersim); outdoor accuracy degrades. Add the VKITTI
  variant (`Depth-Anything-V2-Metric-VKITTI-Small`) for street use.
- Still monocular: glass, mirrors, thin poles and drop-offs may be missed.
  Always pair with the white cane. The metric drop-off cue is a heuristic.
- ~2.5 s/frame on CPU; NNAPI/GPU delegate recommended on device.

## Verify
    python scripts/verify_metric_depth_model.py --image photo.jpg

## Phone-only operation (no cane) — status & limits

The goal is phone-only navigation. What is in place:
- Continuous scanning with metric distance + direction haptics (left/center/right).
- Voice announcements with real distances ("obstacle ahead, 1.2 meters").
- Drop-off / stairs cue (metric vertical discontinuity).
- Indoor (Hypersim) + outdoor (VKITTI) model switching via `setSceneMode('indoor'|'outdoor')`.
- Low-light warning; object-detection fusion (YOLO/COCO) for thin obstacles.

What still requires a cane / field validation:
- Glass doors, mirrors, thin poles at an angle, and curbs are unreliable for any
  monocular depth model.
- Field of view is limited to the camera's forward cone; lateral/overhead
  obstacles outside it are invisible.
- Holding the phone at chest height, forward-facing, is required; pocket or
  swinging use breaks detection.
- Battery and thermal limits on continuous 2 fps inference.
- No clinical user testing has been done. Treat as an aid, not a replacement,
  until validated with blind users under O&M (orientation & mobility) guidance.

## Training (indoor + outdoor fine-tuning)
Training/fine-tuning Depth Anything V2 metric requires a GPU and a metric-depth
dataset (Hypersim, VKITTI, NYU Depth V2, KITTI). This workstation has no GPU
and no PyTorch, so training was not performed here. To fine-tune:
1. Use the official metric_depth training code from Depth Anything V2.
2. Export to ONNX, then convert to TFLite with ai-edge-torch or onnx2tf.
3. Drop the resulting `.tflite` into `assets/models/` and add a variant branch
   in `MetricDepthChannel.assetPath()`.

A Colab notebook recipe is recommended for the actual training run.
