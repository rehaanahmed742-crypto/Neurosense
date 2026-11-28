# NeuroSense X — Continuous ISL-to-English Translation Status

**Repository:** `/run/media/irfan/0ADF-7DAE/neurosense-x`  
**Baseline Commit:** `bfa9fd6`  
**Updated:** 2026-11-28

---

## 1. Recovered Project State (Step 0)

- **Bundled & Verified Models in GestureMind:**
  - `hagridv2-singlehand-mlp-v1` (`42`-dim single-hand generic gestures, `11` classes, `93.90%` test accuracy — **not ISL**).
  - `isl-bimanual-mlp-v1` (`93`-dim static bimanual landmarks, `36` ISL A–Z / 0–9 classes, `75.63%` test accuracy — **static alphabet/digits only**).
  - `isl-temporal-seq-v1` (`30×93` temporal landmarks, `50` INCLUDE-50 isolated words, `22.47%` test accuracy — **Experimental isolated words only**).
  - `isl-proto-encoder-v1` (`30×93 → 64-dim` cosine prototype encoder, `50` INCLUDE-50 prototypes, `39.89%` Recall@1 / `73.03%` Recall@5 — **Experimental isolated-word retrieval**).
  - `asl-temporal-seq-v1` & `asl-proto-encoder-v1` (`36` ASL Citizen words — Experimental, MSRLA Non-Commercial Research).
  - MediaPipe `hand_landmarker.task` (`7.5 MiB`) and `pose_landmarker_lite.task` (`5.5 MiB`) already bundled.
- **Continuous Sentence-Level ISL-to-English Model Status:**
  - **Unavailable (`isl-continuous-translator-v1` not yet bundled).** No paired continuous ISL-English dataset (`ISLTranslate`, `iSign`, or `ISL-CSLTR`) is currently downloaded or trained in `datasets/` or `models/`.
  - **Compute/Dependency Blocker:** `.python_pkgs` currently contains `numpy` and `huggingface_hub` only (no PyTorch or TensorFlow runtime installed for training/exporting CTC + Seq2Seq models locally), and external dataset downloads + expensive training require explicit owner approval (Step 23).

---

## 2. Step-by-Step Milestone Progress

| Stage | Scope | Status | Verification / Blocker |
|---|---|---|---|
| **Step 0** | Recover checkpoint & verify genuine vs unavailable models | **Done** | Verified `bfa9fd6` & `MODEL_REGISTRY.md` |
| **Step 1** | Fix recognition synchronization, stale `pendingCandidate`, and default alphabet leak | **Done** | Immutable `SignCandidate` (`pendingCandidateRecord`), cleared on no-sign / `stop` / `start` / `switchCamera` / `_onResultError`; verified in unit tests |
| **Steps 2–3** | Dedicated **Live ISL Conversation** mode & camera-first subtitle UI | **Done** | Full-width camera preview + `LIVE ENGLISH TRANSLATION` directly below + Settings toggles (`Show raw sign tokens`, auto-finalize, auto-speak, experimental sequence assist) |
| **Step 4** | Continuous ISL dataset & pretrained model research | **Done** | `docs/ISL_TRANSLATION_DATASET_RESEARCH.md` |
| **Steps 5–7** | `115`-dim multimodal holistic features + timestamped temporal buffer + motion/CTC segmenter | **Done** | Python + Dart parity (`<= 1e-6` across `tests/fixtures/isl_multimodal_parity.json`), pause boundary / intentional repeat / `finishUtterance` tests passing |
| **Steps 8–13** | Continuous translation engine, anti-hallucination guard, live subtitles, sentence correction, TTS, SharedContext | **Done (Architecture + Guarded Service; Model Bundling Gated)** | `TranslationSanityGuard` (confidence, negation, number preservation), `SubtitleStatus.unavailable` honest gate, transcript undo/edit/delete, TTS cooldown, `isl_translated` / `isl_user_edited` provenance, typed/voice two-way bridge |
| **Step 14** | Recorded local video translation + SRT/VTT/TXT export | **Done (Local Service & UI; Video Decoder Native Plugin Gated)** | `RecordedVideoTranslationService` + Video tab UI + cancel/retry/edit/copy SRT/VTT/TXT + unit/widget tests |
| **Steps 15–18** | Reproducible Python continuous training/evaluation pipeline & Research Lab transparency | **Done (Code/Gated)** | `train_isl_continuous.py`, `evaluate_isl_continuous.py`, `neuroSenseModelRegistry` `isl-continuous-translator-v1` entry; blocked on dataset download & PyTorch/TFLite training approval |
| **Steps 19–22** | Privacy, accessibility (`2.0x` scale), full regression tests | **Done** | `308/308` Flutter, `95/95` Python, `8/8` backend, `2/2` C++, `3/3` JS, `BUILD SUCCESSFUL` Kotlin |

## 3. Verified Blockers Requiring Explicit Approval (Steps 23–24)

1. **Dataset Download & Model Training:** External paired continuous corpora (`ISL-CSLTR`, `ISLTranslate`, `iSign`) and GPU/PyTorch/TFLite dependencies are not downloaded/installed; training `isl-continuous-translator-v1` awaits explicit owner approval.
2. **Incremental APK Build:** Current APK (`400 MiB` / `418.6 MB`) dates from baseline `bfa9fd6` and is still served on `http://192.168.1.2:8080/app-release.apk`. Rebuilding an incremental release APK with the new Live ISL Conversation + Video UI awaits owner approval.
3. **Physical-Device Validation:** Camera preview, real-time FPS, MediaPipe landmarks, TalkBack focus order, and TTS playback remain `device-unverified` until owner testing on hardware.
