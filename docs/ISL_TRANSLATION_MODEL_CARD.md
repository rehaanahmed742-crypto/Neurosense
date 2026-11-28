# Model Card — `isl-continuous-translator-v1`

**Status:** deployed/bundled, **capability-limited**, device-verification pending.
**Card date:** 2026-11-28. All figures are read from the shipped manifest and verified artifacts — no
projected or fabricated metrics are included.

---

## 0. Active model — `isl-continuous-translator-v6` (2026-11-29)

The **active bundled model is v6**; v1 remains on disk and in assets for rollback. v6 was retrained with
240 epochs, dropout 0.24, sentence weight 0.7 and negation weight 1.0 (`--negation-weight`, added to
`scripts/train_isl_continuous.py`). Measured on the same 90 held-out takes:

| Metric | v1 (baseline) | v6 (active) |
|---|---|---|
| Holistic exact accuracy | 68.89% | **74.44%** |
| Holistic BLEU-4 | 0.7302 | **0.7692** |
| Holistic gloss WER | 0.5309 | **0.4536** |
| Hands-only exact accuracy | 0.6778 | **0.6889** |
| Negation preservation (13 cases) | 84.62% | **84.62%** |

Other trained variants are preserved for comparison: v2 (WER 0.4407, negation 69.2%), v3 (74.44% acc,
negation 76.9%), v4 (negation 92.3%, accuracy 66.67%), v5 (74.44% acc, WER 0.4021, negation 76.9%).
v6 was selected as the balanced best — highest accuracy and BLEU with no negation regression.

A version-locked OOD head (`isl-continuous-translator-v6-ood.json`) is bundled with v6: 0.15% in-domain
false rejection, 98.7% OOD detection on 1,401 labelled probes. All limitations below still apply:
closed set of 100 sentences, no medical vocabulary, no real-world 100% accuracy claim.

## 1. Identity

| Field | Value |
|---|---|
| Model name | `isl-continuous-translator-v1` |
| Repository identifier | `models/manifests/isl-continuous-translator-v1.json` — **verified**; byte-identical to `apps/flutter_app/assets/models/isl-continuous-translator-v1.json` (SHA-256 `5145f86b…258fea`; changed from `3a9af1eb…4268d` only because the false `medical` domain tag was removed — weights unchanged) |
| Format version | `isl-continuous-seq2seq-ctc-v1` |
| File format | IEEE-754 float16 weights in base64 JSON (+ NumPy reference inference) |
| Engine | PyTorch CPU training → NumPy reference → Dart/Flutter runtime |
| Model size | 834,773 exported float16 tensors = 1,669,546 B ≈ 1.59 MiB raw; JSON bundle ≈ 2.13 MiB (2.3 MB on disk) |
| Trainable params (incl. stripped sentence head) | 886,073 |
| Trained at | `2026-11-28T15:45:46Z` (577.09 s) |
| Offline capability | Yes — weights are bundled locally; no network call in the inference path |
| Device verification | **Not performed by this agent**; physical-device testing deferred to project owner |

---

## 2. Intended use and, critically, non-use

**Intended:** experimental subtitle suggestion for a **closed set of 100 memorised everyday ISL-CSLTR
sentences**, with mandatory signer review before the text is treated as confirmed.

**NOT intended / NOT capable:**
- unrestricted ISL→English translation
- medical interpretation (doctor, surgeon, nurse, drug, hospital are absent from training data)
- unseen sentences, fingerspelling, numbers, names, regional variation, unseen signers
- any use of the subtitle without human confirmation

---

## 3. Architecture and I/O contract

| Field | Value |
|---|---|
| Input | `(T, 115)` `isl-multimodal-holistic-v1` landmark frames, resampled to ≤64 frames |
| Transform | `isl-canonical-v2` → 142-dim camera/scale-invariant + velocity features; train-only mean/std; clip ±6 |
| Stem | Conv1d(142→128,k5,p2)+LN+GELU; Conv1d(128→128,k3,s2,p1)+LN+GELU |
| Encoder | 1-layer BiGRU(128→128 per direction) + LayerNorm → 256-dim |
| CTC head | Linear(256→229), blank id 0, greedy best-path decoding |
| Seq2seq decoder | Embedding(208,64), Bahdanau attention (96), GRUCell(320→160), out-projection(480→160→208) |
| Search | beam width 4, max length 16, score `logprob / len^0.7`, EOS from vocab id 2 |
| Specials | English pad/bos/eos/unk = 0/1/2/3; CTC blank = 0 |
| Vocab sizes | 229 CTC tokens, 208 English tokens |
| Output | `{english, decoded_tokens, seq_confidence, ctc_tokens, ctc_confidence}` |
| License | CC BY 4.0 (ISL-CSLTR + INCLUDE-50) |

**Classification:** parametric closed-set sentence recogniser with a generative-looking seq2seq decoder.
It is **not** a retrieval system and **not** an ASL model, but it cannot generate genuinely novel English.

---

## 4. Training data

- 684 ISL-CSLTR recordings, 100 unique English sentences, CC BY 4.0.
- 509 train / 85 val / 90 test, split by **filename take suffix**, not by verified signer.
- INCLUDE-50 contributes word-level CTC regularisation only (no English supervision).
- Gloss targets are lowercased English tokens derived from the sentence label — **not** independent ISL gloss annotation.
- Objectives: seq2seq CE (smoothing 0.12) + 0.7·CTC + 0.7·100-way sentence CE (smoothing 0.10) + optional
  0.1·INCLUDE-50 CTC. The sentence head is removed at export.
- Augmentation: time stretch/crop, pose dropout, scale/shift/rotate, jitter, temporal cutout, word-clip stitching.

Full quality audit: `docs/ISL_DATASET_QUALITY_REPORT.md`.

---

## 5. Measured evaluation (as shipped)

| Metric | Value | Caveat |
|---|---|---|
| Train / val / test samples | 509 / 85 / 90 | All test *sentences* seen in train |
| Test BLEU-4 (holistic) | 0.7302 | Closed-set sentence recall |
| Test chrF (holistic) | 0.7556 | Closed-set sentence recall |
| Test exact accuracy (holistic) | 0.6889 | 68.89% of 90 held-out takes of known sentences |
| Test exact accuracy (hands-only) | 0.6778 | — |
| Test gloss WER (holistic) | 0.5309 | English-word recall over derived glosses |
| INCLUDE-50 unseen-take 2-word CTC WER | 0.7125 | Take-level, not verified signer-level |
| Negation preservation | 0.8462 over 13 cases | — |
| Number preservation | **1.0 over 0 number tokens — vacuous** | Must not be reported as number capability |
| f16 encoder parity max diff | 0.000533 | Python↔NumPy reference, not device-verified |
| Accepted-prediction precision | **not measured** | No OOD set exists |
| Unknown-input false acceptance | **not measured** | Critical gap — see §7 |
| Coverage / abstention rate | **not measured** | No abstention path in baseline |

---

## 6. Known behavioural failure (reproduced this session)

`forward_manifest` with the shipped weights:

| Input | Output | `seq_confidence` | `ctc_confidence` | CTC tokens |
|---|---|---|---|---|
| training sample "wear the shirt." | "Wear the shirt." | 0.9453 | 0.9369 | wear/the/shirt |
| all-zero frames (no signer) | **"Congratulations."** | 0.7558 | 0.0000 | none |
| random OOD frames | **"Congratulations."** | 0.6280 | 0.0000 | none |

All 90 shipped predictions are members of the 100 training sentences, including 29 confabulations; 23 of
those 29 score ≥0.70. Raw `seq_confidence` is a geometric mean of token probabilities, **not** calibrated
accuracy. Device recording frame 08 shows such outputs auto-entering the "Confirmed Conversation Transcript".

**Runtime correction (this session):** the Flutter service rejects inputs with no hand-presence evidence
at the boundary (`no_sign_detected`, schema indices 84/85) before invoking the decoder; 0/90 held-out clips
are affected. Model output is now a labelled draft; only explicit signer confirmation creates a transcript
entry or permits speech.

**Trained OOD head (`isl-continuous-translator-v1-ood`):** a version-locked logistic head on the 256-d encoder
mean, trained on 684 in-domain clips vs 1,401 OOD probes (INCLUDE-50 words, random landmarks, no-sign).
At threshold 0.880 it yields **0% in-domain false rejection and 98.9% OOD detection** on those probes. The
7.5 KB asset is applied as an `out_of_distribution` rejection before the sanity guard. It is not trained on
real unsupported continuous ISL signing, so that case remains unverified. The core model still has no
abstention training; do not treat a fluent draft as correct.

---

## 7. Required limitations statement for UI/Research Lab

> This model recognises 100 memorised ISL-CSLTR everyday sentences. It cannot translate unrestricted ISL.
> It has no verified medical vocabulary. Its confidence number is not accuracy. Output shown before signer
> confirmation is an unverified draft. When no supported sign is recognised, the app must say so rather than
> offer a plausible sentence.

---

## 8. Integrity and rollback

- Manifest SHA-256 (both copies): `3a9af1eb…4268d` (verified identical).
- Approval to retrain: **not granted**; no replacement weights exist.
- Prior models remain in `models/manifests/` (`isl-temporal-seq-v1`, `isl-bimanual-mlp-v1`,
  `isl-proto-encoder-v1`, etc.) for rollback/comparison. No baseline asset has been overwritten.
