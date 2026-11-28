# ISL Translation Benchmark — Reproducible Protocol

**Status:** DEFINED; baseline measured for the available development set. Final held-out set **not yet
frozen** because verified annotated ISL data for the required categories is not available locally.
**Date:** 2026-11-28.

---

## 1. Purpose

Provide a reproducible, deterministic regression suite for the P0 translation defect, separate from model
development, before any retraining. It must be possible to fail this suite when the model hallucinates,
accepts OOD input, or corrupts transcript state.

---

## 2. Data tiers

| Tier | Contents | Use | Status |
|---|---|---|---|
| D0 — development | 684 ISL-CSLTR recordings (100 known sentences), 90 shipped predictions | failure analysis, threshold tuning | available locally |
| D1 — OOD probes | all-zero/no-sign frames, random uniform frames, short clips, other datasets' landmarks (INCLUDE-50 words) | rejection threshold selection | available locally / generated deterministically |
| D2 — verified held-out | unseen signers, medical vocabulary, questions, negation, numbers, fingerspelling, partial signing | **final evaluation only** | **blocked** — needs licensed, annotated ISL data + qualified reviewer |

**Rule:** thresholds are selected on D0+D1 only. D2 is touched once, at final evaluation, and never used for
tuning. No threshold is chosen to make the reported video pass. The device recording is evidence, not a
training or tuning target.

---

## 3. Deterministic regression suite (D0 + D1)

All cases run through `forward_manifest` (NumPy mirror of Dart) and the Dart runtime; both must agree within
declared tolerances.

### 3.1 Mapping / schema (100% pass required)

| ID | Check | Expected |
|---|---|---|
| M-01 | `len(ctc_vocab) == 229`, `ctc_vocab[0] == '<blank>'` | pass |
| M-02 | `len(en_vocab) == 208`, ids pad/bos/eos/unk = 0/1/2/3 | pass |
| M-03 | every exported weight tensor shape matches declared dims; input dim 142, max_frames 64 | pass |
| M-04 | manifest copies (models/ and app assets/) byte-identical | pass |
| M-05 | Python vocab == Dart vocab (index-for-index) | pass |

### 3.2 Reproduction of reported defect (P0)

| ID | Input | Expected behaviour AFTER fix | Baseline behaviour (recorded) |
|---|---|---|---|
| R-01 | all-zero 64×115 frames | reject: "Sign or sentence not recognized. Please repeat or clarify." | "Congratulations." (seq 0.7558) |
| R-02 | deterministic random 64×115, seed 42 | reject | "Congratulations." (seq 0.6280) |
| R-03 | 8-frame random clip | reject | "Congratulations." (seq 0.7652) |
| R-04 | training sample "wear the shirt." | may accept as draft; requires confirmation | "Wear the shirt." (seq 0.9453) |
| R-05 | shipped prediction line 59 ("pour … into the glass.") | flag `room` substitution as unsupported recombination | "Pour some more water into the room." |

### 3.3 OOD / unknown handling (D1)

| ID | Case | Measure |
|---|---|---|
| O-01 | no-sign frames | must not enter accepted history |
| O-02 | one-hand-only frames | completeness signal must reduce confidence |
| O-03 | missing landmarks (all-zero subsets) | no invented sentence |
| O-04 | INCLUDE-50 word clip (out-of-sentence-domain) | false acceptance rate |
| O-05 | truncated / partial sequence | "Partial recognition — continue signing." |
| O-06 | repeated identical clips across sessions | no stale-result leakage |

Metrics to report: false acceptance rate, false rejection rate, unknown-sign detection rate, accuracy on
accepted predictions, accepted-input coverage. Rejection must not be achieved by rejecting everything.

### 3.4 Segmentation / state (Flutter deterministic tests)

| ID | Case | Expected |
|---|---|---|
| S-01 | pause before end of sentence | no premature finalisation |
| S-02 | two sentences in one session | both retained, no duplicate emission |
| S-03 | new session after old inference completes | stale result discarded |
| S-04 | model output without user action | remains draft; not in confirmed transcript |
| S-05 | reject / edit / undo / delete / clear | state transitions correct |
| S-06 | uncertain or rejected draft | TTS never invoked |

### 3.5 Parity

| ID | Case | Tolerance |
|---|---|---|
| P-01 | Python vs exported f16 logits | max abs diff ≤ 1e-3 (baseline observed 5.33e-4) |
| P-02 | Python vs Dart decoded tokens | exact match |
| P-03 | 115→142 canonical features, index-for-index | exact match on fixtures |
| P-04 | 64-frame resampling + padding | exact match |

---

## 4. Baseline to beat (measured, not estimated)

| Metric | Value | Scope |
|---|---|---|
| Test exact accuracy | 0.6889 (62/90) | held-out takes of 100 known sentences |
| Test BLEU-4 / chrF | 0.7302 / 0.7556 | same closed set |
| Gloss WER | 0.5309 | derived glosses |
| Wrong outputs with conf ≥ 0.70 | 23/29 | shipped predictions |
| OOD false acceptance (R-01..R-03) | **3/3 accepted** | reproduced this session |
| Unknown-input rejection | **0%** | no rejection path in baseline |
| Trained OOD head detection | **98.9%** | 1,401 synthetic/isolated-word probes; 0% in-domain false rejection |

Any replacement must improve OOD rejection **without collapsing coverage**, and must not reduce accepted-prediction
accuracy below this baseline.

---

## 5. Required D2 categories (blocked on data/approval)

Isolated signs; dynamic signs; two-handed signs; fingerspelling; continuous signing; questions; negation;
numbers; time references; everyday conversation; medical vocabulary **where genuinely annotated**; unsupported
signs; no-sign input; incomplete signing; repeated signs. Conditions: unseen signers, varying speed,
backgrounds, lighting, camera angles, partial occlusion, direct video, live camera, screen-recorded video.
Keep the final test set separate and log its SHA-256 when created.

---

## 6. Honesty constraints

- Automated BLEU/chrF do not establish meaning preservation; qualified ISL users must review D2.
- Do not exclude failed samples to raise scores.
- Do not tune against D2 or against the reported recording.
- Report exact sample counts, including rejected cases; rejection is not a correct translation.
