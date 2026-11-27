# Indian Sign Language (ISL) Dataset & Model Research

**Date:** 2026-11-27  
**Target Platform:** NeuroSense X (Offline-First Android + Python/C++/JS Parity)  
**Linguistic Principle:** Indian Sign Language (ISL) is a distinct natural language unrelated to American Sign Language (ASL). Crucially, **ISL fingerspelling (A–Z) is predominantly two-handed (bimanual)**—with only a few single-handed letters (such as `C`, `L`, `O`, `V`) and dynamic motion letters (such as `J`, `Z`)—whereas ASL fingerspelling is single-handed. Existing HaGRIDv2 generic gesture recognition (`11` single-hand classes) is preserved separately and **must never be relabeled or substituted as ISL**.

---

## 1. Verified Dataset Comparison Matrix

| Dataset | Scope | Classes | Samples | Signers | 1H / 2H | Static / Dynamic | License | Commercial Use | Download Size | Android / ML Suitability |
|---|---|---|---|---|---|---|---|---|---|---|
| **INCLUDE** (Full) | Isolated ISL words | 263 words (15 categories) | ~4,292 RGB videos (~0.27M frames) | 7 deaf student signers (Chennai) | Both 1H & 2H | Dynamic | **CC BY 4.0** (code MIT) | Yes (with attribution) | **52.85 GB** (44 Zenodo zips) | **High** via MediaPipe pose/landmarks; raw download exceeds `29 GB` USB headroom |
| **INCLUDE-50** | Isolated ISL words subset | 50 words | 958 videos (766 train / 192 test) | 7 signers (Chennai) | Both 1H & 2H | Dynamic | **CC BY 4.0** | Yes (with attribution) | Subset across Zenodo zips (~10–15 GB est.) | **High** (compact isolated-word benchmark) |
| **Singh et al. 2022** (`7tsw22y96w`) | Static ISL A–Z, Hindi vowels, numerals 0–9 | 44+ classes (`E1/E2`, `9a/9b`) | 102,470+ RGB JPEGs | **33 signers** (kids/teens/adults) | Both 1H & 2H | Static only (last frame for dynamic) | **CC BY 4.0** | Yes (with attribution) | ~3–10 GB est. (UNVERIFIED exact zip) | **High** for two-hand static A–Z/0–9 landmark MLP; misses temporal `J`/`Z` trajectories |
| **Hambir et al.** (`2tj6c7pzfk`) | Multimodal English A–Z, Marathi, 0–9 | 79 classes | 4,740 images (1,580 RGB + 1,580 MP + 1,580 masks) | 4 signers | Both 1H & 2H | Static only | **CC BY 4.0** | Yes (with attribution) | UNVERIFIED exact size | **Low–Moderate** (only 4 signers, black background) |
| **ISLAN** (`rc349j45m5`) | ISL A–Z & Numbers | A–Z, 0–9 | 700 JPEGs + 24 videos | 6 volunteer signers | Separated 1H & 2H | Static + dynamic videos (`J`, `Z`) | Mendeley open access (exact CC tag UNVERIFIED) | UNVERIFIED | UNVERIFIED (small) | **Low–Moderate** (tiny sample count, useful for dynamic `J`/`Z` structure reference) |
| **CISLR** (`Exploration-Lab/CISLR`) | Large-vocab isolated ISL words | ~4,700–4,765 words | ~7,050 videos (~1.5/class) | ~71 signers | Both 1H & 2H | Dynamic | **AFL-3.0** (gated HF; upstream includes ISLRTC videos) | **Caution / Restricted** (upstream ISLRTC) | **1.17 GB** videos (`417 MB` I3D pkl) | **Low** for direct supervised mobile training (~1.5 clips/class, one-shot/prototype focus) |
| **ISL-CSLTR** (`kcmpdxky7p`) | Continuous ISL sentences & glosses | 100 sentences (1,036 word clips) | 700 sentence videos (18,863 frames) | 7 signers | Both 1H & 2H | Dynamic continuous | **CC BY 4.0** | Yes (with attribution) | UNVERIFIED (~few GB est.) | **Moderate** for continuous CSLR research/CTC prototyping |
| **iSign** (`Exploration-Lab/iSign`) | Continuous ISL phrases + extracted poses | Large phrase corpus | 118K+ pairs | Multi-signer | Both 1H & 2H | Dynamic + pose files | **CC BY-NC-SA 4.0** | **No (Non-Commercial)** | Large | Research only (non-commercial + share-alike) |
| **ISLRTC Dictionary** (`islrtc.nic.in`) | Official 10,000-term ISL dictionary | ~10,000 terms | Videos | Deaf/ISLRTC signers | Both 1H & 2H | Dynamic | Govt. copyright + non-commercial R&D FAQ | **No** (no resale/profiteering) | Web-hosted | **Reference / non-commercial R&D only** unless on `data.gov.in` GODL |
| **RKMVERI Portal** (`indiansignlanguage.org`) | Multilingual ISL dictionary | Thousands of words | Videos | Deaf signers | Both 1H & 2H | Dynamic | **All Rights Reserved** | **No** | Web-hosted | **Reference lookup only** — NOT cleared for scraping or ML training |

---

## 2. Detailed Dataset Assessments

### 2.1 INCLUDE & INCLUDE-50 (AI4Bharat / IIT Madras)
- **Original Publication:** Advaith Sridhar, Rohith Gandhi Ganesan, Pratyush Kumar, Mitesh M. Khapra, *"INCLUDE: A Large Scale Dataset for Indian Sign Language Recognition"*, ACM MM 2020 (DOI: `10.1145/3394171.3413528`).
- **Official Source:** Zenodo Record [`4010759`](https://zenodo.org/records/4010759) (44 split `.zip` files verified via Zenodo API: **`52.85 GB`** total); split metadata mirror at [`ai4bharat/INCLUDE`](https://huggingface.co/datasets/ai4bharat/INCLUDE) (`train: 3816, val: 425, test: 1009`, `include_50: bool`); official code at [`AI4Bharat/INCLUDE`](https://github.com/AI4Bharat/INCLUDE).
- **License & Restrictions:** **CC BY 4.0** (dataset), **MIT** (code). Redistribution and commercial use permitted with proper attribution.
- **Annotation Format:** Isolated word RGB videos organized by category and word label (`train.csv` / `test.csv`). No raw MediaPipe keypoints bundled directly on Zenodo (extracted via `AI4Bharat/OpenHands` `scripts/mediapipe_extract.py`).
- **Regional Variation:** Recorded at St. Louis School for the Deaf, Adyar, Chennai (7 signers); primarily reflects South Indian / Chennai deaf school signing conventions rather than pan-India regional variants.
- **Benchmarks:** ACM MM 2020 baseline: **85.6%** (INCLUDE-263), **94.5%** (INCLUDE-50). OpenHands (Apache 2.0) pose baselines on INCLUDE: **SL-GCN 93.5%**, **ST-GCN 91.2%**, **BERT 90.4%**, **LSTM 83.0%**.
- **Android Suitability:** **Best verified isolated-word ISL source** once pose landmarks are extracted and trained into a lightweight temporal classifier.

### 2.2 CISLR (Corpus for Indian Sign Language Recognition)
- **Original Publication:** Abhinav Joshi et al., *"CISLR: Corpus for Indian Sign Language Recognition"*, EMNLP 2022 (`https://aclanthology.org/2022.emnlp-main.707/`).
- **Official Source:** Gated Hugging Face repository `Exploration-Lab/CISLR` (`CISLR_v1.5-a_videos.zip` `1.17 GB`, `I3D_features.pkl` `417 MB`).
- **License & Restrictions:** **AFL-3.0** on Hugging Face, gated behind agreement; **upstream videos include ISLRTC dictionary media**, creating commercial/redistribution restrictions inherited from ISLRTC.
- **Scope:** ~4,700–4,765 word classes across ~7,050 videos (~1.5 videos/class, ~71 signers), intended for **one-shot/prototype learning**, not standard supervised classifier training.
- **Android Suitability:** Unsuitable as a primary supervised mobile training set; useful only as a dictionary/prototype research reference.

### 2.3 ISL-CSLTR (Continuous ISL Recognition & Translation)
- **Original Publication:** R. Elakkiya & Bharatram S. Natarajan, Mendeley Data (Jan 2021, DOI: `10.17632/kcmpdxky7p.1`).
- **Official Source:** `https://data.mendeley.com/datasets/kcmpdxky7p/1`.
- **License & Restrictions:** **CC BY 4.0** (open access, commercial & redistribution allowed with attribution).
- **Scope:** **100 continuous spoken sentences**, **700 sentence videos** (18,863 frames), **1,036 extracted word images**, **7 signers** (South India / SASTRA).
- **Annotation Format:** Videos, extracted frames, CSV sentence/gloss/signer mappings.
- **Android Suitability:** Good compact CC BY 4.0 benchmark for experimental continuous pose-CTC / Seq2Seq research (Step 11), too small alone for generalized open-vocabulary translation.

### 2.4 ISLRTC Dictionary & Public Portals
- **`islrtc.nic.in` (ISLRTC / DEPwD, Govt. of India):** ~10,000-word official ISL dictionary. Dictionary FAQ permits research, teaching, and non-commercial technology development with mandatory attribution, **explicitly prohibiting resale or commercial profiteering**. Website policy prohibits unauthorized reproduction.
- **`data.gov.in` (GODL-India):** Only subsets formally published on `data.gov.in` fall under India's **Government Open Data License (GODL)** (commercial + non-commercial with attribution); provenance must be verified per dataset release before bundling.
- **`indiansignlanguage.org` (FDMSE-RKMVERI):** **Copyright © All Rights Reserved** — public reference lookup only, **not cleared for ML training or media scraping**.

### 2.5 Credible ISL Alphabet & Number Datasets
1. **Static Gestures of ISL (`10.17632/7tsw22y96w.1` — Singh et al., 2022, Mendeley Data):** **CC BY 4.0**, **33 signers**, **102,470+ RGB images**, **44+ classes** (A–Z with `E1`/`E2` alternates, 8 Hindi vowels, numerals 0–9 with `9a`/`9b`). Captures two-handed and one-handed ISL postures; static frames only (final pose for dynamic letters `J`/`H`/`Y`). **Primary recommended alphabet/number dataset.**
2. **Multimodal ISL (`10.17632/2tj6c7pzfk/2` — Hambir et al., Mendeley Data):** **CC BY 4.0**, **4 signers**, **4,740 images** (RGB + MediaPipe overlays + masks) across 79 classes (English A–Z, Marathi, 0–9). Small signer count and plain black backgrounds limit generalization on its own.
3. **ISLAN (`10.17632/rc349j45m5.1` — Elakkiya & Rajalakshmi, Mendeley Data):** **6 signers**, 700 images + **24 videos** specifically separating 1-hand vs 2-hand variants and recording dynamic motion for `J` and `Z`. Small sample size and unverified exact CC tag on landing page.

### 2.6 Pretrained ISL Models
- **`AI4Bharat/OpenHands` (Apache 2.0):** Releases PyTorch pose checkpoints trained on INCLUDE (`SL-GCN 93.5%`, `ST-GCN 91.2%`, `BERT 90.4%`, `LSTM 83.0%`). Uses MediaPipe Holistic pose+hand coordinates; requires PyTorch → ONNX/TFLite export and validation, and is currently archived upstream.
- **Zero verified off-the-shelf TFLite/JSON-MLP ISL checkpoints** exist with audited signer-independent metrics ready for immediate bundling without export and parity testing.

---

## 3. Selected Initial Datasets, Models & Storage Budget

### Selected Pathway
1. **Alphabet & Numbers (Step 5):** **Singh et al. 2022 (`10.17632/7tsw22y96w.1`, CC BY 4.0)** for 2-hand static A–Z & 0–9 MediaPipe landmark classification, clearly documenting static-frame limitations for dynamic `J`/`Z` (until augmented with dynamic trajectory clips).
2. **Isolated Words (Step 7):** **INCLUDE-50 / INCLUDE (`Zenodo 4010759`, CC BY 4.0)** via extracted MediaPipe two-hand + upper-body pose sequences and a compact temporal GRU / 1D-TCN classifier (or exported OpenHands `Apache 2.0` pose model).
3. **Continuous Research (Step 11):** **ISL-CSLTR (`10.17632/kcmpdxky7p.1`, CC BY 4.0)** for pose-sequence CTC research only.

### Storage & Resource Estimate (Current USB Free: `29 GB`, Root Free: `3.0 GB`)

| Workload | Download Size | Extraction Size | Preprocessing Size | Training Checkpoint Size | Final Exported Model Size | Temp Storage Required | Fits Current Disk? |
|---|---|---|---|---|---|---|---|
| **Static ISL Alphabet/Digits (`7tsw22y96w`)** | ~3–10 GB est. | ~4–12 GB | ~50–150 MB (JSONL landmarks) | ~5–20 MB | **< 1 MB** (JSON MLP / TFLite) | ~4–12 GB | **Tight / Approval Required** (must stream or delete images after landmark extraction on USB) |
| **INCLUDE-50 Isolated Words (subset of Zenodo `4010759`)** | ~10–15 GB est. | ~12–18 GB | ~80–200 MB (pose JSONL) | ~10–40 MB | **1–5 MB** (quantized TFLite/ONNX) | ~12–18 GB | **Tight / Approval Required** (process category zip-by-zip on USB) |
| **Full INCLUDE (263 classes)** | **52.85 GB** | ~55 GB+ | ~350–600 MB | ~20–80 MB | **2–8 MB** | >55 GB | **Blocked on Storage** (exceeds `29 GB` free on USB) |
| **ISL-CSLTR (100 sentences)** | ~1–3 GB est. | ~2–4 GB | ~30–80 MB | ~10–30 MB | **2–6 MB** | ~2–4 GB | **Approval Required** |

**Decision:** All large dataset downloads and heavy training remain **gated for explicit user approval** due to download/storage impact (`29 GB` USB headroom, `3.0 GB` root headroom). Meanwhile, NeuroSense X will build the **complete, genuine, tested multi-hand temporal landmark engine, reproducible Python training/export pipelines, dual-mode GestureMind architecture, ISL composition/reference/learning workflows, and full module integrations** without fabricating any model weights or accuracy numbers.
