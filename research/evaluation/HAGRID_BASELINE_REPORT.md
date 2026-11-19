# Baseline report — HaGRIDv2 single-hand landmark MLP

**Status: COMPLETED EXPERIMENT (real data).** Generated 2026-11-19.
Machine-readable report: `research/evaluation/hagridv2-singlehand-mlp-v1.json`.
Exported model: `models/manifests/hagridv2-singlehand-mlp-v1.json`.

## Provenance and integrity

- Source: HaGRIDv2 annotations, official repository
  https://github.com/hukenovs/hagrid (branch `Hagrid_v2-1M`).
- Licence: variant of CC BY-SA 4.0. See `datasets/documentation/HAGRIDV2_LICENSING.md`.
  **No commercial-use clearance is claimed.**
- Only the official annotation archive was downloaded (719,041,314 bytes,
  exact match to the published content length; ZIP CRC test passed). **No
  images were downloaded.** The archive was not extracted; JSON was streamed
  directly from the ZIP.
- Only the official `train` annotations were used. Official val/test
  annotations were never read by the converter.
- Exclusions and caps are recorded in
  `datasets/documentation/hagrid_preparation_stats.json`.

## Data preparation

- 231,160 annotation entries examined across 11 single-hand classes.
- 6,600 samples retained: 600 per class, at most 2 samples per signer per class.
- 3,525 distinct signers in the prepared JSONL.
- Exclusions: 193,584 class-cap, 27,893 signer-cap, 2,613 empty landmarks,
  469 ambiguous hand matches, 1 no matching hand.
- Seven two-handed gesture classes were excluded by design.
- Landmarks are MediaPipe-generated `(x, y)` pairs, flattened to 42 features.

## Experiment

- Model: MLP 42 → 32 (ReLU) → 16 (ReLU) → 11 (softmax), cross-entropy, Adam.
- Seed 42; batch 64; up to 40 epochs; early stopping on validation loss with
  best-weight restoration.
- Normalization fitted on the **training split only**.
- Signer-grouped split: 4,533 train samples / 2,468 signers; 1,116 validation
  / 529 signers; 951 test / 528 signers. **Signer overlap between any two
  splits: 0.**
- Test split evaluated once, at the end.

## Measured results

| Metric | Validation | Held-out test |
|---|---|---|
| Accuracy | 0.941756 | **0.939012** |
| Macro-F1 | 0.942083 | **0.939902** |
| Samples | 1,116 | 951 |

Training loss 2.640904 → 0.187201; validation loss 2.609156 → 0.235580
(41 recorded points including the initial state).

### Per-class test metrics

| Class | Precision | Recall | F1 |
|---|---|---|---|
| call | 0.9767 | 0.8936 | 0.9333 |
| fist | 0.9780 | 1.0000 | 0.9889 |
| four | 0.9634 | 0.9518 | 0.9576 |
| like | 0.8696 | 0.9756 | 0.9195 |
| no_gesture | 0.9853 | 0.8933 | 0.9371 |
| ok | 0.9765 | 1.0000 | 0.9881 |
| one | 0.9778 | 0.9670 | 0.9724 |
| palm | 0.8333 | 0.8427 | 0.8380 |
| stop | 0.8660 | 0.8842 | 0.8750 |
| three | 0.9500 | 0.9744 | 0.9620 |
| two_up | 0.9778 | 0.9565 | 0.9670 |

Rows/columns of the confusion matrix follow the label order above:

```
[84, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0]
[0, 89, 0, 0, 0, 0, 0, 0, 0, 0, 0]
[0, 0, 79, 0, 0, 0, 0, 3, 1, 0, 0]
[1, 0, 0, 80, 0, 1, 0, 0, 0, 0, 0]
[1, 0, 0, 2, 67, 1, 0, 2, 0, 2, 0]
[0, 0, 0, 0, 0, 83, 0, 0, 0, 0, 0]
[0, 1, 0, 0, 0, 0, 88, 0, 0, 0, 2]
[0, 0, 1, 0, 0, 0, 1, 75, 12, 0, 0]
[0, 1, 0, 0, 0, 0, 0, 10, 84, 0, 0]
[0, 0, 2, 0, 0, 0, 0, 0, 0, 76, 0]
[0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 88]
```

The main confusions are palm↔stop and call→like.

## Cross-language verification

`python3 scripts/verify_exported_model.py models/manifests/hagridv2-singlehand-mlp-v1.json`
→ **parity OK**, Python/C++/JS maximum absolute difference **2.029e-09**.

## Limitations

- These are **generic camera gestures, not Indian Sign Language**.
- The baseline is isolated and static. It is not continuous sign-language
  translation and must not be presented as such.
- Landmarks are automatically annotated; empty/ambiguous cases were filtered,
  but annotation noise remains.
- The dataset is indoor, mostly full-frame, with distance variation; real-world
  camera behaviour is not yet validated in the Flutter app.
- No latency, battery or on-device measurements were taken.
- Licence obligations (Attribution, ShareAlike, specific variant PDF) require
  review before any distribution. No commercial clearance is claimed.

## Reproduce

```bash
PYTHONPATH=engines/python python3 scripts/prepare_hagrid.py
PYTHONPATH=engines/python python3 -m neurosense_train.cli run \
  --config research/experiments/hagrid_v2_landmarks_baseline.json --root .
python3 scripts/verify_exported_model.py models/manifests/hagridv2-singlehand-mlp-v1.json
```
