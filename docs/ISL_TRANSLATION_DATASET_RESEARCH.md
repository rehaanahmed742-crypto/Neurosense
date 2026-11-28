# Continuous ISL-to-English Translation Dataset & Model Research

**Date:** 2026-11-28  
**Scope:** Indian Sign Language (ISL) continuous recognition and sentence-level English translation (distinct from ASL and isolated-word datasets).

---

## 1. Continuous vs. Isolated ISL Dataset Matrix

| Dataset | Publication / Source | License | Commercial Use | Pairs / Videos | Signers | Vocab / Sentences | Annotations | Continuous? | Mobile Training Feasibility |
|---|---|---|---|---|---|---|---|---|---|
| **ISLTranslate** | Joshi et al., *ACL Findings 2023* (`Exploration-Lab/ISLTranslate`) | **CC BY-NC / CC BY-NC-SA** | **No** (Non-Commercial) | **31,222** ISL-English sentence/phrase pairs + MediaPipe Holistic features | Multi-signer educational videos | **11,655** unique words | Video UIDs + English translations + extracted pose archives | **Yes** (Sentence-level SLT) | **High** via extracted pose features (`Pose-SLT` baseline); requires non-commercial gating & download approval |
| **iSign** | *iSign: A Benchmark for ISL Processing* (`arXiv:2407.05404`, *ACL Findings 2024*, `Exploration-Lab/iSign`) | **CC BY-NC-SA 4.0** | **No** (Non-Commercial + Share-Alike) | **118,228** video-sentence/phrase/word pairs + `.pose` files | Multi-signer (ISLRTC, ISH News, DEF, ISLTranslate, CISLR) | Large multi-domain everyday & news | `.pose` MediaPipe keypoints + English text + train/val/test splits | **Yes** (SignPose2Text / SignVideo2Text) | **High** using `.pose` files without downloading raw RGB videos; non-commercial ShareAlike terms |
| **ISL-CSLTR** | Elakkiya & Natarajan, Mendeley Data (`10.17632/kcmpdxky7p.1`, 2021) | **CC BY 4.0** | **Yes** (with attribution) | **700** sentence videos (`18,863` frames) + `1,036` word images | **7** signers (native + volunteers) | **100** spoken sentences | Sentence, word/gloss boundaries, signer splits | **Yes** (Small CSLR benchmark) | **Moderate** for pose-CTC / boundary prototyping; too small alone for open-vocabulary English translation |
| **INCLUDE / INCLUDE-50** | Sridhar et al., *ACM MM 2020* (`Zenodo 4010759`) | **CC BY 4.0** | **Yes** (with attribution) | ~4,292 videos (958 in INCLUDE-50) | **7** deaf student signers | **263** isolated words (`50` in subset) | Word-level class label only (no sentence English pairs) | **No** (Isolated words only) | Already bundled (`isl-temporal-seq-v1`, `isl-proto-encoder-v1`); **cannot** serve as sentence translation |
| **CISLR** | Joshi et al., *EMNLP 2022* (`Exploration-Lab/CISLR`) | **AFL-3.0** (gated; upstream ISLRTC) | **Restricted** | ~7,050 videos (`1.17 GB` + `417 MB` I3D) | ~71 signers | ~4,700–4,765 words (~1.5/class) | Word-level dictionary clips | **No** (One-shot isolated dictionary) | Low for continuous SLT; useful only as isolated prototype reference |
| **ISLRTC Dictionary** | `islrtc.nic.in` (Govt. of India) | Govt. copyright + Non-Commercial R&D FAQ | **No** | ~10,000 word/term videos | Deaf/ISLRTC signers | ~10,000 terms | Reference definitions/videos | **No** (Dictionary reference) | Reference lookup only; not an open ML redistribution corpus |

---

## 2. Licensing & Storage Constraints

1. **Commercial vs. Research Licensing:**
   - The two largest continuous ISL-to-English datasets (**iSign** `118,228` pairs and **ISLTranslate** `31,222` pairs) carry **CC BY-NC-SA 4.0 / CC BY-NC** non-commercial licenses.
   - Only **ISL-CSLTR** (`100` sentences, `700` videos) and **INCLUDE** (isolated words only) carry **CC BY 4.0**.
   - Therefore, any model trained on `iSign` or `ISLTranslate` must be explicitly tagged **Non-Commercial Research / Assistive Prototype Only** (consistent with how `biosense-esc50-mlp-v1` and `asl-temporal-seq-v1` are labeled in `MODEL_REGISTRY.md`).
2. **Storage & Compute Gate:**
   - Current workspace disk headroom: USB `/run/media/irfan/0ADF-7DAE` has `16G` free; `/` has `6.3G` free; Python environment currently has `numpy` + `huggingface_hub` without PyTorch/TensorFlow.
   - Using pre-extracted `.pose` files from **iSign** (`Exploration-Lab/iSign`) or `Extracted-Features/` from **ISLTranslate** avoids downloading >50 GB of raw RGB video, but still requires explicit owner approval for dataset download, PyTorch/TFLite training dependencies, and training compute.

---

## 3. Recommended Training Pathway (Pending Owner Approval)

1. **Primary Continuous Dataset:** Request owner approval to fetch **iSign (`Exploration-Lab/iSign`) `.pose` split** + **ISL-CSLTR (`10.17632/kcmpdxky7p.1`, CC BY 4.0)** for signer-independent validation.
2. **Feature Conversion:** Convert `.pose` MediaPipe Holistic keypoints into NeuroSense X's versioned **`isl-multimodal-holistic-v1` (`115` dims/frame)** JSONL format (`scripts/train_isl_continuous.py`).
3. **Architecture:** Dual-head or two-stage **TCN + BiGRU CTC** (continuous gloss/subword alignment) + **Compact Transformer/GRU Seq2Seq** English decoder exported to quantized TFLite (`<= 25 MiB` target) with full parity verification before bundling.
