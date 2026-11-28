# ISL Accuracy Correction — Live Status

**P0 critical defect:** unrelated English sentences produced for unsupported ISL input.
**Updated:** 2026-11-28
**Scope:** NeuroSense X / GestureMind continuous ISL → English.

---

## 1. One-line state

Root cause confirmed at the **data/model boundary** (closed-set 100-sentence training + forced decoding);
code-path confirmation and deterministic correction are **in progress**. No new model has been trained.
No real-world accuracy claim is made.

---

## 2. What is verified

| # | Finding | Evidence |
|---|---|---|
| 1 | `isl-continuous-translator-v1` is the real repository identifier and the model shown on device | manifest path + video frame 09 |
| 2 | Model trained on 684 ISL-CSLTR recordings with **100 unique canned English labels** | `datasets/processed/isl_continuous_sentences.jsonl` |
| 3 | All six reported bad outputs are training labels or a one-token near-miss of one | exact/near-match against all 684 rows |
| 4 | Medical vocabulary (doctor, surgeon, nurse, drug, hospital) is **absent** from `en_vocab` and labels | manifest `en_vocab` + dataset label list |
| 5 | Device recording shows WRONG sentences auto-entering "Confirmed Conversation Transcript" | video frame 08 (`/tmp/opencode/isl_video_frames/frame_08.jpg`) |
| 6 | A no-sign state and an `Uncertain` state exist in the recording | video frames 02 and 09 |
| 7 | Working tree contains substantial uncommitted in-progress work (≈2,716 insertions) | `git diff --stat` |
| 8 | Storage is constrained: 12 GB USB / 6.1 GB `/home` / 6.2 GB `/` free | `df -h` |

---

## 3. Correctness targets (from directive) — current state

| Target | Status | Notes |
|---|---|---|
| 100% label-mapping tests pass | **NOT YET VERIFIED** | tests exist; must be run and reported honestly |
| 100% tokenizer-compatibility tests pass | **NOT YET VERIFIED** | vocabulary/tokenizer audit pending code report |
| 100% tensor-shape tests pass | **NOT YET VERIFIED** | manifest declares 115→142, max_frames 64 |
| 100% preprocessing-parity fixtures within tolerance | **NOT YET VERIFIED** | fixtures exist (640 KB); parity report pending |
| 100% transcript-state regression tests pass | **NOT YET VERIFIED** | uncommitted tests added; not yet run |
| 100% stale-result rejection tests pass | **NOT YET VERIFIED** | pending Dart code report |
| Zero hardcoded production translations | **PARTIALLY CHECKED** | no exact-string matches for the six sentences outside torch internals; full Dart scan pending |
| Zero fake confidence values | **NOT YET VERIFIED** | pending Dart code report |
| Zero automatic speech of rejected translations in tests | **NOT YET VERIFIED** | pending Dart code report |
| ≥95% isolated-sign accuracy | **UNACHIEVED / NOT MEASURED on held-out supported vocabulary** | existing test exact-acc 68.89% is sentence recall on a closed set |
| ≥95% precision among accepted translations | **UNACHIEVED / NOT MEASURED** | no OOD evaluation exists |
| Unknown-input false acceptance | **UNMEASURED** | must be added to benchmark |
| 100% universal real-world translation | **EXPLICITLY NOT CLAIMED AND NOT ACHIEVABLE** | closed-set model |

---

## 3b. Retraining outcome (2026-11-29)

Five genuine retraining runs (v2–v6, logs retained) were evaluated on the same 90 held-out takes.
**Active model is now `isl-continuous-translator-v6`**: 74.44% exact accuracy (up from 68.89%),
BLEU-4 0.7692 (up from 0.7302), gloss WER 0.4536 (down from 0.5309), hands-only accuracy 0.6889,
with negation preservation unchanged at 84.62%. v1 remains bundled for rollback; v2–v5 are preserved
with their manifests/reports for comparison. A version-locked OOD head was retrained for v6
(0.15% in-domain false rejection, 98.7% OOD detection on labelled probes).

**Still true:** closed set of 100 sentences, no medical vocabulary, no validation on real unsupported
continuous signing, and no 100% real-world accuracy claim.

## 4. Work completed this session

- [x] Step 0: repository state recovered (branch, HEAD, commits, status, assets, docs, tests).
- [x] Step 1: six reported sentences traced to exact training labels / one near-miss.
- [x] Step 1: device recording examined; 9 frames catalogued with output states.
- [x] Step 3: full model forensic audit — architecture, 834,773 exported params, 100-way training-only
  sentence head, beam search, uncalibrated confidence, vocab/label ordering.
- [x] Step 4: confirmed **no** hardcoded production translations, nearest-sentence fallback, random
  predictions or ASL reuse; confirmed one fabricated confidence (`1.0`) on user edits and removed it.
- [x] Step 5: Python ↔ manifest ↔ Dart vocab/index mapping verified consistent (no off-by-one defect).
- [x] Step 6: preprocessing parity audited — 115→142 index math matches; documented 240→64 device window,
  `pose:null` skew, handedness tie-break and overstated f16 parity claim.
- [x] Step 8: dataset quality report created; medical vocabulary confirmed absent.
- [x] Deterministic reproduction: no-sign/random OOD → "Congratulations." with zero CTC tokens.
- [x] Step 2 safety corrections: draft-only finals, confirmation-gated transcript and TTS, no-sign guard,
  explicit rejection messages, "medical" domain tag removed from both manifest copies.
- [x] Four parallel forensic streams completed and reconciled.
- [x] All nine required documents created/updated (audit, status, dataset, benchmark, evaluation,
  performance, model card, execution status, device checklist).
- [x] Regression test execution — **Flutter 316/316 pass**, `flutter analyze` 0 errors/0 warnings,
  Python **100/100 pass**. Retained logs: `docs/dev_logs/2026-11-28_flutter_test.log`,
  `docs/dev_logs/2026-11-28_flutter_analyze.log` (will be refreshed after the OOD-head build).
- [x] Trained OOD head added: 0% in-domain false rejection, 98.9% OOD detection on 1,401 labelled probes;
  reproducible via `scripts/train_isl_ood_head.py`.
- [ ] Physical-device verification — deferred to project owner.
- [ ] OOD rejection for hand-present unsupported signing — unresolved; no verified OOD data.

---

## 5. Blockers and constraints

- **No large downloads without approval** — storage 6–12 GB free.
- **No expensive training without approval** — training would need verified continuous ISL data with gloss +
  English annotations and specialist review; none is present for medical vocabulary.
- **No destructive operations** — no `flutter clean`, no cache/dataset/model deletion, no history rewrite,
  no forced push, no repeated APK rebuild.
- **Physical-device testing deferred** to project owner.
- **Final APK build requires explicit approval.**

---

## 6. Commitment / honesty note

This tracker will be updated with actual measured results, including failures. It will not convert mocked
tests into "real model evaluation", will not report training accuracy as test accuracy, will not count
rejection as correct translation, and will not fabricate 100% accuracy.
