# NeuroSense X — Known Limitations & Scope Boundaries

**Last Updated:** 2026-11-28  
**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`

---

## 1. Sign Language & Gesture Recognition (`GestureMind`)

- **HaGRIDv2 vs. ISL/ASL:** The bundled `hagridv2-singlehand-mlp-v1` model recognizes only **10 generic single-hand gestures + `no_gesture`** (`93.90%` test accuracy). It is **not** an Indian Sign Language (ISL) or ASL translation model, and its outputs are never substituted when GestureMind is in ISL or ASL mode.
- **ISL & ASL Model Scope:**
  - **ISL Alphabet & Digits (`isl-bimanual-mlp-v1`):** `75.63%` test accuracy / `0.7621` macro-F1 across 36 static classes (`0–9`, `A–Z`) from Singh et al. 2022 (`CC BY 4.0`). Dynamic letter trajectories (`J`/`Z`) are not modeled by the static 93-dim classifier.
  - **ISL Isolated Words (`isl-temporal-seq-v1` & `isl-proto-encoder-v1`):** Trained on AI4Bharat INCLUDE-50 (`CC BY 4.0`, 869 clips across 50 words). Remains **Experimental** (`22.47%` temporal MLP test acc; `39.89%` Recall@1 / `73.03%` Recall@5 for the 64-dim cosine prototype encoder).
  - **ASL Communication Words (`asl-temporal-seq-v1` & `asl-proto-encoder-v1`):** Trained on Microsoft ASL Citizen 36-word subset (`MSRLA` Non-Commercial Research Only; `16.63%` temporal MLP acc; `18.32%` cls acc / `44.21%` Recall@5 for prototype retrieval). Non-commercial research use only.
- **Continuous ISL Sentence Translation & Recorded Video Decoder:** The full continuous ISL-to-English runtime pipeline (`MultimodalSignFeatureExtractor` `115`-dim features, `ContinuousSignSegmenter`, `TranslationSanityGuard`, **Live ISL Conversation** UI, and **Video** SRT/VTT/TXT export UI) is implemented, **the trained continuous weights (`isl-continuous-translator-v1`) are bundled but cover only 100 memorised ISL-CSLTR sentences — not unrestricted translation, and not medical vocabulary. Native frame-by-frame recorded-video MediaPipe decoding remains unbundled** until paired continuous dataset downloads (`ISLTranslate`, `iSign`) and training compute/PyTorch dependencies are approved. The model is labelled experimental/closed-set; earlier "Model Unavailable" wording is obsolete. Unsupported signing is now rejected when no hands are detected, but with visible hands it may still produce a memorised sentence; such output is a draft requiring signer confirmation and is never auto-confirmed or auto-spoken. The app never substitutes `A–Z` alphabet or HaGRIDv2 predictions (an explicit opt-in experimental sequence assist using the 50-word prototype encoder is disclosed as isolated word drafts only). Synthesized signing avatars are **not implemented**; Reference uses **Dictionary Lookup** and **A–Z / 0–9 Fingerspelling Fallback**.
- **Educator Review Required:** Before making educational claims about sign guidance in the Learning Center, review by qualified ISL/ASL educators and Deaf community signers is required.

---

## 2. Visual & Spatial Modules (`MindPicture`, `SafePath`, `VisualMemory`)

- **No Metric Distance Estimation:** `EfficientDet-Lite0` (`object_detector.tflite`, 80 COCO classes) and `MobileCLIP-S2` (`mobileclip_s2_image.tflite`, 1,254 open-vocab prompts) produce **2D image-space detections/similarities only** and cannot measure meters, depth, or collision safety.
- **SafePath Relative Disparity Only (`MiDaS v2.1 Small`):** `midas_v2_1_small.tflite` (`MIT`) computes **relative inverse disparity** (`256×256`), never calibrated distance in meters/feet. Known failure modes include low light, glass, mirrors, uniform walls, stairs, curbs, and drop-offs. SafePath must **never** replace a white cane, guide dog, or orientation & mobility training.
- **VisualMemory Staleness:** Saved observations reflect a past moment in time and may become outdated immediately; records older than 6 hours are flagged as potentially outdated.

---

## 3. Audio, Speech & Triggers (`BioSense`, `SharedContext`, `Settings`)

- **BioSense Experimental Models:**
  - `biosense-esc50-mlp-v1` (`CC BY-NC 3.0`, non-commercial research only) achieved `43.37%` test accuracy (`0.4300` macro-F1) across 10 animal sound classes.
  - `yamnet.tflite` (521 AudioSet classes) and `pose_landmarker_lite.task` (33 landmarks) run locally on Android; local mobile accuracy and false-positive rates remain **device-unverified**. Audio detections never count speakers or attribute sounds to specific visible individuals.
- **Android Speech Recognition:** `SharedContext` and Voice Command (`speech_to_text`) depend on Android's system `RecognitionService`, which may require network access depending on installed offline language packs.
- **Background Shake & Android BAL:** Android 10–16 restricts background activity launches (`startActivity` from background services while locked/off). `ShakeForegroundService` sends an internal broadcast and attempts launch best-effort; lock-screen behavior remains **device-unverified**.

---

## 4. Verification & Hardware Constraints

- **Automated Tests Mock Hardware:** Flutter tests mock `CameraController`, `HandLandmarker`, `ObjectDetector`, `AudioCapture`, `SpeechRecognizer`, `flutter_tts`, and Android MethodChannels.
- **Physical-Device Verification Pending:** No Android device was attached via `adb` during automated verification. Real-device camera FPS, GestureMind thermal/CPU latency, MediaPipe landmark alignment, TalkBack focus order, and hardware button/vibration behavior remain **device-unverified** until owner testing (`docs/PHYSICAL_DEVICE_TEST_CHECKLIST.md`).
- **Storage Constraint:** Root `/` (`6.3G` free) and `/home` (`11G` free) remain tight; USB workspace `/run/media/irfan/0ADF-7DAE` has `15G` free. Incremental builds only (`flutter clean` and cache deletion prohibited).
