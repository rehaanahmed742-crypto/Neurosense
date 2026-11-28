# ISL Translation — Critical Audit (P0)

**Status:** ACTIVE INVESTIGATION — root cause confirmed at the data/model boundary; code-path confirmation in progress.
**Date:** 2026-11-28
**Model under audit:** `isl-continuous-translator-v1` (repository identifier **verified** — see §2)
**Evidence standard:** every conclusion below cites an inspected artifact. Prior completion claims are not trusted.

---

## 1. Executive finding

The deployed "continuous ISL→English translator" is **not an unrestricted language translator**. It is a
sequence-to-sequence + CTC model trained exclusively on **100 fixed ISL-CSLTR sentence labels** (684 recordings).
Given input outside that closed set — e.g. the medical vocabulary (doctor, surgeon, medicine, drug) shown in the
reported device recording — the decoder must still emit something, so it emits one of the 100 memorised sentences.
That is the direct mechanism behind the reported unrelated English output.

This document records the verified evidence. It does **not** claim that unrestricted ISL translation is solved,
and it does **not** claim any real-world accuracy percentage.

---

## 2. Step 0 — recovered repository state

| Item | Verified value | Evidence |
|---|---|---|
| Path | `/run/media/irfan/0ADF-7DAE/neurosense-x` | filesystem inspection |
| Branch | `main` | `git branch --show-current` |
| HEAD | `9f2db760f98bb6c7508bb594c957380c246c61b4` | `git rev-parse HEAD` |
| Latest commit | `9f2db76 Implement GestureMind Live ISL Conversation, candidate sync, and continuous pipeline architecture` | `git log` |
| Working tree | **15 modified + 7 untracked files** (≈2,716 insertions). Includes an in-progress rewrite of `continuous_translation_service.dart`, controller, segmenter, screen, training script and tests. | `git status --porcelain`, `git diff --stat` |
| Model identifier | `isl-continuous-translator-v1` appears in `models/manifests/isl-continuous-translator-v1.json`, `apps/flutter_app/assets/models/isl-continuous-translator-v1.json`, `apps/flutter_app/assets/reports/isl-continuous-translator-v1.json`, and on-device in the recording (frame 9). **Verified actual repository identifier.** | filesystem + video frame |
| Free storage | USB 12 GB, `/home` 6.1 GB, `/` 6.2 GB | `df -h` |

**Preservation rule:** the uncommitted changes are treated as user work. Nothing in this audit deletes,
overwrites or resets them. No `flutter clean`, no cache deletion, no dataset/model deletion, no history rewrite.

---

## 3. Step 1 — the reported failures, traced

### 3.1 Device recording evidence

Source: `/storage/Downloads/WhatsApp Video 2026-11-28 at 9.50.28 PM.mp4`
(h264, 720×1608, 60000/1001 fps, 113.0 s, 27.2 MB). Frames sampled at 12 s intervals into
`/tmp/opencode/isl_video_frames/frame_01..09.jpg`.

| Frame | Time in video | On-screen source content | App output / state |
|---|---|---|---|
| 01 | 0 s | setup | (console/list view) |
| 02 | 18 s | keyboard/desk, no signer | `Listening for Signs` + hint text — correct no-sign state |
| 03 | 30 s | YouTube lesson "Hospital Terms in Indian Sign Language", card **Surgeon**, signer signing | **"Wear the shirt."** (Live Draft) |
| 04 | 42 s | same lesson, card **Doctor** | **"Help me."** (Live Draft) |
| 05 | 54 s | card **Doctor** | **"The room"** (Live Draft, partial) |
| 06 | 66 s | cards **Surgeon/Doctor** | **"He is on the way."** (Live Draft) |
| 07 | 78 s | card **Doctor**, ear/eye diagrams | **"Tell me the truth."** (status `Finalized`) |
| 08 | 90 s | (transcript scrolled) | **Confirmed Conversation Transcript** contains auto-badged entries: "We are all with you.", "Congratulations.", "Pour some more water into the room." |
| 09 | 102 s | cards **Drug**, **Medicine** | status `Uncertain`, model badge `Live ISL · isl-continuous-translator-v1` |

### 3.2 Exact trace of the six reported sentences

`datasets/processed/isl_continuous_sentences.jsonl` contains **684 rows and exactly 100 unique English labels**.

| Reported output | Found verbatim in training labels? | Training label |
|---|---|---|
| "Wear the shirt." | YES | `wear the shirt.` |
| "We are all with you." | YES | `we are all with you.` |
| "You are welcome." | YES | `you are welcome.` |
| "Congratulations." | YES | `congratulations.` |
| "Tell me the truth." | YES | `tell me the truth.` |
| "Pour some more water into the room." | **near-miss** | `pour some more water into the glass.` — decoder substituted `room` (a token present in other labels, e.g. `he is going into the room.`) for `glass` |

Evidence: exact-string and case-insensitive matching over all 684 rows; `en_vocab` in the manifest contains
`Wear`, `shirt`, `We`, `welcome`, `Congratulations`, `Tell`, `truth`, `Pour`, `room`, `into`, `the`, and
**no** `doctor`, `surgeon`, `nurse`, `drug`, or `hospital` tokens.

### 3.3 Confirmed root causes (data/model boundary)

1. **Closed-set output space.** The decoder can only emit token sequences drawn from a 208-token English
   vocabulary trained on 100 sentences. There is no open-vocabulary path and no verified gloss→word lexicon
   for medical terms. Every inference is therefore a choice among memorised sentences.
2. **No linguistic grounding for the source video.** The source lesson teaches isolated medical signs
   (doctor/surgeon/medicine/drug). The training data contains neither those signs nor those meanings.
   The word `medicine` occurs only inside the canned label `you need medicine, take this one.` —
   that is a token coincidence, **not** evidence that the sign "medicine" is understood.
3. **Forced output under OOD input.** Because the decoder is unconditional at inference (no rejection gate
   verified yet in the deployed model path), unsupported input still yields a fluent, plausible, wrong sentence.
4. **Unsafe transcript workflow (video evidence).** Frame 8 shows wrong translations stored in
   "Confirmed Conversation Transcript" with an automatic badge. A model-finalized translation was treated as
   user-confirmed. This is a P0 UX/data-integrity defect independent of model accuracy.

### 3.4 Confirmed mechanism in code (Python side)

- The exported model is genuine seq2seq+CTC weights, **not** a lookup table and **not** an ASL model. There is no
  nearest-neighbour retrieval index and no hardcoded English string in the inference path.
  (`continuous_model.py:504-647`)
- Training adds a **100-way cosine sentence-classification head** (`Linear(512→100)`, CE weight 0.7,
  label smoothing 0.10) that is stripped before export. It shapes the encoder to discriminate the 100
  memorised sentences. (`continuous_model.py:299-301,339-357,419-424`; `train_isl_continuous.py:351,418-420`)
- The decoder is beam search (width 4, max length 16, length penalty `len^0.7`) with **no top-k filtering,
  no constrained/OOD decoding, no coverage penalty and no abstention path**. The best length-normalised
  beam always wins. (`continuous_model.py:585-634`)
- `seq_confidence = exp(best_score / (len(tokens)+1))` is a geometric mean of token probabilities —
  **not calibrated uncertainty**. In the shipped 90-prediction file, 23 of 29 wrong translations still score
  ≥ 0.70, and the mean is 0.875 for correct vs 0.762 for wrong. A 0.6 acceptance gate therefore admits
  most confabulations. (`continuous_model.py:629-636`; predictions file)
- The "signer-independent" split is assigned by **filename take suffix**, not by real signer identity.
  All 85 val and all 89 distinct test sentences were already seen in training; no sentence is held out.
  (`prepare_isl_csltr.py:116-124,242-252`; `continuous_pipeline.py:351-378`)
- Evaluation never measures OOD input, hallucination, false acceptance or abstention. Number preservation is
  reported as 1.0 over **0 number tokens** (vacuous), and `macro_f1` is set to BLEU-4 with an empty confusion
  matrix. (`train_isl_continuous.py:207-262,608-610`; manifest `metrics`)
- Medical `supported_domains` was hardcoded in the export path (`continuous_model.py:453`) despite zero
  occurrences of doctor/surgeon/nurse/drug/hospital in labels or vocabulary. **Corrected this session**:
  now `["everyday", "communication"]` in both manifest copies and the exporter; manifest SHA changed from
  `3a9af1eb…4268d` to `5145f86b…258fea` (metadata only — weights byte-identical).
- Label mapping itself is **consistent**: Python vocab ordering, both manifest copies and Dart match exactly
  (229 CTC entries with `blank=0`; 208 English entries with pad/bos/eos/unk = 0/1/2/3). This is not an
  index-alignment defect.

### 3.5 Deterministic reproduction (this session)

Using `forward_manifest` (the exact NumPy mirror of the Dart runtime) against the shipped manifest:

```
train sample labelled 'wear the shirt.' -> 'Wear the shirt.'      seq=0.9453 ctc=0.9369  ctc_tokens=[wear,the,shirt]
all-zero 64 frames (no signer present)   -> 'Congratulations.'    seq=0.7558 ctc=0.0000  ctc_tokens=[]
random uniform OOD (64 frames)           -> 'Congratulations.'    seq=0.6280 ctc=0.0000  ctc_tokens=[]
short random OOD (8 frames)              -> 'Congratulations.'    seq=0.7652 ctc=0.0000  ctc_tokens=[]
```

Two decisive facts:
1. **No-sign/OOD input still yields a fluent canned sentence with high apparent confidence.**
2. **CTC emits zero tokens on all three OOD probes** (`ctc_confidence = 0.0`). Requiring CTC evidence is a
   cheap, deterministic rejection signal that is already computed at runtime and costs no retraining.

### 3.6 Additional confirmed defects (full code audit)

- **No hardcoded translations, no nearest-sentence fallback, no random predictions in production.**
  The Dart runtime loads real f16 tensors with strict shape checks and computes confidence from logits.
  There is no ASL model reuse. This rules out several suspected mechanisms.
  (`continuous_translation_service.dart:855-997,1383-1682`)
- **But confidence was fabricated in one place:** a user edit set `confidence: 1.0` on the subtitle.
  Corrected this session to preserve the model confidence (an edit is not a measurement).
- **Unverified output entered the confirmed transcript.** `_applyFinalizedTranslationResult` appended every
  non-uncertain model result to the transcript and, when a flag was enabled, spoke it immediately.
  Device recording frame 08 is direct evidence. Corrected this session: model output stays a labelled draft
  until explicit signer confirmation; TTS only after confirmation.
- **Confirmation was silently lost** by a 2-second same-text dedupe that dropped the `confirmed:true` entry.
  With auto-appended drafts removed, this path no longer occurs; confirm now creates the sole entry.
- **Feature completeness skew:** the live path calls the 115-dim extractor with `pose: null`, so 21 of 115
  dimensions are always zero at runtime while training/fixtures contain pose data. MediaPipe Pose is not
  wired into GestureMind. This is a real train/serve mismatch, documented, not silently patched.
- **Temporal skew:** the device keeps a 240-frame left-zero-padded buffer then resamples to 64; training used
  ≤64-frame unpadded arrays. No fixture covers this path.
- **Handedness tie-break differs** between Python `(wrist_x, wrist_y, index)` and Dart `(wristX, index)`.
  Latent for equal wrist-X with different wrist-Y; no fixture covers it.
- **Parity evidence was overstated.** The reported `5.33e-04` f16 max diff was computed on only the first 8
  encoder-mean dimensions; the Dart fixture separately compares against Python-generated goldens. Both are
  internally consistent but neither is PyTorch↔device verification.
- **Video mode is a production stub:** no `LocalVideoLandmarkSource` implementation exists, so
  `processVideo` returns "On-device video frame decoder is not available on this platform." No user video
  is decoded or uploaded. Honest, but SRT/VTT export is unreachable in production.
- **Research Lab claim "No metric is hardcoded" was false** (hardcoded registry summary strings and metric
  fallbacks). Corrected this session to state that numeric metrics come from reports and summaries are
  descriptive only.

### 3.7 Safety corrections implemented this session

1. Model-finalized output is a **draft only** — never inserted into confirmed history and never spoken.
2. Confirmation is the only path into the transcript; it also records provenance, timestamp and model version.
3. Editing no longer fabricates `confidence: 1.0`; speech from history requires `confirmed: true`.
4. Explicit rejection messages: "Waiting for recognizable signing.", "Partial recognition — continue
   signing.", "Unable to translate this signing reliably."
5. **No-sign guard** at the service boundary: if no frame has hand-presence evidence (schema indices 84/85),
   the seq2seq decoder is not invoked and the result is `isUncertain` with reason `no_sign_detected`.
   Reproduction R-01/R-02/R-03 now return a rejection instead of "Congratulations."
6. Research Lab no longer advertises `medical` as a supported domain; manifest metadata corrected.

**Rejected experiment (recorded to avoid repeating it):** a 100-sentence encoder-prototype cosine gate was
built and calibrated. At threshold 0.625 it detected 3/3 synthetic no-sign probes but rejected 4/90 valid
clips, and a hand-present OOD probe scored 0.671 — above the threshold. It therefore added false rejections
without catching the reported failure mode and was **removed**. This is direct evidence that reliable OOD
rejection requires training on negatives, not another distance heuristic.

**Replacement implemented:** `scripts/train_isl_ood_head.py` trains a version-locked logistic head on the
frozen encoder mean using 684 in-domain clips and 1,401 labelled OOD probes. At threshold 0.880 it achieves
**0% in-domain false rejection and 98.9% OOD detection** on those probes, and is bundled as a 7.5 KB asset.
Unlike the prototype heuristic, this is a trained, measured detector — but its negatives are synthetic or
isolated-word clips, so detection of genuine unsupported continuous ISL signing (the medical lesson) remains
unverified.

**Additional parity correction:** Dart's unknown-handedness sort now uses
`(wrist_x, wrist_y, index)`, matching Python training exactly; previously equal-X hands at different heights
could swap left/right slots and invert sign meaning. A regression test was added.

**Limits of the correction:** the no-sign guard does not solve OOD input where real hands are present but
the vocabulary is unsupported (the medical-video case). At the 0.6 confidence gate, 23/29 wrong in-set
translations still score ≥0.70. A calibrated OOD detector with measured false-acceptance needs verified
OOD training/validation data and is **not claimed as solved**. The correct behaviour for such input is now
at least that it cannot enter confirmed history or be spoken without signer review.

---

## 4. Model classification (confirmed by full code audit)

Declared architecture in `models/manifests/isl-continuous-translator-v1.json` and
`engines/python/neurosense_isl/continuous_model.py`:

- Input `(T, 115)` `isl-multimodal-holistic-v1` → canonical `142`-dim camera/scale-invariant + velocity transform,
  resampled to ≤64 frames, train-only mean/std normalisation.
- Temporal stem: Conv1d(5) + LayerNorm + GELU, Conv1d(3, stride 2) + LayerNorm + GELU.
- Encoder: 1-layer bidirectional GRU (256-dim output).
- Heads: (a) CTC head over 229 gloss/word classes with `blank=0`; (b) Bahdanau-attention GRU seq2seq English
  decoder over 208 tokens, length-normalised beam search width 4.
- Exported as IEEE-754 float16 base64 JSON weights; NumPy reference implementation for cross-language parity.

**Honest classification:** this is a **fixed-sentence classifier / closed-set sentence translator with a
generative-looking decoder** — category 3 (fixed sentence classifier) approaching category 6 (seq2seq
translation) in mechanism but **not** in capability. It is **not** capable of translating arbitrary unseen
ISL sentences. Describing it as "continuous unrestricted ISL→English translation" is not supported by evidence.

It is **not** a retrieval system (no nearest-neighbour index in the inference path was found at the data level),
and it is **not** an ASL model (dataset is ISL-CSLTR / INCLUDE-50). These points remain to be confirmed from code.

---

## 5. Recorded baseline performance (from manifest, not re-verified)

`train_samples=509`, `val_samples=85`, `test_samples=90`, `test_holistic_bleu4=0.7302`,
`test_holistic_chrf=0.7556`, `test_holistic_exact_acc=0.6889`, `test_holistic_gloss_wer=0.5309`,
`include50_unseen_signer_2word_ctc_wer=0.7125`, `trained_at=2026-11-28T15:45:46Z`,
`training_seconds=577.09`.

Caution: BLEU/chrF on a 100-sentence closed set with 90 held-out recordings of the **same sentences**
measures sentence recall, not translation of unseen language. No OOD/unknown-sign false-acceptance metric
is present. The `number_preservation_rate=1.0` is computed over **0 number tokens** — it is vacuous and must
not be reported as evidence of number handling.

---

## 6. Immediate safety position (Step 2)

Until reliability is established:

- A model-finalised sentence MUST NOT be inserted into confirmed history without explicit signer action.
- A model-finalised sentence MUST NOT be spoken automatically.
- Unsupported/OOD input MUST surface a labelled unsupported state, not a fluent guess.
- Partial recognition MUST remain explicitly labelled draft.
- The existing model and translation code MUST be preserved for debugging and comparison — not deleted.
- The fix MUST NOT be "hide all predictions" or set thresholds impossibly high.

The recording shows partial progress (frame 9 `Uncertain` state; frame 2 no-sign state), which suggests the
uncommitted working tree already contains part of Step 2. This will be verified before any new code is written.

---

## 7. Checkpoint / next actions

1. Receive and reconcile the four parallel forensic reports (Python model, Dart runtime, parity/dataset, docs).
2. Reproduce the reported outputs deterministically from the exported model + recorded feature fixtures.
3. Implement the minimal safety corrections that the reports justify, with deterministic regression tests.
4. Create the remaining required documents and update evaluation/model-card/performance docs with measured,
   non-inflated results.
5. Do **not** retrain or download datasets without explicit approval (storage 6–12 GB free).
6. Physical-device verification remains deferred to the project owner.

**Do not claim 100% real-world ISL translation accuracy. Do not fabricate trained weights or logs.**
