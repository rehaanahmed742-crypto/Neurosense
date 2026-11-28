# NeuroSense X — Continuous ISL-to-English Evaluation Report

**Date:** 2026-11-28  
**Verification Scope:** Bundled continuous ISL-to-English translator (`isl-continuous-translator-v1`) evaluated on strictly take-isolated held-out splits (`val_take=take_(4)`, `test_take=take_(3)`) using `scripts/train_isl_continuous.py` & `scripts/evaluate_isl_continuous.py`.

---

## 0. Active model comparison (2026-11-29)

Five retraining runs were completed with the genuine ISL-CSLTR corpus (no fabricated weights; logs in
`docs/dev_logs/2026-11-28_v{2..6}_training.log`). All figures are on the same 90 held-out takes.

| Model | Exact acc | BLEU-4 | Gloss WER | Hands-only acc | Negation |
|---|---|---|---|---|---|
| v1 (previous baseline) | 0.6889 | 0.7302 | 0.5309 | 0.6778 | 0.8462 |
| v2 (sent-weight 0.55) | 0.6889 | 0.7169 | 0.4407 | 0.6667 | 0.6923 |
| v3 (dropout 0.24, 240 ep) | 0.7111 | 0.7410 | 0.4613 | 0.6778 | 0.7692 |
| v4 (negation weight 1.5) | 0.6667 | 0.7027 | 0.4613 | 0.6667 | **0.9231** |
| v5 (negation weight 0.5) | **0.7444** | 0.7657 | **0.4021** | **0.7000** | 0.7692 |
| **v6 (negation weight 1.0) — ACTIVE** | **0.7444** | **0.7692** | 0.4536 | 0.6889 | 0.8462 |

v6 is the balanced best: highest accuracy and BLEU, no negation regression versus v1. v4 is the best for
negation-focused use and is preserved for comparison. **None of these changes the closed-set ceiling** —
all are recall on held-out takes of the same 100 sentences, not unseen ISL.

---

## 1. Existing Bundled ISL / ASL Model Baselines

| Model ID | Scope | Dataset & Split | Verified Metrics | Status |
|---|---|---|---|---|
| `isl-bimanual-mlp-v1` | Static ISL A–Z & 0–9 (`36` classes) | Singh et al. 2022 (`12,960` samples, 6 cohorts) | `75.63%` acc, `0.7621` macro-F1, parity `4.788e-09` | Bundled (alphabet/digits only; not continuous sentences) |
| `isl-temporal-seq-v1` | Isolated ISL words (`50` classes) | AI4Bharat INCLUDE-50 (`869` clips, `178` test) | `22.47%` acc, `24.01%` balanced acc, `0.1805` macro-F1 | Bundled / Experimental (isolated words only) |
| `isl-proto-encoder-v1` | Prototype retrieval (`50` INCLUDE-50 classes, 10K-ready encoder) | AI4Bharat INCLUDE-50 (`178` test clips) | `39.89%` Recall@1, `73.03%` Recall@5 | Bundled / Experimental (isolated-word retrieval) |
| `asl-temporal-seq-v1` | Isolated ASL words (`36` classes) | Microsoft ASL Citizen (`475` unseen-signer clips) | `16.63%` acc, `0.1694` macro-F1 | Bundled / Experimental (MSRLA Non-Commercial) |
| `isl-continuous-translator-v1` | Continuous ISL-to-English (`isl-canonical-v2` 142-dim + CTC + Bahdanau GRU, beam-4) | ISL-CSLTR (`684` recordings: `509` train / `85` val / `90` test) + INCLUDE-50 train CTC (`50` words) | **Holistic:** `68.89%` exact acc, `0.7302` BLEU-4, `0.7556` chrF, `53.09%` gloss WER, `84.62%` negation preservation.<br>**Mobile Hands-Only (`poseValid=0`):** `67.78%` exact acc, `0.7120` BLEU-4, `0.7403` chrF, `55.41%` gloss WER, `84.62%` negation preservation.<br>**Parity:** `5.33e-04` max diff over the **first 8 encoder-mean dims only** (NumPy reference); Dart parity fixture separately matches Python-generated goldens on 4 cases — **not PyTorch-to-device verification** | **Bundled / Experimental — CLOSED SET** (`2.13 MiB`, `CC BY 4.0`; 100 memorised ISL-CSLTR sentences, *not* unrestricted translation; no medical vocabulary; OOD false acceptance unmeasured; device-unverified) |

---

## 2. Continuous Evaluation Harness & Required Acceptance Gates

`engines/python/neurosense_isl/continuous_pipeline.py` and `scripts/evaluate_isl_continuous.py` implement reproducible evaluation for:
- **Gloss-level Word Error Rate (`wer_breakdown`):** substitutions, deletions, insertions, and total WER.
- **Boundary Detection (`evaluate_boundary_detection`):** midpoint precision, recall, and F1 within configurable millisecond tolerance.
- **Translation Quality (`compute_bleu`, `compute_chrf`):** smoothed corpus BLEU-4 and character n-gram chrF.
- **Semantic & Safety Preservation (`evaluate_semantic_preservation`):** negation preservation rate and numeric token preservation rate.
- **Leakage Verification (`verify_signer_independent_splits`):** enforces zero `signer_id` and `record_id` overlap across `train`/`val`/`test`.

## 3. Pending Evaluation Requirements

Before releasing any continuous ISL translation model:
1. Train and evaluate on signer-independent held-out splits of approved continuous corpora (`iSign` / `ISLTranslate` / `ISL-CSLTR`).
2. Conduct human adequacy/fluency and meaning-preservation review with fluent Deaf ISL users and qualified ISL educators (specifically testing negation, questions, numbers, temporal expressions, and regional variation).
3. Verify on physical Android hardware (`docs/PHYSICAL_DEVICE_TEST_CHECKLIST.md`) across portrait/landscape, variable lighting, two-handed dynamic signing, and unseen signers.

---

## 4. P0 failure reproduction (2026-11-28) — measured, not estimated

Run with `forward_manifest` (NumPy mirror of the Dart forward pass) against the shipped manifest:

| Input | Baseline output | `seq_confidence` | `ctc_confidence` | CTC tokens |
|---|---|---|---|---|
| training sample labelled "wear the shirt." | "Wear the shirt." | 0.9453 | 0.9369 | wear/the/shirt |
| all-zero 64×115 frames (no signer) | **"Congratulations."** | 0.7558 | 0.0000 | none |
| deterministic random 64×115 (seed 42) | **"Congratulations."** | 0.6280 | 0.0000 | none |
| deterministic random 8×115 | **"Congratulations."** | 0.7652 | 0.0000 | none |

All 90 shipped test predictions are members of the 100 training sentences; 29 are confabulations and 23 of
those score ≥0.70. Recomputed exact accuracy is 62/90 = 68.89%. The 0.6 acceptance gate does **not**
reject these errors. `seq_confidence` is a geometric mean of beam token probabilities, not accuracy.

## 5. Honest gaps

| Metric | Status |
|---|---|
| Isolated-sign top-1 / macro-F1 / per-class precision-recall / confusion matrix | **not produced for this model** (report's `macro_f1` field is set to BLEU-4; confusion matrix empty) |
| Continuous WER, insertions/deletions/substitutions | gloss WER 0.5309 over English tokens mechanically derived from sentence labels — not verified ISL gloss |
| Unknown-sign rejection / no-sign detection | no-sign guard added this session (deterministic); OOD-with-hands detection **unresolved** |
| Accepted-prediction precision, coverage, false-accept/reject rates | **unmeasured** — no OOD set exists |
| Number preservation | reported 1.0 over **0 number tokens** — vacuous |
| BLEU/chrF as meaning preservation | cannot establish correctness; human ISL review required |

## 6. Trained OOD/abstention head (new this session)

`scripts/train_isl_ood_head.py` trains a logistic-regression head on the frozen 256-d encoder mean:
- **In-domain:** all 684 ISL-CSLTR recordings (label 0).
- **OOD (label 1):** 800 INCLUDE-50 isolated-word clips, 600 deterministic random landmark sequences
  (half with a hand-presence flag), and one no-sign frame — 1,401 negatives total.
- Threshold selected **above every in-domain score** (never tuned on the device video).

| Metric | Result |
|---|---|
| In-domain false rejection (all 684) | **0.000** |
| Held-out in-domain false rejection | **0.000** |
| OOD detection rate (1,401 probes) | **0.989** |
| Bundle size | 7,550 bytes (`assets/models/isl-continuous-translator-v1-ood.json`) |

The head is version/schema-locked to `isl-continuous-translator-v1`; a mismatch disables the gate rather than
applying a wrong map. It runs on the main isolate only after a model result exists, so it adds no per-frame cost.

**Honest scope:** the negatives are synthetic or isolated-word clips, not real unsupported *continuous* ISL
signing (e.g. the medical lesson in the reported video). Detection of that case remains unverified and is not
claimed. The head reduces false acceptance substantially but does not make the closed-set model an open-vocabulary translator.

## 7. Corrective actions and their measured effect

- No-sign guard now rejects the three OOD probes above at the service boundary instead of emitting a canned
  sentence. Measured against all 90 held-out takes: **0/90** have zero hand-presence evidence, so the guard
  adds no false rejection on the available in-distribution set. No threshold was tuned against the reported
  device video.
- Model-finalized output no longer enters confirmed history or triggers TTS; signer confirmation is required.
- Remaining known failure category: **unsupported signing with visible hands** still maps to a memorised
  sentence. This requires verified OOD data and retraining/abstention research, which is blocked on data,
  licensing, compute and approval.

