"""Reproducible continuous ISL training & export entrypoint.

- Validates a paired continuous ISL-English JSONL dataset (`isl_continuous_sentences.jsonl`)
  and checks split isolation (`verify_signer_independent_splits`).
- Exits cleanly with `[no_dataset]` when no approved dataset file is present;
  never generates fake weights or hardcoded demonstration translations.
- With `--train`, trains `ContinuousIslNet` (`isl-canonical-v2` 142-dim camera/scale-invariant
  + temporal velocity features -> Conv1d + LayerNorm + BiGRU + LayerNorm -> CTC +
  Cosine Sentence Contrastive auxiliary loss + Bahdanau Attention GRU Seq2Seq with
  length-normalized beam search) on CPU PyTorch, evaluates strictly on unseen splits
  under both Full Holistic (115-dim) and Mobile Hands-Only (`poseValid=0`), verifies
  Float16 NumPy parity, and exports `isl-continuous-translator-v1.json` + parity fixture.
"""

from __future__ import annotations

import argparse
import json
import math
import random
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

import numpy as np  # noqa: E402

from neurosense_isl.continuous_model import (  # noqa: E402
    BOS_TOKEN,
    CANONICAL_FEATURE_DIM,
    CTC_BLANK,
    EOS_TOKEN,
    FEATURE_TRANSFORM_V2,
    PAD_TOKEN,
    UNK_TOKEN,
    build_torch_model,
    detokenize_english_tokens,
    export_model_manifest,
    extract_canonical_features_v2,
    forward_manifest,
    resample_sequence,
    tokenize_english_sentence,
)
from neurosense_isl.continuous_pipeline import (  # noqa: E402
    ContinuousSignRecord,
    compute_bleu,
    compute_chrf,
    evaluate_semantic_preservation,
    load_continuous_jsonl,
    verify_signer_independent_splits,
    wer_breakdown,
)
from neurosense_isl.multimodal_features import MULTIMODAL_FEATURE_DIM  # noqa: E402

DEFAULT_DATASET = ROOT / "datasets" / "processed" / "isl_continuous_sentences.jsonl"
INCLUDE50_JSONL = ROOT / "datasets" / "processed" / "isl_include50_temporal.jsonl"
DEFAULT_MANIFEST_OUT = ROOT / "models" / "manifests" / "isl-continuous-translator-v1.json"
DEFAULT_ASSET_OUT = (
    ROOT / "apps" / "flutter_app" / "assets" / "models" / "isl-continuous-translator-v1.json"
)
DEFAULT_REPORT_OUT = (
    ROOT / "apps" / "flutter_app" / "assets" / "reports" / "isl-continuous-translator-v1.json"
)
DEFAULT_PRED_OUT = ROOT / "datasets" / "processed" / "isl_continuous_test_predictions.jsonl"
DEFAULT_PARITY_OUT = ROOT / "tests" / "fixtures" / "isl_continuous_model_parity.json"


def _zero_pose_columns(arr: np.ndarray) -> np.ndarray:
    out = arr.copy()
    out[:, 93:114] = 0.0
    return out


def _upgrade_93_to_115(seq_93: np.ndarray) -> np.ndarray:
    """Upgrades a (T, 93) bimanual INCLUDE-50 sequence to (T, 115) with poseValid=0."""
    t_len = len(seq_93)
    out = np.zeros((t_len, MULTIMODAL_FEATURE_DIM), dtype=np.float32)
    out[:, :93] = seq_93.astype(np.float32)
    for t in range(1, t_len):
        delta_sum = 0.0
        cnt = 0
        if out[t, 84] > 0.5 and out[t - 1, 84] > 0.5:
            delta_sum += float(np.hypot(out[t, 0] - out[t - 1, 0], out[t, 1] - out[t - 1, 1]))
            cnt += 1
        if out[t, 85] > 0.5 and out[t - 1, 85] > 0.5:
            delta_sum += float(np.hypot(out[t, 42] - out[t - 1, 42], out[t, 43] - out[t - 1, 43]))
            cnt += 1
        if cnt > 0:
            out[t, 114] = min(1.0, max(0.0, delta_sum / cnt))
    return out


def _load_include50_split_clips(
    path: Path, *, max_per_split: dict[str, int] | None = None
) -> dict[str, list[tuple[str, np.ndarray]]]:
    by_split: dict[str, list[tuple[str, np.ndarray]]] = {"train": [], "val": [], "test": []}
    if not path.is_file():
        return by_split
    with path.open("r", encoding="utf-8") as fh:
        for line in fh:
            s = line.strip()
            if not s:
                continue
            row = json.loads(s)
            split = str(row.get("official_split", ""))
            if split not in by_split:
                continue
            if max_per_split and len(by_split[split]) >= max_per_split.get(split, 10**9):
                continue
            label = str(row["label"]).strip().lower()
            lm = np.asarray(row["landmarks"], dtype=np.float32)
            if lm.size != 30 * 93:
                continue
            seq115 = _upgrade_93_to_115(lm.reshape(30, 93))
            by_split[split].append((label, seq115))
    return by_split


def _augment_sequence(seq: np.ndarray, rng: random.Random, *, pose_dropout_p: float) -> np.ndarray:
    x = seq.copy()
    # Temporal speed stretch
    if len(x) >= 8 and rng.random() < 0.80:
        rate = rng.uniform(0.76, 1.26)
        new_len = max(6, min(64, int(round(len(x) * rate))))
        idx = np.linspace(0, len(x) - 1, num=new_len, dtype=int)
        x = x[idx]
    # Small random edge crop
    if len(x) >= 12 and rng.random() < 0.50:
        c0 = rng.randint(0, 3)
        c1 = rng.randint(0, 3)
        if len(x) - c0 - c1 >= 8:
            x = x[c0 : len(x) - c1 if c1 > 0 else len(x)]
    # Pose dropout so mobile hands-only inference stays accurate
    if rng.random() < pose_dropout_p:
        x = _zero_pose_columns(x)

    # Camera scale, framing shift, and mild 2D rotation (preserve 0.0 when hand absent)
    l_mask = x[:, 84:85] > 0.5
    r_mask = x[:, 85:86] > 0.5
    if rng.random() < 0.85:
        scale = rng.uniform(0.65, 1.35)
        dx = rng.uniform(-0.12, 0.12)
        dy = rng.uniform(-0.12, 0.12)
        ang = rng.uniform(-0.14, 0.14) if rng.random() < 0.60 else 0.0
        ca, sa = math.cos(ang), math.sin(ang)
        for s_off, mask in ((0, l_mask), (42, r_mask)):
            xs = (x[:, s_off : s_off + 42 : 2] - 0.5) * scale
            ys = (x[:, s_off + 1 : s_off + 42 : 2] - 0.5) * scale
            rx = xs * ca - ys * sa + 0.5 + dx
            ry = xs * sa + ys * ca + 0.5 + dy
            x[:, s_off : s_off + 42 : 2] = np.where(mask, rx, 0.0)
            x[:, s_off + 1 : s_off + 42 : 2] = np.where(mask, ry, 0.0)
        x[:, 89] = np.where(l_mask[:, 0], x[:, 89] * scale, 0.0)
        x[:, 90] = np.where(r_mask[:, 0], x[:, 90] * scale, 0.0)
        x[:, 91] = np.where(l_mask[:, 0], x[:, 91] * scale, 0.0)
        x[:, 92] = np.where(r_mask[:, 0], x[:, 92] * scale, 0.0)
        p_valid = x[:, 111] > 0.5
        x[:, 112] = np.where(p_valid & l_mask[:, 0], x[:, 112] * scale, 0.0)
        x[:, 113] = np.where(p_valid & r_mask[:, 0], x[:, 113] * scale, 0.0)

    # Mild Gaussian coordinate jitter
    if rng.random() < 0.80:
        np_rng = np.random.default_rng(rng.randint(0, 2**31 - 1))
        noise = np_rng.normal(0.0, 0.006, size=(len(x), 84)).astype(np.float32)
        x[:, 0:42] = np.where(l_mask, x[:, 0:42] + noise[:, 0:42], 0.0)
        x[:, 42:84] = np.where(r_mask, x[:, 42:84] + noise[:, 42:84], 0.0)

    # Temporal cutout (2-4 frame brief occlusion / blur)
    if len(x) >= 16 and rng.random() < 0.50:
        w = rng.randint(2, 4)
        s0 = rng.randint(1, len(x) - w - 1)
        if rng.random() < 0.50:
            x[s0 : s0 + w, :86] = 0.0
        else:
            x[s0 : s0 + w, 93:115] = 0.0
    return x


def _stitch_word_clips(
    clips: list[tuple[str, np.ndarray]], rng: random.Random, count: int
) -> tuple[list[str], np.ndarray]:
    chosen = [rng.choice(clips) for _ in range(count)]
    parts: list[np.ndarray] = []
    tokens: list[str] = []
    for i, (tok, seq) in enumerate(chosen):
        tokens.append(tok)
        sub_n = rng.randint(14, 22)
        idx = np.linspace(0, len(seq) - 1, num=sub_n, dtype=int)
        seg = seq[idx]
        if i > 0 and parts:
            prev_last = parts[-1][-1]
            curr_first = seg[0]
            bridge = np.stack(
                [prev_last * (1.0 - a) + curr_first * a for a in (0.25, 0.5, 0.75)],
                axis=0,
            ).astype(np.float32)
            parts.append(bridge)
        parts.append(seg)
    full = np.concatenate(parts, axis=0)
    return tokens, resample_sequence(full, max_frames=64)


def _evaluate_subset(
    manifest: dict[str, Any],
    records: list[ContinuousSignRecord],
    *,
    hands_only: bool,
) -> dict[str, Any]:
    refs: list[str] = []
    hyps: list[str] = []
    raw_matches = 0
    total_edits = 0
    total_ref_tokens = 0
    total_sub = total_del = total_ins = 0
    pred_rows: list[dict[str, Any]] = []

    for rec in records:
        arr = np.asarray(rec.frames, dtype=np.float32)
        if hands_only:
            arr = _zero_pose_columns(arr)
        out = forward_manifest(manifest, arr)
        hyp_en = out["english"] or "Translation uncertain — please repeat or clarify."
        refs.append(rec.english)
        hyps.append(hyp_en)
        if hyp_en.strip().lower() == rec.english.strip().lower():
            raw_matches += 1
        wb = wer_breakdown(rec.glosses, out["ctc_tokens"])
        total_edits += wb.substitutions + wb.deletions + wb.insertions
        total_ref_tokens += wb.reference_length
        total_sub += wb.substitutions
        total_del += wb.deletions
        total_ins += wb.insertions
        pred_rows.append(
            {
                "record_id": rec.record_id,
                "signer_id": rec.signer_id,
                "recording_id": rec.recording_id,
                "signer_id_verified": rec.signer_id_verified,
                "signer_provenance": rec.signer_provenance,
                "glosses_verified": rec.glosses_verified,
                "gloss_provenance": rec.gloss_provenance,
                "reference_english": rec.english,
                "hypothesis_english": hyp_en,
                "seq_confidence": round(out["seq_confidence"], 4),
                "reference_glosses": list(rec.glosses),
                "hypothesis_glosses": out["ctc_tokens"],
                "ctc_confidence": round(out["ctc_confidence"], 4),
            }
        )

    n = max(1, len(refs))
    return {
        "samples": len(refs),
        "exact_sentence_accuracy": raw_matches / n,
        "gloss_wer": (total_edits / total_ref_tokens) if total_ref_tokens else 0.0,
        "substitutions": total_sub,
        "deletions": total_del,
        "insertions": total_ins,
        "bleu4": compute_bleu(refs, hyps),
        "chrf": compute_chrf(refs, hyps),
        "semantic_preservation": evaluate_semantic_preservation(refs, hyps),
        "predictions": pred_rows,
    }


def train_and_export(args: argparse.Namespace) -> int:
    records = load_continuous_jsonl(args.dataset)
    split_report = verify_signer_independent_splits(records)
    if not split_report["leak_free"]:
        print(f"[unverified_splits] {split_report}", file=sys.stderr)
        return 3
    if split_report["unverified_gloss_count"]:
        print(f"[unverified_glosses] {split_report['unverified_gloss_count']} records", file=sys.stderr)
        return 3
    if args.include50 is not None:
        print("[unverified_auxiliary_signers] INCLUDE-50 needs a cross-dataset signer audit before use.", file=sys.stderr)
        return 3
    if not args.dataset_license or any(r.source_dataset in ("", "unknown") for r in records):
        print("[missing_provenance] Supply a dataset license and source_dataset for each record.", file=sys.stderr)
        return 3
    output_paths = (args.manifest_out, args.asset_out, args.report_out, args.pred_out, args.parity_out)
    if len({p.resolve() for p in output_paths}) != len(output_paths):
        print("[output_collision] Output paths must be distinct.", file=sys.stderr)
        return 3
    existing_outputs = [p for p in output_paths if p.exists()]
    if existing_outputs:
        print(f"[output_exists] Refusing to overwrite artifacts: {existing_outputs}", file=sys.stderr)
        return 3

    import torch
    import torch.nn.functional as F

    t_start = time.perf_counter()
    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    rng = random.Random(args.seed)
    dataset_summary = ", ".join(sorted({r.source_dataset for r in records}))

    train_recs = [r for r in records if r.split == "train"]
    val_recs = [r for r in records if r.split == "val"]
    test_recs = [r for r in records if r.split == "test"]
    if not train_recs or not val_recs or not test_recs:
        print(f"[error] Need non-empty train/val/test splits: {split_report}", file=sys.stderr)
        return 4

    inc_clips = {"train": [], "val": [], "test": []}
    print(
        f"[data] {dataset_summary}: train={len(train_recs)} val={len(val_recs)} test={len(test_recs)}",
        flush=True,
    )

    # Train-only canonical normalization statistics over both holistic and hands-only views
    canon_samples = []
    for r in train_recs:
        raw_res = resample_sequence(np.asarray(r.frames, dtype=np.float32), max_frames=args.max_frames)
        canon_samples.append(extract_canonical_features_v2(raw_res))
        canon_samples.append(extract_canonical_features_v2(_zero_pose_columns(raw_res)))
    all_train_canon = np.concatenate(canon_samples, axis=0)
    feat_mean = np.mean(all_train_canon, axis=0).astype(np.float32)
    feat_std = np.std(all_train_canon, axis=0).astype(np.float32)
    feat_std = np.where(feat_std < 1e-4, 1.0, feat_std).astype(np.float32)
    # Preserve binary hand presence (118, 119) & pose_valid (138) masks cleanly.
    for mask_idx in (118, 119, 138):
        feat_mean[mask_idx] = 0.0
        feat_std[mask_idx] = 1.0

    sent_list = sorted({r.english for r in train_recs})
    sent_to_id = {s: i for i, s in enumerate(sent_list)}

    ctc_words = sorted(
        {w for r in train_recs for w in r.glosses}
        | {lbl for lbl, _ in inc_clips["train"]}
    )
    ctc_vocab = [CTC_BLANK] + ctc_words
    ctc_to_id = {w: i for i, w in enumerate(ctc_vocab)}

    en_words = sorted(
        {tok for r in train_recs for tok in tokenize_english_sentence(r.english)}
    )
    en_vocab = [PAD_TOKEN, BOS_TOKEN, EOS_TOKEN, UNK_TOKEN] + en_words
    en_to_id = {w: i for i, w in enumerate(en_vocab)}
    print(
        f"[vocab] ctc_vocab={len(ctc_vocab)} (incl blank), en_vocab={len(en_vocab)}, sent_classes={len(sent_list)}",
        flush=True,
    )

    def prep_seq(seq_115: np.ndarray) -> np.ndarray:
        s = resample_sequence(seq_115, max_frames=args.max_frames)
        c = extract_canonical_features_v2(s)
        return np.clip((c - feat_mean) / feat_std, -6.0, 6.0).astype(np.float32)

    train_encoded = [
        (
            np.asarray(r.frames, dtype=np.float32),
            [ctc_to_id[g] for g in r.glosses if g in ctc_to_id],
            [en_to_id[BOS_TOKEN]]
            + [en_to_id.get(t, en_to_id[UNK_TOKEN]) for t in tokenize_english_sentence(r.english)]
            + [en_to_id[EOS_TOKEN]],
            sent_to_id[r.english],
        )
        for r in train_recs
    ]

    model = build_torch_model(
        ctc_vocab_size=len(ctc_vocab),
        en_vocab_size=len(en_vocab),
        raw_input_dim=MULTIMODAL_FEATURE_DIM,
        feature_transform=FEATURE_TRANSFORM_V2,
        num_sentences=len(sent_list),
        conv_dim=args.conv_dim,
        gru_hidden=args.gru_hidden,
        dropout=args.dropout,
    )
    optimizer = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=5e-4)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=args.epochs)
    ctc_criterion = torch.nn.CTCLoss(blank=0, zero_infinity=True)

    history_train_loss: list[float] = []
    history_val_bleu: list[float] = []
    history_val_acc: list[float] = []
    best_score = -1.0
    best_state: dict[str, Any] | None = None

    def make_batch(items_list):
        seqs = [
            torch.from_numpy(prep_seq(_augment_sequence(s, rng, pose_dropout_p=0.50)))
            for s, _, _, _ in items_list
        ]
        lengths = torch.tensor([len(s) for s in seqs], dtype=torch.long)
        max_t = int(lengths.max().item())
        padded = torch.zeros((len(seqs), max_t, CANONICAL_FEATURE_DIM), dtype=torch.float32)
        for i, s in enumerate(seqs):
            padded[i, : len(s)] = s
        max_l = max(len(t) for _, _, t, _ in items_list)
        tgt = torch.zeros((len(items_list), max_l), dtype=torch.long)
        ctc_tgts: list[int] = []
        ctc_lens: list[int] = []
        sent_ids: list[int] = []
        for i, (_, c_ids, e_ids, s_id) in enumerate(items_list):
            tgt[i, : len(e_ids)] = torch.tensor(e_ids, dtype=torch.long)
            ctc_tgts.extend(c_ids)
            ctc_lens.append(len(c_ids))
            sent_ids.append(s_id)
        return (
            padded,
            lengths,
            tgt,
            torch.tensor(ctc_tgts, dtype=torch.long),
            torch.tensor(ctc_lens, dtype=torch.long),
            torch.tensor(sent_ids, dtype=torch.long),
        )

    for epoch in range(1, args.epochs + 1):
        model.train()
        order = list(range(len(train_encoded)))
        rng.shuffle(order)
        epoch_losses = []
        tf_ratio = max(0.50, 0.90 - 0.40 * (epoch / args.epochs))

        for start in range(0, len(order), args.batch_size):
            batch_items = [train_encoded[i] for i in order[start : start + args.batch_size]]
            x_b, len_b, tgt_b, ctc_flat, ctc_len, sent_b = make_batch(batch_items)

            optimizer.zero_grad()
            enc_out, enc_lens, ctc_logits = model.encode(x_b, len_b)
            log_probs = F.log_softmax(ctc_logits, dim=-1).transpose(0, 1)
            loss_ctc = ctc_criterion(log_probs, ctc_flat, enc_lens, ctc_len)

            dec_logits = model.forward_decoder(enc_out, enc_lens, tgt_b, teacher_forcing=tf_ratio)
            per_sample_seq = F.cross_entropy(
                dec_logits.reshape(-1, len(en_vocab)),
                tgt_b[:, 1:].reshape(-1),
                ignore_index=0,
                label_smoothing=0.12,
                reduction="none",
            ).reshape(tgt_b.shape[0], -1).mean(dim=1)
            if args.negation_weight > 0:
                neg_ids = {
                    en_vocab.index(t)
                    for t in ("not", "no", "never", "cannot", "don't", "can't")
                    if t in en_vocab
                }
                neg_mask = torch.tensor(
                    [any(int(t) in neg_ids for t in row) for row in tgt_b[:, 1:]],
                    dtype=torch.float32,
                )
                loss_seq = (
                    per_sample_seq * (1.0 + args.negation_weight * neg_mask)
                ).mean()
            else:
                loss_seq = per_sample_seq.mean()
            sent_logits = model.pool_cosine_logits(enc_out, enc_lens)
            loss_sent = F.cross_entropy(sent_logits, sent_b, label_smoothing=0.10)
            loss = loss_seq + 0.70 * loss_ctc + args.sent_weight * loss_sent

            # Auxiliary INCLUDE-50 multi-word continuous CTC regularization (train only)
            if inc_clips["train"] and rng.random() < 0.22:
                synth_items = []
                for _ in range(min(8, len(batch_items))):
                    toks, stitched = _stitch_word_clips(inc_clips["train"], rng, rng.randint(2, 3))
                    c_ids = [ctc_to_id[t] for t in toks if t in ctc_to_id]
                    if c_ids:
                        aug_s = _augment_sequence(stitched, rng, pose_dropout_p=1.0)
                        synth_items.append((prep_seq(aug_s), c_ids))
                if synth_items:
                    slens = torch.tensor([len(s) for s, _ in synth_items], dtype=torch.long)
                    spad = torch.zeros((len(synth_items), int(slens.max().item()), CANONICAL_FEATURE_DIM))
                    for i, (s, _) in enumerate(synth_items):
                        spad[i, : len(s)] = torch.from_numpy(s)
                    sc_flat = torch.tensor([c for _, ids in synth_items for c in ids], dtype=torch.long)
                    sc_len = torch.tensor([len(ids) for _, ids in synth_items], dtype=torch.long)
                    _, s_enc_lens, s_ctc_logits = model.encode(spad, slens)
                    s_lp = F.log_softmax(s_ctc_logits, dim=-1).transpose(0, 1)
                    loss_inc_ctc = ctc_criterion(s_lp, sc_flat, s_enc_lens, sc_len)
                    loss = loss + 0.10 * loss_inc_ctc

            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 2.0)
            optimizer.step()
            epoch_losses.append(float(loss.item()))

        scheduler.step()
        mean_loss = float(np.mean(epoch_losses)) if epoch_losses else 0.0
        history_train_loss.append(round(mean_loss, 5))

        if epoch % 10 == 0 or epoch == args.epochs:
            model.eval()
            tmp_manifest = export_model_manifest(
                model,
                model_version=args.model_version,
                feature_mean=feat_mean,
                feature_std=feat_std,
                ctc_vocab=ctc_vocab,
                en_vocab=en_vocab,
                metrics={},
                dataset_summary="temp",
                license_tag=args.dataset_license,
                max_frames=args.max_frames,
                beam_width=args.beam_width,
            )
            val_holistic = _evaluate_subset(tmp_manifest, val_recs, hands_only=False)
            val_hands = _evaluate_subset(tmp_manifest, val_recs, hands_only=True)
            combo = 0.5 * (val_holistic["bleu4"] + val_hands["bleu4"]) + 0.25 * (
                val_holistic["exact_sentence_accuracy"] + val_hands["exact_sentence_accuracy"]
            )
            history_val_bleu.append(round(val_holistic["bleu4"], 4))
            history_val_acc.append(round(val_holistic["exact_sentence_accuracy"], 4))
            print(
                f"Epoch {epoch:3d}/{args.epochs} | loss={mean_loss:.4f} | "
                f"val_holistic(bleu={val_holistic['bleu4']:.4f}, chrf={val_holistic['chrf']:.4f}, "
                f"acc={val_holistic['exact_sentence_accuracy']:.4f}, wer={val_holistic['gloss_wer']:.4f}) | "
                f"val_hands(bleu={val_hands['bleu4']:.4f}, acc={val_hands['exact_sentence_accuracy']:.4f}, wer={val_hands['gloss_wer']:.4f})",
                flush=True,
            )
            if combo > best_score:
                best_score = combo
                best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}

    if best_state is not None:
        model.load_state_dict(best_state)
    model.eval()

    # Final evaluation on strictly unseen test split (Holistic 115-dim and Mobile Hands-Only)
    prelim_manifest = export_model_manifest(
        model,
        model_version=args.model_version,
        feature_mean=feat_mean,
        feature_std=feat_std,
        ctc_vocab=ctc_vocab,
        en_vocab=en_vocab,
        metrics={},
        dataset_summary=dataset_summary,
        license_tag=args.dataset_license,
        max_frames=args.max_frames,
        beam_width=args.beam_width,
    )
    test_holistic = _evaluate_subset(prelim_manifest, test_recs, hands_only=False)
    test_hands = _evaluate_subset(prelim_manifest, test_recs, hands_only=True)
    val_holistic_final = _evaluate_subset(prelim_manifest, val_recs, hands_only=False)
    val_hands_final = _evaluate_subset(prelim_manifest, val_recs, hands_only=True)

    # Evaluate unseen-signer continuous 2-word CTC streams built strictly from INCLUDE-50 `test` clips
    include50_ctc_wer = None
    if inc_clips["test"]:
        tot_edits = 0
        tot_ref = 0
        eval_rng = random.Random(args.seed + 999)
        for _ in range(80):
            toks, stitched = _stitch_word_clips(inc_clips["test"], eval_rng, 2)
            out = forward_manifest(prelim_manifest, stitched)
            wb = wer_breakdown(toks, out["ctc_tokens"])
            tot_edits += wb.substitutions + wb.deletions + wb.insertions
            tot_ref += wb.reference_length
        include50_ctc_wer = tot_edits / max(1, tot_ref)

    # PyTorch <-> Float16 manifest forward parity verification on real test clip
    sample_rec = test_recs[0]
    sample_raw = np.asarray(sample_rec.frames, dtype=np.float32)
    sample_norm = torch.from_numpy(prep_seq(sample_raw)).unsqueeze(0)
    with torch.no_grad():
        enc_t, enc_l, _ = model.encode(sample_norm, torch.tensor([sample_norm.size(1)]))
        h_mean_t = enc_t[0, : enc_l[0]].mean(dim=0).numpy()
    np_out = forward_manifest(prelim_manifest, sample_raw)
    parity_diff = float(np.max(np.abs(h_mean_t[:8] - np.asarray(np_out["enc_mean_head"]))))

    trained_at = datetime.now(timezone.utc).isoformat()
    metrics_payload = {
        "train_samples": len(train_recs),
        "val_samples": len(val_recs),
        "test_samples": len(test_recs),
        "ctc_vocab_size": len(ctc_vocab),
        "en_vocab_size": len(en_vocab),
        "feature_transform": FEATURE_TRANSFORM_V2,
        "beam_width": args.beam_width,
        "test_holistic_bleu4": round(test_holistic["bleu4"], 4),
        "test_holistic_chrf": round(test_holistic["chrf"], 4),
        "test_holistic_exact_acc": round(test_holistic["exact_sentence_accuracy"], 4),
        "test_holistic_gloss_wer": round(test_holistic["gloss_wer"], 4),
        "test_hands_only_bleu4": round(test_hands["bleu4"], 4),
        "test_hands_only_chrf": round(test_hands["chrf"], 4),
        "test_hands_only_exact_acc": round(test_hands["exact_sentence_accuracy"], 4),
        "test_hands_only_gloss_wer": round(test_hands["gloss_wer"], 4),
        "val_holistic_bleu4": round(val_holistic_final["bleu4"], 4),
        "val_holistic_exact_acc": round(val_holistic_final["exact_sentence_accuracy"], 4),
        "val_hands_only_bleu4": round(val_hands_final["bleu4"], 4),
        "val_hands_only_exact_acc": round(val_hands_final["exact_sentence_accuracy"], 4),
        "include50_unseen_signer_2word_ctc_wer": (
            round(include50_ctc_wer, 4) if include50_ctc_wer is not None else None
        ),
        "semantic_preservation_holistic": test_holistic["semantic_preservation"],
        "semantic_preservation_hands_only": test_hands["semantic_preservation"],
        "f16_encoder_parity_max_diff": parity_diff,
        "trained_at": trained_at,
        "training_seconds": round(time.perf_counter() - t_start, 2),
    }

    final_manifest = export_model_manifest(
        model,
        model_version=args.model_version,
        feature_mean=feat_mean,
        feature_std=feat_std,
        ctc_vocab=ctc_vocab,
        en_vocab=en_vocab,
        metrics=metrics_payload,
        dataset_summary=dataset_summary,
        license_tag=args.dataset_license,
        max_frames=args.max_frames,
        beam_width=args.beam_width,
    )

    for out_path in (args.manifest_out, args.asset_out):
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with out_path.open("x", encoding="utf-8") as fh:
            json.dump(final_manifest, fh)

    args.pred_out.parent.mkdir(parents=True, exist_ok=True)
    with args.pred_out.open("x", encoding="utf-8") as fh:
        for row in test_hands["predictions"]:
            fh.write(json.dumps(row) + "\n")

    args.report_out.parent.mkdir(parents=True, exist_ok=True)
    report_payload = {
        "experiment_id": "isl-continuous-translator",
        "format_version": final_manifest["format_version"],
        "model_version": args.model_version,
        "feature_schema": "isl-multimodal-holistic-v1",
        "feature_transform": FEATURE_TRANSFORM_V2,
        "data_is_synthetic": None,
        "dataset_source": final_manifest["dataset"],
        "license": args.dataset_license,
        "trained_at": trained_at,
        "model_bytes": args.asset_out.stat().st_size,
        "split": {
            "strategy": "declared_signer_and_recording_isolation",
            "train_samples": len(train_recs),
            "val_samples": len(val_recs),
            "test_samples": len(test_recs),
        },
        "metrics": metrics_payload,
        "accuracy": None,
        "macro_f1": None,
        "classes": [],
        "confusion_matrix": [],
        "history": {
            "train_loss": history_train_loss,
            "val_holistic_bleu4": history_val_bleu,
            "val_holistic_exact_acc": history_val_acc,
        },
    }
    with args.report_out.open("x", encoding="utf-8") as fh:
        json.dump(report_payload, fh, indent=2)

    # Cross-language parity fixture (unseen test recordings: holistic, hands-only, >64 resampled)
    parity_cases = []
    stretched_arr = np.asarray(test_recs[0].frames, dtype=np.float32)
    stretched_idx = np.linspace(0, len(stretched_arr) - 1, num=78, dtype=int)
    stretched_78 = stretched_arr[stretched_idx]
    for name_suffix, arr_case in [
        (f"{test_recs[0].record_id}_holistic", np.asarray(test_recs[0].frames, dtype=np.float32)),
        (f"{test_recs[min(1, len(test_recs) - 1)].record_id}_hands", _zero_pose_columns(np.asarray(test_recs[min(1, len(test_recs) - 1)].frames, dtype=np.float32))),
        (f"{test_recs[min(2, len(test_recs) - 1)].record_id}_holistic", np.asarray(test_recs[min(2, len(test_recs) - 1)].frames, dtype=np.float32)),
        (f"{test_recs[0].record_id}_resample78_hands", _zero_pose_columns(stretched_78)),
    ]:
        out = forward_manifest(final_manifest, arr_case)
        parity_cases.append(
            {
                "name": name_suffix,
                "frames": [[round(float(v), 5) for v in row] for row in arr_case.tolist()],
                "expected": out,
            }
        )
    args.parity_out.parent.mkdir(parents=True, exist_ok=True)
    with args.parity_out.open("x", encoding="utf-8") as fh:
        json.dump({"cases": parity_cases}, fh, indent=2)

    print("=== FINAL CONTINUOUS ISL TEST REPORT ===")
    print(json.dumps(metrics_payload, indent=2))
    print(f"Bundle size: {args.asset_out.stat().st_size / 1024 / 1024:.2f} MiB -> {args.asset_out}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate & train continuous ISL translator.")
    parser.add_argument("--dataset", type=Path, default=DEFAULT_DATASET)
    parser.add_argument("--include50", type=Path, default=None)
    parser.add_argument("--manifest-out", type=Path, default=DEFAULT_MANIFEST_OUT)
    parser.add_argument("--asset-out", type=Path, default=DEFAULT_ASSET_OUT)
    parser.add_argument("--report-out", type=Path, default=DEFAULT_REPORT_OUT)
    parser.add_argument("--pred-out", type=Path, default=DEFAULT_PRED_OUT)
    parser.add_argument("--parity-out", type=Path, default=DEFAULT_PARITY_OUT)
    parser.add_argument("--model-version", default="isl-continuous-translator-v1")
    parser.add_argument("--dataset-license", help="Verified license for the selected dataset")
    parser.add_argument("--train", action="store_true")
    parser.add_argument("--epochs", type=int, default=160)
    parser.add_argument("--batch-size", type=int, default=16)
    parser.add_argument("--lr", type=float, default=1.6e-3)
    parser.add_argument("--conv-dim", type=int, default=128)
    parser.add_argument("--gru-hidden", type=int, default=128)
    parser.add_argument("--dropout", type=float, default=0.28)
    parser.add_argument("--sent-weight", type=float, default=0.7)
    parser.add_argument("--negation-weight", type=float, default=0.0)
    parser.add_argument("--beam-width", type=int, default=4)
    parser.add_argument("--max-frames", type=int, default=64)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()

    if not args.dataset.is_file():
        print(
            f"[no_dataset] Continuous ISL dataset missing at {args.dataset}. "
            "Approve and download ISLTranslate / iSign / ISL-CSLTR first; "
            "no fake weights generated.",
            file=sys.stderr,
        )
        return 2

    if not args.train:
        records = load_continuous_jsonl(args.dataset)
        split_report = verify_signer_independent_splits(records)
        if not split_report["leak_free"]:
            print(f"[unverified_splits] {split_report}", file=sys.stderr)
            return 3
        if split_report["unverified_gloss_count"]:
            print(f"[unverified_glosses] {split_report['unverified_gloss_count']} records", file=sys.stderr)
            return 3
        print(
            f"[validated] {len(records)} continuous ISL records "
            f"(train={split_report['counts']['train']}, "
            f"val={split_report['counts']['val']}, "
            f"test={split_report['counts']['test']})."
        )
        return 0

    return train_and_export(args)


if __name__ == "__main__":
    raise SystemExit(main())
