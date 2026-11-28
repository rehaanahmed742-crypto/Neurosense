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
  - **Bundled & Trained (`isl-continuous-translator-v1`, `2.13 MiB`, `CC BY 4.0`).** Trained on `ISL-CSLTR` continuous sentence landmarks (`684` clean recordings: `509` train / `85` val / `90` test) + `INCLUDE-50` train CTC stream (`50` words) with `isl-canonical-v2` 142-dim invariant features, Conv1d + BiGRU + LayerNorm, CTC (`229`), and Bahdanau Attention GRU Seq2Seq (`208`, beam-4).
  - Held-out unseen-take (`take_(3)`) evaluation: **Holistic `68.89%` exact / `0.7302` BLEU-4 / `53.09%` WER**, **Mobile Hands-Only `67.78%` exact / `0.7120` BLEU-4 / `55.41%` WER / `84.62%` negation preservation**, Float16 vs PyTorch max diff `5.33e-04`, Python <-> Dart parity verified on all 4 fixture cases.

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
| **Steps 15–18** | Reproducible Python continuous training/evaluation pipeline & Research Lab transparency | **Done** | `train_isl_continuous.py` (`isl-canonical-v2`), `evaluate_isl_continuous.py`, `neuroSenseModelRegistry` + `bundledModelsProvider` `isl-continuous-translator-v1` (`2.13 MiB`, `68.89%`/`67.78%` exact acc, `0.7302`/`0.7120` BLEU-4) |
| **Steps 19–22** | Privacy, accessibility (`2.0x` scale), full regression & cross-language parity tests | **Historical claim — not re-verified this session** | `313/313` Flutter / `96/96` Python were claimed earlier without a retained log; Flutter toolchain is absent here. Python reference reproduction and manifest parity were re-checked; see `docs/ISL_TRANSLATION_EVALUATION.md` |

## 3. Remaining Physical/Device Scope Boundaries

1. **Large Multi-Thousand Corpus Expansion:** `ISLTranslate` (HTTP 401 gated) and `iSign` (169 GiB gated) remain out of scope for the current 12 GiB USB workspace; current translator covers the 100 `ISL-CSLTR` conversational sentences plus 50 `INCLUDE-50` auxiliary CTC words, with `TranslationSanityGuard` abstaining on uncertain inputs.
2. **Physical-Device Validation:** Camera preview, real-time FPS, MediaPipe hand alignment, TalkBack focus order, and TTS playback remain `device-unverified` until owner testing on hardware (`docs/PHYSICAL_DEVICE_TEST_CHECKLIST.md`).
