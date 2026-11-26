# BioSense dataset research and baseline plan

**Status: DATA ACQUIRED AND BASELINE TRAINED (2026-11-26).** BioSense remains
experimental; see `research/evaluation/BIOSENSE_BASELINE_REPORT.md` for real
metrics. The model does not translate animal language or infer emotions.

## Requirement

BioSense classifies animal sounds into **possible sound classes with confidence
scores**. It must not be described as animal-language translation, emotion
recognition, or behaviour understanding.

## Recommended dataset: ESC-50 (animal subset)

Verified from the official repository: https://github.com/karoldvl/ESC-50

| Property | Value | Confidence |
|---|---|---|
| Publisher | Karol J. Piczak | verified |
| Size | 2,000 clips, 50 classes, 40 examples/class | verified |
| Animal classes | dog, rooster, pig, cow, frog, cat, hen, insects (flying), sheep, crow | verified |
| Animal subset | 10 classes × 40 clips = **400 clips** | derived from verified facts |
| Audio format | WAV, 5 seconds, 44.1 kHz, mono | verified |
| Archive size | ~600 MB for full ESC-50; animal subset ~176 MB uncompressed | full size verified; subset size derived |
| Licence | **CC BY-NC 3.0** (full ESC-50); **CC BY** for the ESC-10 subset | verified |
| Source | Clips extracted from Freesound.org field recordings; per-clip attribution in `LICENSE` | verified |
| Splits | 5 predefined folds; fragments from the same original recording stay in one fold | verified |
| Known limitation | Dataset authors warn about possible class-dependent preprocessing leakage; not all animal species/behaviours are covered | verified |

### Licence decision

ESC-50 is **non-commercial**. That is acceptable for an experimental, research
module only, with attribution to the dataset and each clip as supplied in
`LICENSE`. If commercial use is ever intended, use the CC BY ESC-10 subset or
choose a different dataset. **No commercial-use clearance is claimed.**

## Alternatives considered

- **AudioSet** (Google): very large, ontology CC BY 4.0 but YouTube clip terms
  are complex; far beyond current disk budget. Not recommended now.
- **BirdCLEF / Kaggle animal datasets**: licences and terms vary per competition;
  need review before use.
- **Random Kaggle "animal sound" datasets**: provenance often undocumented;
  rejected by our dataset-integrity rules.

## Compatibility with the existing pipeline

Our trainer consumes numeric JSONL rows `{"signer_id", "label", "landmarks": [...]}`.
For audio we map:

- `label` → ESC-50 animal class name (10 classes).
- `signer_id` → ESC-50 `src_file` identifier, so fragments from the same source
  recording cannot cross splits. This preserves our leakage protection.
- `landmarks` → fixed-length acoustic feature vector (e.g., MFCC + delta means
  and variances), computed with Python + numpy only (no librosa/PyTorch needed).
- Split: keep the existing signer-grouped 60/20/20 split, seeded.
- Model: the same shared 42→hidden→softmax MLP format, with input size changed
  to the feature length. **The shared JSON model format is not changed.**

## Acquisition plan (blocked on approval and disk space)

1. Free sufficient disk (current free space is critically low after the APK build).
2. Download ESC-50 ZIP (~600 MB) from the official GitHub archive.
3. Verify the archive and record checksum, source, licence and attributions.
4. Extract only the animal-class WAV files and `meta/esc50.csv`; delete the ZIP
   afterwards if approved.
5. Compute MFCC features into JSONL; document feature order and dimensions.
6. Train/evaluate on unseen source recordings, with honest metrics; export the
   model to the shared JSON format and run cross-language parity.

No accuracy is predicted. No download has been performed.
