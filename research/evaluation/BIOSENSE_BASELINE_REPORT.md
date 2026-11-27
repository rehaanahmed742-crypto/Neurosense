# BioSense baseline report — ESC-50 animal sounds

**Status: COMPLETED EXPERIMENT (real, properly sourced data).** 2026-11-26.
Machine-readable report: `research/evaluation/biosense-esc50-mlp-v1.json`.
Exported model: `models/manifests/biosense-esc50-mlp-v1.json`.

## Provenance

- Dataset: ESC-50 (official archive `https://github.com/karoldvl/ESC-50/archive/master.zip`).
- Downloaded archive SHA-256 (recorded; the official repository publishes no
  checksum): `805afc618aff80eff0641d51311647871fead5807da68bb18e43a27db47a79ce`.
- ZIP integrity: `testzip()` passed over 2,017 members; 2,000 WAV clips found.
- Licence: **CC BY-NC 3.0** — research/non-commercial only. Per-clip attribution
  is in the archive `LICENSE`. No commercial-use clearance is claimed.
- No images, videos or other datasets were downloaded.

## Data preparation

- 10 animal classes: cat, cow, crow, dog, frog, hen, insects, pig, rooster, sheep.
- 400 clips (40 per class), 5 s mono WAV at 44.1 kHz.
- Features: 13 MFCC coefficients (mean + std = 26 values) computed with
  `numpy.fft` and a hand-built mel filterbank — no librosa/PyTorch needed.
- `signer_id` = ESC-50 `src_file`, so fragments from the same original
  recording cannot appear in different splits.
- Output: `datasets/processed/biosense_esc50.jsonl` (400 rows, 214 KB).

## Experiment

- MLP 26 → 24 (ReLU) → 12 (ReLU) → 10 (softmax), cross-entropy, Adam,
  seed 17, batch 16, up to 80 epochs, early stopping on validation loss.
- Normalization fitted on the training split only.
- Signer-grouped split: 245 train / 72 val / 83 test samples; 160/53/54
  distinct source recordings. **Overlap between any two splits: 0.**

## Measured results (no accuracy was predicted in advance)

| Metric | Validation | Held-out test |
|---|---|---|
| Accuracy | see JSON report | **0.433735** |
| Macro-F1 | see JSON report | **0.430034** |

Per-class test scores (83 held-out test clips; synced with `research/evaluation/biosense-esc50-mlp-v1.json`):

| Class | Precision | Recall | F1 |
|---|---|---|---|
| cat | 0.125 | 0.167 | 0.143 |
| cow | 0.273 | 0.750 | 0.400 |
| crow | 0.400 | 0.571 | 0.471 |
| dog | 0.429 | 0.429 | 0.429 |
| frog | 0.750 | 0.273 | 0.400 |
| hen | 0.364 | 0.500 | 0.421 |
| insects | 0.333 | 0.250 | 0.286 |
| pig | 0.600 | 0.188 | 0.286 |
| rooster | 0.750 | 1.000 | 0.857 |
| sheep | 0.538 | 0.700 | 0.609 |

Cross-language parity on the exported model:
**Python / C++ / JS agree, max absolute difference 4.920e-09.**

The trainer was re-run after changing the FFT length to a power of two so the
Dart feature extractor can match it exactly; the numbers above are from that
real re-run, not the earlier attempt.

## Honest limitations

- This is a weak baseline: only 245 training clips and simple statistical
  MFCC features; the model is particularly weak on `cat` (0.143 F1),
  `insects` (0.286 F1), and `pig` (0.286 F1).
- It is **experimental sound-class classification only**. It does not
  translate animal language and does not infer thoughts or emotions.
- ESC-50 is not a general animal-behaviour dataset; results do not transfer
  to real-world microphone recordings without further testing.
- Non-commercial licence (`CC BY-NC 3.0`); attribution obligations apply.
- An experimental Flutter microphone/WAV-MFCC pipeline is now wired into the app
  for local, non-persistent inference; live phone microphone recordings still
  differ acoustically from 5 s ESC-50 studio clips.

## Reproduce

```bash
PYTHONPATH=engines/python python3 scripts/prepare_biosense.py --archive /storage/.tmp/ESC-50-master.zip
PYTHONPATH=engines/python python3 -m neurosense_train.cli validate --config research/experiments/biosense_esc50_baseline.json
PYTHONPATH=engines/python python3 -m neurosense_train.cli run --config research/experiments/biosense_esc50_baseline.json --root .
python3 scripts/verify_exported_model.py models/manifests/biosense-esc50-mlp-v1.json
```
