# ARGISL data preparation

This directory contains software checks and generic temporal utilities. It is
not a training pipeline, a trained model, an official dataset adapter, or an
HWGATE-compatible preprocessor. Confirm the authorized dataset schema before
using it with an official corpus.

From this directory, run `python3 -m unittest discover -s tests -v`.
The tests use artificial coordinates and metadata only, never sign training data.

To validate an authorized manifest, run:

```
python3 -m argisl.manifest path/to/manifest.csv /path/to/dataset --hash-files --inspect-video --output report.json
```

Required CSV columns: `sample_id,path,label,signer_id,utterance_id,view,split`.
Use `train`, `val`, or `test` as the split, and the same utterance ID for every
synchronized view of a recording. IDs and labels must come from verified source
metadata; this utility cannot infer signer identity or establish annotation
correctness. It refuses overwrite of output reports. The optional OpenCV check
reads the first frame and metadata, not every frame. Hashing and video checks
may be costly on the complete dataset. Keep generated reports and data outside
Git as appropriate.

`argisl.temporal` is a generic coordinate and missing-mask utility, not an
implementation of ARGISL's official data transformations. No pretrained
checkpoint may be used with it without explicit preprocessing and numerical
parity verification.
