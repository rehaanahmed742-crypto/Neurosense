# NeuroSense X — BioSense 2.0 Multimodal Architecture

**Last Updated:** 2026-11-27  
**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Module:** `apps/flutter_app/lib/features/biosense/`

---

## 1. Design Principles & Boundaries

1. **Multimodal Evidence Without Fabrication:** Visual detections (`EfficientDet-Lite0`), acoustic animal sound predictions (`biosense-esc50-mlp-v1`), and acoustic voice activity (`VoiceActivityDetector`) are combined explicitly while preserving separate confidence values and reliability metadata.
2. **Never Add Audio to Visual Counts:** Hearing a bark while seeing one dog never increases the visible dog count to two, and never assumes the visible dog produced the sound.
3. **Anonymous Session-Local Tracking:** Track IDs (`Person #1`, `Dog #1`) exist only inside the active session and are reset on mode switch, camera switch, pause, or disposal. No face recognition, voiceprints, or cross-session re-identification exist.
4. **Asset Reuse & Zero Competing Camera Sessions:** Visual detection reuses the already-bundled `assets/models/object_detector.tflite` (`13.8 MiB`, Apache 2.0) and `CameraController` / `mediapipe_vision` conversion helpers (`visionImageFromCameraImage`, `uprightRotationDegrees`).
5. **Strict Safety & Privacy:** Camera and microphone activate only after explicit user interaction. Temporary WAV files and snapshot JPEGs are deleted immediately after inference or cancellation. BioSense outputs never replace a white cane, guide dog, or human judgment.

---

## 2. Verified On-Device Models & Assets

| Component | Asset / Implementation | Verified Status | Limitations |
|---|---|---|---|
| **Visual Person & Animal Detector** | `assets/models/object_detector.tflite` (EfficientDet-Lite0 COCO, `13.8 MiB`, Apache 2.0) | **Bundled & Verified** (`labels.txt` lines 0, 15–24) | 2D bounding boxes only; no metric depth or reflection immunity. Supported living classes: `person`, `bird`, `cat`, `dog`, `horse`, `sheep`, `cow`, `elephant`, `bear`, `zebra`, `giraffe`. |
| **Acoustic Animal Classifier** | `assets/models/biosense-esc50-mlp-v1.json` (`39 KB`, CC BY-NC 3.0) | **Bundled / Experimental** (`43.37%` acc, `0.4300` macro-F1 on 83 test clips) | 10 ESC-50 animal sound classes (`cat`, `cow`, `crow`, `dog`, `frog`, `hen`, `insects`, `pig`, `rooster`, `sheep`). Studio-clip baseline; degrades in mobile ambient noise. |
| **Voice Activity Detection (VAD)** | Pure-Dart frame-level DSP (`VoiceActivityDetector`) over 16-bit PCM WAV (`RMS`, `ZCR`, `300–3400 Hz` speech-band energy ratio) | **Implemented / Local DSP** | Reports `speechDetected`, `noSpeech`, or `uncertain`; never identifies speakers, counts speakers, or transcribes speech. |
| **Human Posture Estimation** | `PoseEstimator` domain seam + `CoarsePostureClassifier` (`standing`, `sitting`, `other`, `unknown`) | **Seam Ready / Model Unbundled** | No `pose_landmarker.task` or MoveNet model is bundled without approval; posture reports `unknown` (`Unavailable`) until a verified model is approved and bundled. |
| **Advanced Audio Event Classifier** | `AudioEventClassifier` multi-label interface (`YAMNet` / compact AudioSet research target) | **Interface Ready / Model Unbundled** | Researched (`YAMNet` ~3.7 MB TFLite, Apache 2.0); not downloaded without user approval. |

---

## 3. Layered Module Structure (`lib/features/biosense/`)

```text
biosense/
├── domain/
│   ├── biosense_entity.dart        # Typed BioSenseEntity, BioSenseBox, BioSenseCounts, enums, COCO living class registry
│   ├── detection_filter.dart       # Class filtering, score thresholds, screen-containment filter, border partial-visibility, class-aware NMS
│   ├── multi_object_tracker.dart   # Session-local IoU + centroid association tracker, confirmation/expiration, motion smoothing
│   ├── pose_estimator.dart         # PoseEstimator seam, box-to-pose association guard, CoarsePostureClassifier
│   ├── voice_activity_detector.dart# Frame DSP speech/no-speech/uncertain detector (no speaker ID)
│   ├── audio_events.dart           # AudioClassificationResult, AudioInputDiagnostics, AudioEventClassifier seam
│   ├── multimodal_fusion.dart      # Timestamp-aligned visual + acoustic evidence fusion (separate confidences, expiration)
│   └── environment_summary.dart    # Deterministic natural-language summary generator from fused evidence
├── data/
│   ├── audio_capture.dart          # RecordAudioCapture boundary (WAV 16kHz/44.1kHz mono)
│   ├── audio_features.dart         # Hardened WAV parser (mono + stereo downmix) + 26-MFCC parity extractor + PCM decode
│   └── biosense_vision_service.dart# MediaPipe ObjectDetector wrapper (liveStream + still image) reusing object_detector.tflite
└── presentation/
    ├── biosense_controller.dart    # 4 operating modes (liveVision, audioScan, multimodal, snapshot), throttling, AppVoice, cleanup
    ├── biosense_screen.dart        # Midnight Design System UI: live preview + boxes, counting dashboard, entity cards, audio panel, summary
    └── biosense_overlay_painter.dart# CustomPainter rendering bounding boxes, anonymous track IDs, and confidence pills
```

---

## 4. Data Flow & Threading

1. **Live Vision / Multimodal Camera Loop:**
   - `CameraController.startImageStream` delivers frames throttled by `minDetectionInterval` (`400 ms` default, ~2.5 Hz max inference) to prevent thermal/CPU saturation.
   - `visionImageFromCameraImage` converts YUV420/BGRA frames and passes upright rotation (`uprightRotationDegrees`) to `MediaPipe` `ObjectDetector` (`RunningMode.liveStream`).
   - `DetectionFilter` filters to the 11 living COCO classes, suppresses detections contained inside `tv`/`laptop`/`cell phone` screen boxes, flags partial border visibility, and runs class-aware NMS.
   - `MultiObjectTracker` updates session-local tracks (`Person #1`, `Dog #1`), computes smoothed left/right/stationary motion, attaches posture from `PoseEstimator` only when available and spatially matched, and produces `BioSenseCounts`.
2. **Audio Scan / Multimodal Mic Capture:**
   - User explicitly triggers recording (auto-capped at `15 s`, minimum `0.5 s`).
   - On stop, `compute()` runs WAV decoding, `AudioInputDiagnostics` (silence/clipping check), `VoiceActivityDetector`, and `wavBytesToFeatures` (26 MFCCs) off the UI isolate, then deletes the temporary WAV file in `finally`.
3. **Fusion & Summary:**
   - `MultimodalFusionEngine` aligns recent visual state and recent acoustic events (expiring stale audio evidence after `8 s`), then `EnvironmentSummaryEngine` produces deterministic spoken/displayed summaries.
