# Candidate gesture datasets — research report

**Date:** 2026-11-19
**Status:** research only. **No dataset was downloaded, no model was trained.**
Facts marked **verified** came from the official project source or an HTTP
header check. Facts marked **estimate** are engineering estimates, not measured
values. No accuracy figures are predicted.

## Required properties

The existing pipeline consumes numeric landmark rows (`signer_id`, `label`,
`f0…fN`). We therefore prefer datasets that publish:
1. pre-extracted hand landmarks (no image download needed);
2. a stable signer identifier (for signer-independent splits);
3. a clear, documented licence (ideally allowing commercial use);
4. a small enough download for the current ~7.3 GB free disk.

---

## Candidate 1 — HaGRIDv2 annotations with landmarks (recommended)

| Field | Value | Confidence |
|-------|-------|------------|
| Name | HaGRIDv2 — HAnd Gesture Recognition Image Dataset v2 | verified |
| Official source | https://github.com/hukenovs/hagrid (branch `Hagrid_v2-1M`) | verified |
| Licence | Variant of **CC BY-SA 4.0**; specific licence PDF in repo `license/en_us.pdf` | verified |
| Classes | 33 gesture classes + `no_gesture` (34 labels in `download.py`) | verified |
| Signers | 65,977 unique persons (18+) | verified |
| Samples | 1,086,158 FullHD images; 1,308,352 hands with landmarks | verified |
| Official split | By `user_id`: 821,458 train / 99,200 val / 165,500 test (76/9/15) | verified |
| File format | JSON annotations (COCO-style), one file per split per gesture, containing `labels`, `hand_landmarks`, `user_id`, `bboxes`, `meta` | verified |
| Download size | Annotation archive `annotations.zip` = **719,041,314 bytes (≈686 MiB compressed)** | verified by HTTP HEAD |
| Extracted size | ~2–5 GB (JSON with 1.3M landmark records) | **estimate** |
| Evaluation methodology | Authors split by subject; per-class F1 reported for their image models | verified |
| Limitations | Not ISL vocabulary — generic camera gestures, mostly indoor; auto-generated landmarks can be empty; two-handed gestures need special handling; ShareAlike licence needs legal review before commercial release | verified |

**Why it fits:** the annotations alone are sufficient — no 1.5 TB image download is needed. Each hand has 21 MediaPipe `(x, y)` points, i.e. exactly the 42 numeric features our MLP expects, and `user_id` maps directly to our required `signer_id`. The official downloader supports `--annotations` only.

**Why it is only a baseline:** these are generic hand gestures, not Indian Sign Language. It can validate the end-to-end research method; it cannot support a claim of ISL recognition.

## Candidate 2 — HaGRID v1 annotations

| Field | Value | Confidence |
|-------|-------|------------|
| Official source | https://github.com/hukenovs/hagrid branch `Hagrid_v1` | verified |
| Licence | Variant of CC BY-SA 4.0 | verified |
| Classes | 18 gestures + `no_gesture` | verified |
| Signers | 34,730 unique persons | verified |
| Samples | 552,992 images; 655,048 landmark entries (21 MediaPipe points) | verified |
| Split | By `user_id` (train 92% / test 8% in initial release) | verified |
| File format | JSON with `landmarks`, `labels`, `leading_hand`, `user_id` | verified |
| Download size | `ann_test.zip` 27.3 MB, `ann_subsample.zip` 1.2 MB; `ann_train_val.zip` not stated | from official README |
| Extracted size | unknown | not measured |
| Limitation — **blocking** | The v1 S3 host `n-usr-2uzac.s3pd12.sbercloud.ru` **no longer resolves** (DNS lookup failed in this environment) | verified |

**Rejected:** source files appear unavailable. Do not build a plan on dead links.

## Candidate 3 — WLASL (Word-Level American Sign Language)

| Field | Value | Confidence |
|-------|-------|------------|
| Official source | https://github.com/dxli94/WLASL and https://dxli94.github.io/WLASL/ | verified |
| Licence | **C-UDA — academic/computational use only, no commercial use** | verified |
| Classes | 2,000 ASL word glosses (subsets WLASL100/300/1000/2000) | verified |
| Signers | `signer_id` present in annotation JSON | verified |
| Samples | ≈21,000 video instances (paper figure; subsets vary) | **estimate from paper** |
| File format | YouTube videos + JSON; optional pose keypoints on request | verified |
| Download size | Not published; video-based, multi-GB | **estimate** |
| Evaluation | I3D and Pose-TGCN baselines; signer-dependent and signer-independent protocols in paper | verified |
| Limitations | Licence forbids commercial use; needs video download/decoding and external pose models; temporal model required, not our static MLP | verified |

**Rejected for the first baseline:** licence and heavyweight preprocessing.

## Candidate 4 — MS-ASL

| Field | Value | Confidence |
|-------|-------|------------|
| Official source | https://www.microsoft.com/en-us/research/project/ms-asl/ | verified |
| Classes / subjects / samples | MS-ASL100: 100 / 189 / 5,736; MS-ASL1000: 1,000 / 222 / 25,513 | verified |
| Format | Videos | verified |
| Licence | **Not stated on the official page we read** | unverified |
| Signer-independent test | Authors explicitly evaluate generalisation to unseen individuals | verified |
| Limitations | Video-based; licence needs explicit verification; class count far beyond a baseline MLP | verified |

**Deferred:** cannot recommend without a verified licence and it needs video + temporal modelling.

## Candidate 5 — Sign Language MNIST / ASL Alphabet (Kaggle)

| Field | Value | Confidence |
|-------|-------|------------|
| Source | Kaggle dataset pages (JS-rendered; machine-readable licence metadata not retrievable here) | partial |
| Format | CSV / folder of images | partial |
| Signer IDs | **Not provided** | partial |
| Limitation — **blocking** | Without signer identity, a genuinely signer-independent split is impossible; licence not verified from an authoritative machine-readable source | — |

**Rejected:** fails the anti-leakage requirement and licence-verification rule.

---

## Recommendation

Use **HaGRIDv2 annotations with landmarks only**, restricted to single-hand
gesture classes, as the first real baseline.

Reasons, in priority order:
1. It is the only candidate with a verified permissive-ish research licence,
   published signer IDs, and pre-computed 42-value landmark features that fit
   the existing model format without changing it.
2. It avoids downloading images entirely: ~686 MiB compressed annotations
   instead of a 1.5 TB image corpus.
3. Its official split is already by subject, and our pipeline independently
   enforces signer-grouped splitting.

Caveats that must stay visible: CC BY-SA 4.0 variant (legal review needed);
not ISL; estimates for extracted size and training time are unmeasured.

**Approval status:** approved on 2026-11-19 for annotations only. See
`HAGRIDV2_LICENSING.md` for the integrity record, licence obligations and the
"no commercial-use clearance" statement, and
`hagrid_preparation_stats.json` for exact conversion counts.
