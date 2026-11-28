# ISL Dataset Quality Report — Continuous Translator

**Audited:** 2026-11-28 · **Scope:** every dataset used by `isl-continuous-translator-v1`.
**Verdict:** the training corpus supports **closed-set recall of 100 everyday ISL-CSLTR sentences**. It does
**not** support open-vocabulary translation, medical interpretation, or signer-independent generalisation claims.

---

## 1. Inventory

| Dataset | Role | Records | License | Evidence |
|---|---|---|---|---|
| ISL-CSLTR (processed landmark features) | Only English-supervised source for seq2seq decoder + CTC head | 684 | CC BY 4.0 **asserted** in docs/manifest; no local LICENSE/attribution/provenance file or source URL+checksum was found — licence chain is unverified | `datasets/processed/isl_continuous_sentences.jsonl`; `datasets/raw/isl_csltr_features/` (687 `.npy` files + `dataset_metadata.csv`, 688 data rows) |
| INCLUDE-50 | CTC stream regularisation only — synthetic stitched 2–3 word clips; **no English text targets** | not counted in 684 | CC BY 4.0 | `datasets/processed/isl_include50_temporal.jsonl`; `train_isl_continuous.py:422-441` |
| ISL alphabet bimanual, HaGRID, ESC-50, ASL Citizen, WLASL, proto encoders | **Not used** by this model (other models in registry) | — | various | `docs/MODEL_REGISTRY.md` |

Source pipeline: `scripts/prepare_isl_csltr.py` reads MediaPipe landmark arrays plus a two-column CSV
(`filename,sentence`) and writes the processed JSONL. There is **no signer field, no gloss annotation file,
no demographic metadata and no independent English reference translation** in the raw source.

---

## 2. Quantitative audit (computed directly from the 684 processed records)

| Property | Measured value |
|---|---|
| Records | 684 |
| Unique English labels | **100** |
| Per-sentence record count | min 1, median 7, max 9 |
| Splits | train 509 / val 85 / test 90 |
| Pseudo-signer buckets (`take_*`) | 10: `take_bare` 171, `take_(2)` 150, `take_(3)` 90, `take_(4)` 85, `take_(5)` 69, `take_mvi` 47, `take_(6)` 23, `take_(7)` 21, `take_(1)` 18, `take_(8)` 10 |
| Frame count per recording | 21–64 (all ≤ 64) |
| Timestamps | present and length-matched in 684/684 records |
| Duplicate *sentences* across splits | **all of them** — every val and test sentence also appears in train |
| Corrupted / missing annotations | none detected in processed JSONL |
| Region/variation metadata | absent |
| Real signer identity | **unavailable** |

---

## 3. Critical quality defects

1. **No sentence-level hold-out.** Splitting is by filename take suffix (`take_(3)`→test, `take_(4)`→val,
   rest→train) at `prepare_isl_csltr.py:242-248`. `signer_id` is set to that same bucket, so
   `verify_signer_independent_splits` only checks the buckets are disjoint — tautological. All 85 val and
   all 89 distinct test sentences are seen during training. Reported BLEU-4 0.7302 / exact-acc 0.6889 are
   **sentence recall on a memorised closed set**, not translation of unseen language.
2. **"Glosses" are not linguistic annotations.** `normalize_sentence_to_english` lowercases the English
   sentence and assigns those tokens as glosses (`prepare_isl_csltr.py:71-113`). The CTC stream therefore
   supervises English word order, not verified ISL gloss or sign structure. `gloss_wer=0.5309` is English
   word recall, not sign-recognition WER.
3. **Class imbalance.** 1–9 recordings per sentence; rare sentences have little support while common ones
   have 9×. No reweighting is applied to the seq2seq loss.
4. **No negative/OOD data.** No no-sign clips, unknown signs, wrong-sign examples, partial signing, or
   non-ISL input. The model has never been trained to abstain.
5. **Medical vocabulary is declared but absent.** Zero occurrences of `doctor`, `surgeon`, `nurse`, `drug`,
   `hospital`, `patient`, `pain`, `sick`, `health` in any label or vocabulary entry. `medicine` appears only
   inside the canned label `you need medicine, take this one.` (7 records); `fever` only inside
   `i am suffering from fever.` (7 records). Tokens in `en_vocab` are **not** evidence of sign coverage.
6. **No annotation-quality review artifact.** No inter-annotator agreement, no correction log, no qualified
   ISL expert sign-off exists in the repository.
7. **No duplicate-video or near-duplicate detection** beyond the take-bucket grouping; near-identical takes
   of the same sentence exist across train/test.

---

## 4. Coverage statement (honest)

**Supported (memorised) domains:** 100 everyday conversational ISL-CSLTR sentences, listed in
`datasets/processed/isl_continuous_sentences.jsonl`. Examples: "Are you free today?", "Bring water for me.",
"Can I help you?", "Help me.", "Thank you so much.", "Tell me the truth."

**Not supported:** doctor, surgeon, nurse, drug, hospital, appointment, family, tomorrow, numbers,
fingerspelling, arbitrary novel sentences, any signer outside the take distribution, any regional variation
not present in the corpus, and any genuine medical interpretation.

---

## 5. Candidate replacement datasets (research only — no downloads performed)

Documented in `docs/ISL_TRANSLATION_DATASET_RESEARCH.md` and `docs/ISL_DATASET_RESEARCH.md`:

| Resource | Status | Suitability |
|---|---|---|
| ISL-CSLTR | Available locally (this corpus) | Sentence-level, but only 100 sentences and derived glosses |
| INCLUDE | INCLUDE-50 subset locally (50 words) | Isolated signs / word-level, not sentence translation |
| ISLTranslate | HTTP 401 gated — **not available** | Sentence-level ISL→English, larger vocabulary; needs credentials |
| iSign / large dictionary | ~169 GiB gated — **not available** | Dictionary, not continuous translation |
| CISLR / other continuous ISL | research literature only | Needs licence + annotation verification before use |

No ASL dataset (e.g. ASL Citizen, WLASL) may be substituted for ISL. Storage available is 6–12 GB, so any
large download or retraining **requires explicit approval** and is currently blocked.

**Access check performed 2026-11-28 after owner approval:** HuggingFace metadata for
`Exploration-Lab/iSign` is reachable (gated `auto`, no local token present), but its pose archives are
`~48.3 GB × 3 + 25.3 GB` ≈ **170 GB** — far beyond the 12 GB USB / 6.1 GB home headroom.
`Exploration-Lab/ISLTranslate` returns **HTTP 401** without credentials. Therefore neither dataset can be
downloaded, and no open-vocabulary or medical ISL training is possible in this environment. This is a hard
blocker on data volume and credentials, not on implementation. Local ISL-CSLTR retraining remains possible
but cannot remove the 100-sentence closed-set ceiling.

---

## 6. Required remediation (blocked on approval/data)

- Obtain real signer identities and group-split by signer; hold out whole sentences and whole signers.
- Acquire verified gloss annotations from qualified ISL annotators; keep English references separate.
- Add OOD/no-sign/partial-sign negatives and train an explicit abstention path.
- Add medical data only with qualified clinical + ISL specialist validation; never infer sign meaning from
  an English word.
- Publish annotation provenance, licence text, and inter-annotator agreement with the benchmark.
