# NeuroSense X — ISL Implementation Plan

**Date:** 2026-11-27  
**Constraint:** Do not fabricate model weights or accuracy. Build genuine, tested pipelines and UI workflows; keep unvalidated/untrained models cleanly marked `Unavailable` / `Experimental` until approved datasets and training runs produce verified weights.

---

## Phased Execution Plan

### Phase A — Multi-Hand Temporal Landmark Engine (Step 4 — Executable Now)
- **Python (`engines/python/neurosense_isl/`):**
  - Implement canonical two-hand ordering (`Left` slot + `Right` slot via MediaPipe handedness), `isl-bimanual-static-v1` (`93` features), temporal sequence ring/window buffer (`T=30`, missing-frame masks, deterministic padding/truncation, stale-frame rejection), and shared parity fixture generator (`tests/fixtures/isl_landmark_parity.json`).
  - Add thorough Python unit tests covering single-hand, two-hand, missing hands, invalid/NaN landmarks, rotation, temporal buffers, resets, and dimensions.
- **Dart (`apps/flutter_app/lib/features/gesturemind/domain/multi_hand_landmarks.dart` & `temporal_landmark_buffer.dart`):**
  - Implement bit-equivalent `isl-bimanual-static-v1` (`93` floats) extraction and `TemporalLandmarkBuffer` matching the Python parity fixture to `<= 1e-6`.
  - Keep existing `flattenHandLandmarks` (`42` dims) for HaGRIDv2 completely intact.
  - Wire `HandLandmarkerResult.handedness` into GestureMind's processing layer.

### Phase B — ISL Training, Validation & Export Pipeline (Step 5 & 7 — Reproducible Code Now, Training Gated on Dataset Approval)
- Implement `engines/python/neurosense_isl/pipeline.py`, `dataset.py`, `splitting.py`, `evaluation.py`, `export.py` supporting:
  - Signer-independent grouped splits (zero signer/video overlap).
  - Full metric reporting: accuracy, balanced accuracy, macro precision/recall/F1, per-class scores, confusion matrix, unknown-sign rejection rate, model byte size.
  - Missing-dataset clean exit (`[no_dataset]`, zero fake weights written).
  - Export to NeuroSense JSON v1 (for static MLP) + deployment parity verification script.

### Phase C — GestureMind Dual-Mode Integration (Step 6 — Executable Now)
- Extend GestureMind with a genuine mode selector:
  - **Generic Gestures (`HaGRIDv2`, 11 classes)** — fully active on-device.
  - **Indian Sign Language (`ISL`)** — uses its own dedicated `IslInferenceService` reading an explicit ISL model manifest (never HaGRIDv2!), temporal stabilization (`TemporalSignStabilizer`: sliding window smoothing, stable-sign confirmation, duplicate suppression, no-sign reset, stale cancellation), supported vocabulary browser, and an **honest `ISL Model Unavailable` state** when no trained ISL model asset is bundled yet (while still enabling live two-hand landmark preview + ISL composition/reference tools).

### Phase D — End-to-End ISL Communication & Learning Workflows (Steps 8, 9, 10 — Executable Now)
- **Step 8 (ISL → Text & Speech):** Editable sign composition bar inside GestureMind (`Confirm sign`, `Append`, `Space`, `Backspace`, `Undo`, `Clear`, `Copy`, `Speak` via `AppVoice`, `Send to SharedContext`), never auto-speaking unstable predictions.
- **Step 9 (Text & Speech → ISL Reference):** Verified offline ISL reference catalog (alphabet A–Z descriptions & two-hand cues, numbers 0–9, common ISL words with explicit distinction between **Dictionary Lookup**, **Fingerspelling Fallback**, and **True ISL Grammar Translation**—never generating fake animated hand poses).
- **Step 10 (ISL Learning Center):** Accessible learning view inside GestureMind/More with Alphabet A–Z browser, Numbers 0–9 browser, category filter, search, local practice progress (`SharedPreferences`), and honest practice disclaimer when live ISL validation model is unavailable.

### Phase E — Continuous ISL Research Infrastructure (Step 11 — Executable Now)
- Document and implement sequence-level research utilities (CTC-compatible gloss sequence formatting, Word Error Rate / WER calculation, non-manual marker schema placeholders) marked strictly **Experimental / Research Only** until continuous datasets (`ISL-CSLTR`) are approved and downloaded.

### Gate for Real ISL Model Training
Before downloading `Singh et al. 2022` (`~3–10 GB`) or `INCLUDE-50` (`~10–15 GB`), obtain explicit user approval confirming disk budget on `/run/media/irfan/0ADF-7DAE` (`29 GB` free) and CC BY 4.0 attribution terms.
