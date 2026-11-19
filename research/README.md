# Research workspace

- `experiments/template_config.json` — copy and fill in a documented dataset
  source. It is a template, **not** a completed experiment.
- `evaluation/` — reports written by real runs (currently empty).
- `reports/` — human-readable notes.

Run a real experiment only after you have sourced a properly licensed dataset:

```bash
python3 -m neurosense_train.cli validate --config research/experiments/your_config.json
python3 -m neurosense_train.cli run --config research/experiments/your_config.json --root .
python3 scripts/verify_exported_model.py models/manifests/your-model.json
```

Reports record the dataset source, full configuration, seed, signer groups per
split, train/validation loss history and held-out test metrics. Synthetic test
data is flagged `data_is_synthetic: true`; those results are not research
evidence.
