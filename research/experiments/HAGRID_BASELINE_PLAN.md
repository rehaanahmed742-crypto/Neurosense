# Planned baseline experiment — HaGRIDv2 landmark MLP

**Status: PLANNED. Nothing downloaded, nothing trained, no metrics reported.**

## 1. Scope

An isolated, **single-hand** gesture classifier trained on MediaPipe landmarks
provided in the HaGRIDv2 annotation archive. This validates the research
pipeline (provenance → validation → signer-independent split → training →
evaluation → export → cross-language parity). It is **not** ISL recognition and
**not** continuous sign-language translation.

## 2. Data preparation plan (after approval only)

1. Download **only** `annotations.zip` from the official HaGRIDv2 host
   (≈686 MiB compressed, verified by HTTP HEAD). Do not download images.
2. Use only the official `train` annotation directory. Never let official
   `test` samples enter our training or validation data.
3. Write a new loader `hagrid_annotations` under
   `engines/python/neurosense_train/` that, for each annotation entry:
   - selects the hand whose `labels` entry equals the gesture filename class;
   - skips entries with empty `hand_landmarks`;
   - flattens 21 `(x, y)` points into 42 floats `f0…f41`;
   - sets `signer_id = user_id` and `label = gesture class`;
   - initially restricts to single-hand classes so the input width is uniform.
4. Emit JSONL (our already-supported format) to
   `datasets/processed/hagridv2_singlehand.jsonl`. Document the exact filter
   counts in the report. Do not fabricate or oversample data.
5. Cap samples per signer per class to keep the dataset balanced; record the
   cap and resulting class counts in the report.

## 3. Model and training

- Model: MLP, input 42 → hidden `[64, 32]` ReLU → output softmax.
- Loss: cross-entropy. Optimizer: Adam. Seed fixed in config.
- Learning rate and epochs set in the committed config; early stopping on
  validation loss with best-weight restoration (already implemented).
- Reproducibility: full config, seed, dataset source and timestamp are written
  into both the report and the exported manifest.

## 4. Validation and test

- Our pipeline performs a **signer-grouped** train/val/test split inside the
  official train annotations. No signer appears in two splits.
- Normalization statistics are fitted on the training split only.
- Validation loss drives early stopping and model selection.
- The held-out test split is evaluated **once**, at the end.
- Report: accuracy, per-class precision/recall/F1, macro-F1, confusion matrix,
  support counts, train/validation loss history, and the exact signer groups.

## 5. Export and verification

- Export to the shared JSON format (`format_version: 1`) with metadata.
- Run `python3 scripts/verify_exported_model.py <exported model>` to confirm
  Python, C++ and JS predictions agree from that real model.

## 6. Resource estimates (unmeasured)

| Resource | Estimate | Basis |
|----------|----------|-------|
| Download | ≈686 MiB | verified HTTP content-length |
| Extracted JSON | ~2–5 GB | estimate from 1.3M records |
| Peak RAM during conversion | ~1–3 GB if streaming per file | estimate |
| Training time | minutes to tens of minutes on CPU | estimate, depends on retained sample count |
| Disk headroom after extraction | ~2–5 GB free (currently 7.3 GB free) | estimate |

These are estimates, not measurements. If the extracted archive exceeds
available space, stop and ask before proceeding.

## 7. Honest expectations

No accuracy, F1, or latency is predicted. If the experiment runs, the measured
numbers will be written verbatim to `research/evaluation/` and will carry the
dataset source, licence and any known limitations.
