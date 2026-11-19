# Dataset formats and provenance

**No dataset is bundled with this repository.** You must supply your own data
with a documented source and licence. Nothing in this project downloads data
automatically.

## Supported formats

### CSV (`format: "csv"`)
One row per sample. Required columns:

| Column | Meaning |
|--------|---------|
| `signer_id` | Stable identifier for the person who produced the sample |
| `label` | Gesture class name |
| `f0 … fN` | Numeric landmark features |

Config keys: `signer_column`, `label_column`, `feature_prefix` (default `f`).

### JSONL (`format: "jsonl"`)
One JSON object per line:

```json
{"signer_id": "participant_03", "label": "hello", "landmarks": [0.1, 0.2, 0.3]}
```

Config keys: `signer_column`, `label_column`, `features_key` (default `landmarks`).

## Validation rules

The loader rejects, with a `DatasetValidationError`:
- missing file or empty dataset;
- missing `signer_id` or `label`;
- inconsistent feature-vector lengths;
- non-finite values (`NaN`, `Inf`);
- unsupported format;
- fewer than three distinct signers at split time.

A non-empty `dataset.source` is mandatory in the experiment config and should
name the origin, licence and known limitations.

## Signer independence

Splits are grouped by `signer_id`: all samples from one signer go to exactly one
of train/validation/test. This deliberately prevents the model from learning a
person's hand shape instead of the gesture. Do not weaken this to a random
row-level split when reporting research results.

## Synthetic test data

The CSV/JSONL generated inside `tests/python/` is **synthetic test fixture
data**. It exists only to exercise the pipeline. Any metrics produced from it
are tagged `data_is_synthetic: true` in reports and exported manifests and must
never be presented as research findings.
