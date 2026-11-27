# NeuroSense X — ISL Model Architecture

**Date:** 2026-11-27  
**Status:** Architecture Specification (Pre-Training; zero fabricated weights)

---

## 1. Linguistic & Geometric Requirements for ISL

1. **Two-Handedness (Bimanual Signs):** Unlike ASL fingerspelling (single-hand) or HaGRIDv2 (single-hand generic gestures), most ISL A–Z letters and everyday ISL words involve **both hands simultaneously** (contact, crossing, relative spacing, palm orientation).
2. **Upper-Body Context:** For isolated words (INCLUDE) and continuous signing (ISL-CSLTR), hand position relative to head/shoulders/torso (signing space) is linguistically significant. Destroying inter-hand or hand-to-body spatial relationships by normalizing each hand independently in isolation loses bimanual contact cues.
3. **No Naive Left-Right Mirroring:** Automatically mirroring landmarks horizontally can invert handedness roles (dominant vs. non-dominant hand in two-handed asymmetric ISL signs). Mirroring may only be applied to display preview alignment when symmetric, or explicitly tested as a class-preserving augmentation during training—never silently applied to destroy asymmetric two-hand cues.
4. **Static vs. Dynamic:**
   - Static ISL posture baseline (alphabet/numerals except dynamic `J`, `Z`): fixed-frame two-hand + relative geometry feature vector.
   - Dynamic ISL baseline (motion letters `J`/`Z`, isolated words, continuous phrases): temporal sequence of multi-hand + upper-body features over window `T` frames with real timestamps and missing-hand masks.

---

## 2. Versioned Feature Schemas

### Schema A — `isl-bimanual-static-v1` (Static Two-Hand Alphabet / Digits)
Preserves existing `hagridv2-singlehand-mlp-v1` (`42` dims) untouched; defines a **separate** schema for static ISL frames:

- **Canonical Hand Ordering:**
  - Slot 0 = **Left hand** (`21 × 2 = 42` coordinates `[x, y]` or `21 × 3 = 63` with `z`; v1 uses `2D (x, y)` + `z` relative to wrist = `63` or `2D` normalized `(x, y)` = `42` per hand + metadata).
  - Specifically, for compact cross-language MLP parity (`Python / C++ / JS / Dart`):
    - **Left hand landmarks** (`42` floats: `[x0, y0, ..., x20, y20]`, zero-filled when absent)
    - **Right hand landmarks** (`42` floats: `[x0, y0, ..., x20, y20]`, zero-filled when absent)
    - **Presence flags** (`2` floats: `left_present`, `right_present` in `{0.0, 1.0}`)
    - **Inter-hand wrist delta & distance** (`3` floats: `dx = rx0 - lx0`, `dy = ry0 - ly0`, `dist = hypot(dx, dy)` when both hands present, else `0.0`)
    - **Hand-internal bone/span scale features** (`4` floats: left palm span `dist(0, 9)`, right palm span `dist(0, 9)`, left index-thumb pinch `dist(4, 8)`, right index-thumb pinch `dist(4, 8)`)
    - **Total static bimanual feature vector (`isl-bimanual-static-v1`):** **`93` floats** (`42 + 42 + 2 + 3 + 4`).
- **Coordinate Space:** Always rotated into **upright display orientation** via `rotateNormalizedPoint` (matching camera orientation), **never mirrored** for model inference.
- **Optional Wrist-Relative Normalization:** Preserved via inter-hand wrist delta `(dx, dy, dist)` + global normalized positions `[0, 1]` so bimanual contact and relative vertical/horizontal placement remain intact.

### Schema B — `isl-temporal-seq-v1` (Dynamic Signs & Isolated Words)
- **Per-Frame Feature Vector (`93` dims from Schema A + optional `18` upper-body pose dims = `93` or `111` dims):**
  - Core hand-only mode (`93` dims) works directly with Android MediaPipe `HandLandmarker(numHands: 2)` already bundled (`hand_landmarker.task`).
  - Extended holistic mode (`+18` upper-body pose points: nose, left/right shoulders, elbows, wrists normalized to shoulder midpoint & shoulder width) when a pose detector is added for upper-body ISL words.
- **Temporal Buffer:**
  - Fixed sequence length `T = 30` frames (at ~15–30 fps, ~1.0–2.0s sign window).
  - Real monotonic frame timestamps (`timestampMs`), rejecting out-of-order or stale frames (`age > maxStaleMs`).
  - Missing-landmark mask `M[t]` (`1` = at least one hand detected, `0` = padded/missing frame).
  - Pad/truncate deterministically: left-pad or zero-pad with mask `0` when `length < T`, uniform temporal resampling or tail window when `length > T`.

---

## 3. Model Architecture Selection & Deployment Formats

| Task | Selected Architecture | Input Shape | Deployment Format | Rationale |
|---|---|---|---|---|
| **Static ISL Alphabet / Numbers (Step 5)** | Compact **MLP (`93 → 128 → 64 → C`)** with ReLU + Softmax + **Unknown/No-Sign class** | `[1, 93]` | NeuroSense Shared JSON v1 (`MlpEngine` in Python/C++/JS/Dart) **or** TFLite | Sub-millisecond CPU inference, zero new native dependencies, exact cross-language parity |
| **Dynamic ISL Words (Step 7)** | Lightweight **Temporal GRU / 1D-TCN** (2-layer Depthwise-Separable 1D-CNN + BiGRU or Global Temporal Pooling, ~150K–400K params) | `[1, 30, 93]` (or `111` w/ pose) | **TFLite (`.tflite`)** via `tflite_flutter` / MediaPipe LiteRT | Real-time `<15 ms` on Android CPU, supports motion trajectories (`J`, `Z`, INCLUDE-50 words) |
| **Continuous ISL Research (Step 11)** | **1D-TCN + BiGRU + CTC Loss** (gloss sequence decoding) | `[1, T_var, 111]` | Experimental Python / ONNX / TFLite research pipeline | Separates gloss recognition from English NMT translation; avoids fake word concatenation |

---

## 4. Unknown-Sign Rejection & Temporal Stabilization

1. **Class Rejection:** Both static and temporal models reserve an explicit `no_sign` / `unknown` rejection threshold (`confidence < threshold` OR top class in `negativeLabels`, e.g. `no_sign`).
2. **Temporal Stabilization (GestureMind ISL Mode):**
   - Rolling window of `N` predictions (e.g. `N = 5` frames).
   - **Stable-sign confirmation:** Require `>= K` matching high-confidence frames (e.g. `3/5`) before showing a confirmed sign candidate.
   - **Duplicate suppression & cooldown:** Suppress repeating the same confirmed sign while held; reset state after `M` consecutive no-hand / no-sign frames (`noSignResetFrames`).
   - **Stale prediction cancellation:** Generation token invalidated on mode switch, stop, pause, or camera switch.
