# NeuroSense X — Continuous ISL-to-English Translation Architecture

**Date:** 2026-11-28  
**Schema Version:** `isl-multimodal-holistic-v1` (`115` floats/frame)

---

## 1. End-to-End Pipeline

```
Camera Frame (YUV420)
  -> LatestFrameScheduler (maxInFlight=1, adaptive 45-220ms, stale rejection)
  -> Fixed-point YUV -> RGB + MediaPipe HandLandmarker (21x2) [+ optional PoseLandmarker]
  -> MultimodalSignFeatureExtractor (115-dim `isl-multimodal-holistic-v1`, upright unmirrored)
  -> Timestamped Rolling Temporal Buffer + ContinuousSignSegmenter (motion energy + pause + CTC blank)
  -> ContinuousIslTranslationService (`isl-continuous-translator-v1` when bundled; else honest Unavailable)
  -> TranslationSanityGuard (negation, numbers, anti-hallucination, uncertainty gate)
  -> Live English Subtitles (immediately below camera) -> Sentence Confirmation -> AppVoice TTS / SharedContext
```

---

## 2. Multimodal Feature Schema (`isl-multimodal-holistic-v1`)

| Indices | Count | Description | Normalization / Rules |
|---|---|---|---|
| `0..92` | `93` | `isl-bimanual-static-v1` (Left hand 42, Right hand 42, presence 2, wrist delta/dist 3, palm/pinch spans 4) | Rotated upright; **never mirrored** so asymmetric two-hand roles remain intact |
| `93..110` | `18` | 9 upper-body pose points (nose, L/R shoulders, L/R elbows, L/R wrists, L/R hips) | Normalized to shoulder midpoint & `max(shoulder_span, 0.05)`; zero-filled when visibility `< 0.25` |
| `111` | `1` | `pose_valid` mask | `1.0` when upper-body pose is valid, `0.0` otherwise |
| `112..113` | `2` | `left_hand_to_head_dist`, `right_hand_to_head_dist` | Upright Euclidean distance from hand wrist to nose when both valid; `0.0` otherwise |
| `114` | `1` | `bimanual_motion_energy` | Mean wrist displacement vs previous frame clamped to `[0.0, 1.0]` |

---

## 3. Automatic Sign Segmentation (`ContinuousSignSegmenter`)

- **Phases:** `idle` → `signingStarted` → `signingInProgress` → `partialRecognition` → `utteranceBoundary` → `finalizedUtterance` (or `uncertain`).
- **Signals:** Combines real-time `bimanual_motion_energy` (movement onset vs hold/rest), hand presence duration, natural pause threshold (`pauseBoundaryMs`, default `850 ms`), max utterance duration (`maxUtteranceMs`, default `12,000 ms`), and CTC-style blank/transition collapsing so repeated signs separated by a transition are preserved without turning every frame into a duplicate token.
- **Manual Fallback:** `Finish sentence` button commits any active utterance immediately.

---

## 4. Semantic Accuracy & Anti-Hallucination (`TranslationSanityGuard`)

1. Rejects empty, repetitive, or below-threshold outputs with `"Translation uncertain — please repeat or clarify."`.
2. Verifies that **numeric tokens** and **negation cues** (`no`, `not`, `never`, `cannot`, `don't`) present in recognized sign evidence are not dropped or inverted by translation post-processing.
3. Never substitutes HaGRIDv2 generic gestures or `A–Z` alphabet predictions when in `Live ISL Conversation` mode, and never auto-speaks partial or uncertain translations.

---

## 5. Mobile Deployment Format

- **Target Runtime:** TFLite / LiteRT (`org.tensorflow:tensorflow-lite:2.16.1`, already linked in `build.gradle.kts`) for a quantized Temporal CNN + BiGRU CTC encoder and compact Seq2Seq decoder (`isl-continuous-translator-v1`), keeping `<= 25 MiB` footprint alongside existing bundled JSON/TFLite models.
- **Current Bundle Status:** `isl-continuous-translator-v1` is **trained and bundled** but is a **closed-set 100-sentence ISL-CSLTR recogniser**, not unrestricted translation. It has no medical vocabulary and no measured OOD rejection; see `docs/ISL_TRANSLATION_CRITICAL_AUDIT.md`. The claim "Unavailable pending training" in earlier docs is obsolete.
