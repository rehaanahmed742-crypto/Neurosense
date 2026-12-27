# NeuroSense Training (Colab / Kaggle GPU)

This folder contains **Google Colab-ready** notebooks to improve NeuroSense recognition on GPUs, then export models/index files back into the app.

> Runs on Colab/Kaggle GPUs (cloud). No local PC GPU/storage needed except downloading the exported files.

## What this trains/builds

### 1) Vision ("lakhs of objects" / identify anything asked)
Notebook: `vision_colab_build_vocab_index.ipynb`

NeuroSense Vision uses **MobileCLIP image embeddings + an on-device open-vocabulary label index** (`assets/models/mindpicture_vocab_index_*.json`).  
To recognize *many more* objects (including everyday/Indian objects) we generate a **large text-embedding index** (tens of thousands to 100k+ / lakh-scale labels) on a Colab GPU, then ship it to the app.

Output (copy into app):
- `apps/flutter_app/assets/models/mindpicture_vocab_index_v1.json` (small/default) and/or
- `apps/flutter_app/assets/models/mindpicture_vocab_index_large.json` (large, lakh-scale)
- optional shards: `mindpicture_vocab_index_v1_part1.json` ...

The Flutter app merges shard assets automatically (`OpenVocabIndex.loadDefault()`), and can also load a large index placed on device at:
`/sdcard/Download/mindpicture_vocab_index_large.json`

### 2) GestureMind (Indian Sign Language)
Notebook: `gesture_isl_colab_train.ipynb`

Trains/exports ISL landmark models compatible with the app's manifest format:
- `isl-bimanual-mlp-v1.json` (single-frame, 93-dim bimanual landmarks)
- `isl-temporal-seq-v1.json` (temporal sequence model, 30x93)

It supports:
- MediaPipe landmark CSV datasets (recommended for this app format)
- INCLUDE-style ISL datasets (downloaded in Colab)
- custom recorded landmark datasets

Outputs (copy into app):
- `apps/flutter_app/assets/models/isl-bimanual-mlp-v1.json`
- `apps/flutter_app/assets/models/isl-temporal-seq-v1.json`
- training report JSON

## Colab quick start
1. Open the notebook in Google Colab.
2. Set runtime to **GPU** (`Runtime -> Change runtime type -> T4 GPU`).
3. Run all cells.
4. Download the exported model/index files.
5. Copy into `apps/flutter_app/assets/models/` (or place large vision index on phone Download folder).
6. Commit and build the app.

## Notes / reality check
- "Lakhs of objects" is achieved via a **large open-vocabulary embedding index** (label space), not a single fixed closed-set classifier. This is the practical on-device approach and matches the app's current MobileCLIP pipeline.
- ISL recognition quality depends on dataset coverage (alphabet/words/sentences), signer diversity, lighting, and camera angle. Use diverse ISL datasets for best results.
- After exporting, rebuild the APK so the new assets are bundled.
