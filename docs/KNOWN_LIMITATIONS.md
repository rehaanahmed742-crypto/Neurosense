# NeuroSense X — Known Limitations & Scope Boundaries

**Last Updated:** 2026-11-27

---

## 1. Sign Language & Gesture Recognition (`GestureMind`)

- **HaGRIDv2 vs. ISL:** The bundled `hagridv2-singlehand-mlp-v1` model recognizes only **10 generic single-hand gestures + `no_gesture`**. It is **not** an Indian Sign Language (ISL) or ASL translation model, and its outputs are never substituted when GestureMind is in ISL mode.
- **Live ISL Recognition Unavailable Until Trained:** No trained ISL model (`assets/models/isl-bimanual-mlp-v1.json` or temporal word model) is bundled yet because the large ISL video/image datasets (`Singh et al. 2022`, `INCLUDE`) require explicit user download approval. While unbundled, ISL Live mode renders real two-hand MediaPipe landmark overlays and reports `ISL Recognition Model Unavailable` honestly.
- **ISL Reference vs. Full Grammar Translation:** The offline ISL Reference & Learning Center provides **Dictionary Lookup** (A–Z, 0–9, 12 common vocabulary signs) and **A–Z / 0–9 Fingerspelling Fallback** only. Full continuous ISL grammar translation and animated 3D signing avatars are **not implemented**; English word order is never silently substituted as ISL grammar, and arbitrary hand poses are never synthesized.
- **Educator Review Required:** Before making educational claims about ISL sign guidance in the Learning Center, review by qualified ISL educators / Deaf community signers is required.

---

## 2. Visual & Spatial Modules (`MindPicture`, `SafePath`, `VisualMemory`)

- **No Metric Depth or Distance Estimation:** `MindPicture` uses EfficientDet-Lite0 (80 COCO classes, 2D bounding boxes only). It computes relative horizontal placement (`left`, `middle`, `right` of the frame) and **cannot** measure distance in meters, depth, drop-offs, stairs, or collision risk.
- **SafePath Experimental Status:** SafePath has no bundled monocular depth model. It must **never** be used for obstacle avoidance, road crossing, or as a substitute for a white cane, guide dog, or human orientation & mobility training.
- **VisualMemory Staleness:** Saved object locations reflect a past moment in time and become outdated immediately if objects are moved; observations older than 6 hours are flagged as potentially outdated.

---

## 3. Audio & Speech (`BioSense`, `SharedContext`)

- **BioSense Experimental Accuracy (`43.37%`):** `biosense-esc50-mlp-v1` is a 10-class animal sound research baseline (`CC BY-NC 3.0` non-commercial dataset) with `43.37%` test accuracy (`0.4300` macro-F1). Prediction confidence is **not** accuracy; it must never be relied upon to detect dangerous animals or safety hazards.
- **Android Speech Recognition:** `SharedContext` uses Android's `speech_to_text` service, which on many devices routes audio through Google/OEM speech recognition services (potentially requiring internet access depending on device offline language packs).

---

## 4. Verification & Hardware Constraints

- **Automated Tests Mock Hardware:** All `172` Flutter tests mock `CameraController`, `HandLandmarker`, `ObjectDetector`, `AudioCapture`, `SpeechRecognizer`, `flutter_tts`, and `BackgroundShakeService` MethodChannels. Automated test passes do **not** prove physical-device behavior.
- **Physical Device Verification Pending:** No Android device is currently attached via `adb`. All camera orientation, MediaPipe landmark alignment, Android 14+ foreground shake service behavior, live STT silence auto-stop, and TalkBack focus-order checks remain **device-unverified** until tested by the owner on physical hardware.
- **Disk Space Constraint:** Root/storage (`/` and `/storage`) has `3.0G` free (`96%` used); USB (`/run/media/irfan/0ADF-7DAE`) has `29G` free (`53%` used). Incremental builds only; `flutter clean` and cache deletion must be avoided.
