# ARGISL and continuous ISL research review

Reviewed 2026-11-30. The cited research results are the authors' results, not NeuroSense X results.

## FDMSE-ISL

[Official documentation](https://cs.rkmvu.ac.in/~isl/dataset.html) and the [2024 preprint](https://arxiv.org/html/2407.14224v2) describe 40,033 frontal-view isolated word videos, 2,002 classes, 20 native Deaf signers, about 36.2 hours and 7.8 million frames. Three synchronized 60-fps RGB views were recorded; the paper uses the frontal view. The documentation reports signer-disjoint train/validation/test splits of 10/2/8 signers and 20,016/4,003/16,014 clips. Verify actual official IDs and archive contents before use.

The [2024 HWGAT preprint](https://arxiv.org/html/2407.14224v2) reports 93.86% top-1 on the full dataset; the [2025 journal abstract](https://link.springer.com/article/10.1007/s10044-025-01529-3) reports 95.67% for HWGATE. These are different publications/results; neither has been reproduced here.

The preprint describes MediaPipe Holistic extraction followed by selection of 27 nodes: nose, eyes, shoulders, elbows and 10 points from each hand; it describes spatial/temporal graph attention, hierarchical windows and temporal aggregation. It describes spatial normalization, masking/interpolation and temporal sampling. The published HWGATE abstract describes unified spatio-temporal graph attention and keypoint grouping. Full journal details are subscription-restricted; consult the actual implementation and paper before claiming architectural parity. Neither model is an end-to-end continuous sentence translator.

The [official MIT-licensed code repository](https://github.com/suvajit-patra/sl-hwgat) includes `hwgat/configs.py`, `dataTransform.py`, `pose_feature_extract.py`, `data_preprocess.py`, models and training commands. Its [requirements](https://github.com/suvajit-patra/sl-hwgat/blob/main/requirements.txt) specify PyTorch 2.1.0, NumPy 1.23.3, OpenCV 4.6.0.66, MediaPipe 0.10.18, decord 0.6.0, timm 1.0.3 and tqdm 4.64.1; the transform code also imports SciPy. Its [config](https://github.com/suvajit-patra/sl-hwgat/blob/main/hwgat/configs.py) currently lists learning rate 0.0005, batch size 4 and 500 epochs, whereas the 2024 preprint describes 0.0001 and up to 4,000 epochs on an A100 80 GB. Pin a commit and reconcile code, paper, validation protocol and environment rather than silently treating these settings as identical. The README contains a malformed preprocessing example (`kpm` should be checked against the parser's `-kpm` flag) and example checkpoint paths, which are not evidence of downloadable weights. No official downloadable checkpoint or precomputed FDMSE landmark archive was verified in this review.

The app's bimanual and 115-dimensional multimodal features are not established as compatible with the official keypoint order, coordinates, missing-value handling or weights. The generic utilities in `research/argisl` are explicitly not official HWGATE preprocessing.

## Continuous resources

| Resource | Verified information | Important unresolved items |
| --- | --- | --- |
| [STARK](https://arxiv.org/abs/2603.16163) | Continuous gloss recognition research using CTC and keypoint attention. Its evaluation is on German Sign Language PHOENIX-14T, not an ISL corpus. | Official code link and compatible ISL checkpoint not verified. |
| [SynICS](https://cs.rkmvu.ac.in/~isl/sl_gen) | Synthetic continuous ISL constructed from isolated signs; research also evaluates on real iSign video. | Page shows dataset/code text but no working download links in the reviewed page; license, size, annotation and splits unverified. Synthetic signing is not a substitute for real-signer testing. |
| [iSign](https://huggingface.co/datasets/Exploration-Lab/iSign) | Paper reports over 118,000 video–English pairs; HF card states CC BY-NC-SA 4.0, gated research access and video-grouped split guidance. Pose archives use pose-format. | Signer identifiers, gloss coverage and signer-independent splits require inspection; complete repository is about 228 GB. Rights to underlying content and intended use must also be checked. |
| [ISL-CSLTR](https://data.mendeley.com/datasets/kcmpdxky7p/1) | Public CC BY 4.0 listing reports 700 videos, 100 spoken sentences and 7 signers; sentence/video mappings are described. | The same page also describes two native signers plus four volunteers, so signer count/details require confirmation. Gloss annotations, archive size and a signer-disjoint official split were not verified. |
| [ISLTranslate](https://aclanthology.org/2023.findings-acl.665/) | Paper reports 31k ISL–English sentence/phrase pairs. | The project README's license paragraph refers to CISLR, so do not assume that paragraph establishes all ISLTranslate rights. Access, storage, glosses and signer-disjoint splits need confirmation. |

Any training, model selection, calibration and final evaluation must preserve signer and source-recording separation. Translation must be measured against independently verified sentence references, not against isolated-class accuracy or generated answers.
