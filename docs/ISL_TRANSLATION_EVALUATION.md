# NeuroSense X — Continuous ISL-to-English Evaluation Report

**Date:** 2026-11-28  
**Verification Scope:** Existing bundled isolated/alphabet models + reproducible continuous evaluation harness (`scripts/evaluate_isl_continuous.py`). **No continuous sentence-level ISL-to-English weights are bundled or evaluated yet.**

---

## 1. Existing Bundled ISL / ASL Model Baselines

| Model ID | Scope | Dataset & Split | Verified Metrics | Status |
|---|---|---|---|---|
| `isl-bimanual-mlp-v1` | Static ISL A–Z & 0–9 (`36` classes) | Singh et al. 2022 (`12,960` samples, 6 cohorts) | `75.63%` acc, `0.7621` macro-F1, parity `4.788e-09` | Bundled (alphabet/digits only; not continuous sentences) |
| `isl-temporal-seq-v1` | Isolated ISL words (`50` classes) | AI4Bharat INCLUDE-50 (`869` clips, `178` test) | `22.47%` acc, `24.01%` balanced acc, `0.1805` macro-F1 | Bundled / Experimental (isolated words only) |
| `isl-proto-encoder-v1` | Prototype retrieval (`50` INCLUDE-50 classes, 10K-ready encoder) | AI4Bharat INCLUDE-50 (`178` test clips) | `39.89%` Recall@1, `73.03%` Recall@5 | Bundled / Experimental (isolated-word retrieval) |
| `asl-temporal-seq-v1` | Isolated ASL words (`36` classes) | Microsoft ASL Citizen (`475` unseen-signer clips) | `16.63%` acc, `0.1694` macro-F1 | Bundled / Experimental (MSRLA Non-Commercial) |
| `isl-continuous-translator-v1` | Continuous ISL-to-English sentence translation | Pending approval (`iSign` / `ISLTranslate` / `ISL-CSLTR`) | **Not evaluated (model unavailable)** | **Unavailable — awaiting dataset & training approval** |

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
