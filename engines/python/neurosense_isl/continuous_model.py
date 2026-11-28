"""Continuous ISL-to-English Neural Translator (`ContinuousIslNet`).

Architecture (`isl-continuous-translator-v1`):
- Input: `(T, 115)` `isl-multimodal-holistic-v1` sequences, deterministically
  resampled to `<= max_frames` (`64`) and optionally lifted into `142`-dim
  camera/scale-invariant + velocity features (`isl-canonical-v2`), standardized
  by train-only mean/std.
- Temporal Stem:
  - `Conv1d(D_in -> C, kernel=5, padding=2)` + `LayerNorm(C)` + `GELU(tanh)`
  - `Conv1d(C -> C, kernel=3, stride=2, padding=1)` + `LayerNorm(C)` + `GELU(tanh)`
- Sequence Context Encoder:
  - 1-layer Bidirectional `GRU(C -> H * 2)` + optional `LayerNorm(2H)`
- Dual Continuous Heads (+ training-only cosine sentence contrastive head):
  1. `CTC` Head (`Linear(2H -> V_ctc)`): frame-aligned continuous ISL gloss/word decoding (`blank=0`).
  2. Bahdanau Attention `GRU` English Seq2Seq Decoder (length-normalized beam search):
     auto-regressively generates English translation tokens `<bos> .. <eos>`.

Supports PyTorch CPU training + IEEE-754 float16 base64 JSON export + exact NumPy
reference inference (`forward_manifest`) for cross-language parity with Dart.
"""

from __future__ import annotations

import base64
import math
import re
from typing import Any, Sequence

import numpy as np

from neurosense_isl.multimodal_features import MULTIMODAL_FEATURE_DIM

PAD_TOKEN = "<pad>"
BOS_TOKEN = "<bos>"
EOS_TOKEN = "<eos>"
UNK_TOKEN = "<unk>"
CTC_BLANK = "<blank>"

MODEL_FORMAT_VERSION = "isl-continuous-seq2seq-ctc-v1"
FEATURE_TRANSFORM_RAW = "raw-115"
FEATURE_TRANSFORM_V2 = "isl-canonical-v2"
CANONICAL_FEATURE_DIM = 142
_FINGERTIP_NON_WRIST_INDICES = (3, 7, 11, 15, 19)  # Landmarks 4, 8, 12, 16, 20


def gelu_tanh_np(x: np.ndarray) -> np.ndarray:
    c = math.sqrt(2.0 / math.pi)
    return 0.5 * x * (1.0 + np.tanh(c * (x + 0.044715 * (x * x * x))))


def sigmoid_np(x: np.ndarray) -> np.ndarray:
    x_clip = np.clip(x, -40.0, 40.0)
    return 1.0 / (1.0 + np.exp(-x_clip))


def softmax_np(x: np.ndarray, axis: int = -1) -> np.ndarray:
    m = np.max(x, axis=axis, keepdims=True)
    e = np.exp(x - m)
    return e / np.sum(e, axis=axis, keepdims=True)


def log_softmax_np(x: np.ndarray, axis: int = -1) -> np.ndarray:
    m = np.max(x, axis=axis, keepdims=True)
    shifted = x - m
    lse = np.log(np.sum(np.exp(shifted), axis=axis, keepdims=True))
    return shifted - lse


def tokenize_english_sentence(text: str) -> list[str]:
    """Tokenizes normalized English text cleanly into words + terminal punctuation."""
    return re.findall(r"[A-Za-z0-9']+|[.,?!]", text.strip())


def detokenize_english_tokens(tokens: Sequence[str]) -> str:
    """Reconstructs clean punctuated English text from word/punctuation tokens."""
    out: list[str] = []
    for tok in tokens:
        t = tok.strip()
        if not t or t in (PAD_TOKEN, BOS_TOKEN, EOS_TOKEN, UNK_TOKEN):
            continue
        if t in (".", ",", "?", "!") and out:
            out[-1] = out[-1] + t
        else:
            out.append(t)
    text = " ".join(out)
    if text:
        text = text[0].upper() + text[1:]
        text = re.sub(r"\bi\b", "I", text)
    return text


def no_sign_detected(seq: np.ndarray) -> bool:
    """True when no frame carries hand-presence evidence in the 115-dim schema.

    Mirrors the Dart service-boundary guard: without hands there is no linguistic
    input, so the seq2seq decoder must not emit a memorised sentence.
    """
    arr = np.asarray(seq, dtype=np.float32)
    return not any(
        len(frame) > 85 and (float(frame[84]) > 0.5 or float(frame[85]) > 0.5)
        for frame in arr
    )


def resample_sequence(seq: np.ndarray, max_frames: int = 64) -> np.ndarray:
    """Uniformly resamples sequences longer than `max_frames` using exact integer indices."""
    n = len(seq)
    if n <= max_frames or n == 0:
        return seq.astype(np.float32, copy=False)
    if max_frames <= 1:
        return seq[:1].astype(np.float32, copy=False)
    idx = np.array([(i * (n - 1)) // (max_frames - 1) for i in range(max_frames)], dtype=int)
    return seq[idx].astype(np.float32, copy=False)


def _exact_median(values: Sequence[float], default: float) -> float:
    if not values:
        return default
    s = sorted(float(v) for v in values)
    m = len(s) // 2
    if len(s) % 2 == 1:
        return s[m]
    return 0.5 * (s[m - 1] + s[m])


def extract_canonical_features_v2(seq_115: np.ndarray) -> np.ndarray:
    """Extracts 142-dim camera/zoom-invariant + temporal velocity features from `(T, 115)`."""
    x = np.asarray(seq_115, dtype=np.float32)
    t_len = len(x)
    if t_len == 0:
        return np.zeros((0, CANONICAL_FEATURE_DIM), dtype=np.float32)

    out = np.zeros((t_len, CANONICAL_FEATURE_DIM), dtype=np.float32)
    l_pres = [bool(x[t, 84] > 0.5) for t in range(t_len)]
    r_pres = [bool(x[t, 85] > 0.5) for t in range(t_len)]
    p_valid = [bool(x[t, 111] > 0.5) for t in range(t_len)]

    l_scale = np.zeros((t_len,), dtype=np.float32)
    r_scale = np.zeros((t_len,), dtype=np.float32)
    active_wx: list[float] = []
    active_wy: list[float] = []
    active_scales: list[float] = []

    for t in range(t_len):
        if l_pres[t]:
            wx, wy = float(x[t, 0]), float(x[t, 1])
            l_rad = 0.0
            for j in range(1, 21):
                d = math.hypot(float(x[t, j * 2]) - wx, float(x[t, j * 2 + 1]) - wy)
                if d > l_rad:
                    l_rad = d
            sc = max(float(x[t, 89]), 0.45 * l_rad, 0.025)
            l_scale[t] = sc
            active_wx.append(wx)
            active_wy.append(wy)
            active_scales.append(sc)
            for j in range(1, 21):
                dst = (j - 1) * 2
                out[t, dst] = (float(x[t, j * 2]) - wx) / sc
                out[t, dst + 1] = (float(x[t, j * 2 + 1]) - wy) / sc

        if r_pres[t]:
            wx, wy = float(x[t, 42]), float(x[t, 43])
            r_rad = 0.0
            for j in range(1, 21):
                d = math.hypot(float(x[t, 42 + j * 2]) - wx, float(x[t, 42 + j * 2 + 1]) - wy)
                if d > r_rad:
                    r_rad = d
            sc = max(float(x[t, 90]), 0.45 * r_rad, 0.025)
            r_scale[t] = sc
            active_wx.append(wx)
            active_wy.append(wy)
            active_scales.append(sc)
            for j in range(1, 21):
                dst = 40 + (j - 1) * 2
                out[t, dst] = (float(x[t, 42 + j * 2]) - wx) / sc
                out[t, dst + 1] = (float(x[t, 42 + j * 2 + 1]) - wy) / sc

    if active_wx:
        cx = sum(active_wx) / len(active_wx)
        cy = sum(active_wy) / len(active_wy)
        utt_sc = max(_exact_median(active_scales, 0.1), 0.03)
    else:
        cx, cy, utt_sc = 0.5, 0.5, 0.1

    for t in range(t_len):
        lp = l_pres[t]
        rp = r_pres[t]
        both = lp and rp
        if lp:
            out[t, 80] = (float(x[t, 0]) - cx) / utt_sc
            out[t, 81] = (float(x[t, 1]) - cy) / utt_sc
            out[t, 114] = math.log(float(l_scale[t]) / utt_sc)
            out[t, 116] = float(x[t, 91]) / float(l_scale[t])
        if rp:
            out[t, 82] = (float(x[t, 42]) - cx) / utt_sc
            out[t, 83] = (float(x[t, 43]) - cy) / utt_sc
            out[t, 115] = math.log(float(r_scale[t]) / utt_sc)
            out[t, 117] = float(x[t, 92]) / float(r_scale[t])
        if both:
            dx = (float(x[t, 42]) - float(x[t, 0])) / utt_sc
            dy = (float(x[t, 43]) - float(x[t, 1])) / utt_sc
            out[t, 84] = dx
            out[t, 85] = dy
            out[t, 86] = math.hypot(dx, dy)

        if t > 0:
            if lp and l_pres[t - 1]:
                out[t, 87] = out[t, 80] - out[t - 1, 80]
                out[t, 88] = out[t, 81] - out[t - 1, 81]
                for k_i, tip_idx in enumerate(_FINGERTIP_NON_WRIST_INDICES):
                    src = tip_idx * 2
                    dst = 94 + k_i * 2
                    out[t, dst] = out[t, src] - out[t - 1, src]
                    out[t, dst + 1] = out[t, src + 1] - out[t - 1, src + 1]
            if rp and r_pres[t - 1]:
                out[t, 89] = out[t, 82] - out[t - 1, 82]
                out[t, 90] = out[t, 83] - out[t - 1, 83]
                for k_i, tip_idx in enumerate(_FINGERTIP_NON_WRIST_INDICES):
                    src = 40 + tip_idx * 2
                    dst = 104 + k_i * 2
                    out[t, dst] = out[t, src] - out[t - 1, src]
                    out[t, dst + 1] = out[t, src + 1] - out[t - 1, src + 1]
            if both and l_pres[t - 1] and r_pres[t - 1]:
                out[t, 91] = out[t, 84] - out[t - 1, 84]
                out[t, 92] = out[t, 85] - out[t - 1, 85]
                out[t, 93] = out[t, 86] - out[t - 1, 86]

        out[t, 118] = float(x[t, 84])
        out[t, 119] = float(x[t, 85])
        out[t, 120:139] = x[t, 93:112]
        if p_valid[t] and lp:
            out[t, 139] = float(x[t, 112]) / utt_sc
        if p_valid[t] and rp:
            out[t, 140] = float(x[t, 113]) / utt_sc
        out[t, 141] = float(x[t, 114]) / utt_sc

    return out


def pack_f16_tensor(arr: np.ndarray) -> dict[str, Any]:
    f16 = np.ascontiguousarray(arr.astype(np.float16))
    return {
        "shape": list(f16.shape),
        "dtype": "float16_b64",
        "data": base64.b64encode(f16.tobytes(order="C")).decode("ascii"),
    }


def unpack_f16_tensor(entry: dict[str, Any]) -> np.ndarray:
    raw = base64.b64decode(entry["data"])
    arr = np.frombuffer(raw, dtype=np.float16).reshape(tuple(entry["shape"]))
    return arr.astype(np.float32)


def _import_torch():
    import torch
    import torch.nn as nn
    import torch.nn.functional as F

    return torch, nn, F


def build_torch_model(
    *,
    ctc_vocab_size: int,
    en_vocab_size: int,
    raw_input_dim: int = MULTIMODAL_FEATURE_DIM,
    feature_transform: str = FEATURE_TRANSFORM_V2,
    num_sentences: int = 0,
    conv_dim: int = 128,
    gru_hidden: int = 128,
    attn_dim: int = 96,
    emb_dim: int = 64,
    dec_dim: int = 160,
    dropout: float = 0.28,
):
    torch, nn, F = _import_torch()
    enc_input_dim = CANONICAL_FEATURE_DIM if feature_transform == FEATURE_TRANSFORM_V2 else raw_input_dim

    class ContinuousIslNet(nn.Module):
        def __init__(self) -> None:
            super().__init__()
            self.raw_input_dim = raw_input_dim
            self.feature_transform = feature_transform
            self.input_dim = enc_input_dim
            self.conv_dim = conv_dim
            self.gru_hidden = gru_hidden
            self.enc_dim = gru_hidden * 2
            self.attn_dim = attn_dim
            self.emb_dim = emb_dim
            self.dec_dim = dec_dim
            self.num_sentences = num_sentences

            self.conv1 = nn.Conv1d(enc_input_dim, conv_dim, kernel_size=5, stride=1, padding=2)
            self.norm1 = nn.LayerNorm(conv_dim, eps=1e-5)
            self.conv2 = nn.Conv1d(conv_dim, conv_dim, kernel_size=3, stride=2, padding=1)
            self.norm2 = nn.LayerNorm(conv_dim, eps=1e-5)
            self.act = nn.GELU(approximate="tanh")
            self.drop = nn.Dropout(dropout)

            self.bigru = nn.GRU(
                input_size=conv_dim,
                hidden_size=gru_hidden,
                num_layers=1,
                batch_first=True,
                bidirectional=True,
            )
            self.enc_norm = nn.LayerNorm(self.enc_dim, eps=1e-5)

            self.ctc_head = nn.Linear(self.enc_dim, ctc_vocab_size)
            self.sent_head = (
                nn.Linear(self.enc_dim * 2, num_sentences) if num_sentences > 0 else None
            )

            # Bahdanau Attention + GRU English Decoder
            self.tok_emb = nn.Embedding(en_vocab_size, emb_dim, padding_idx=0)
            self.dec_init = nn.Linear(self.enc_dim, dec_dim)
            self.enc_key = nn.Linear(self.enc_dim, attn_dim)
            self.dec_query = nn.Linear(dec_dim, attn_dim)
            self.attn_v = nn.Parameter(torch.empty(attn_dim))
            nn.init.uniform_(self.attn_v, -0.05, 0.05)

            self.dec_gru = nn.GRUCell(emb_dim + self.enc_dim, dec_dim)
            self.out_proj = nn.Linear(dec_dim + self.enc_dim + emb_dim, dec_dim)
            self.out_vocab = nn.Linear(dec_dim, en_vocab_size)

        def encode(self, x: "torch.Tensor", lengths: "torch.Tensor"):
            # x: (B, T, D_in)
            h = x.transpose(1, 2)
            h = self.conv1(h).transpose(1, 2)
            h = self.act(self.norm1(h))
            h = self.drop(h)

            h = h.transpose(1, 2)
            h = self.conv2(h).transpose(1, 2)
            h = self.act(self.norm2(h))
            h = self.drop(h)

            enc_lens = torch.clamp((lengths + 1) // 2, min=1, max=h.size(1))
            packed = nn.utils.rnn.pack_padded_sequence(
                h, enc_lens.cpu(), batch_first=True, enforce_sorted=False
            )
            packed_out, _ = self.bigru(packed)
            enc_out, _ = nn.utils.rnn.pad_packed_sequence(
                packed_out, batch_first=True, total_length=h.size(1)
            )
            enc_out = self.enc_norm(enc_out)
            ctc_logits = self.ctc_head(self.drop(enc_out))
            return enc_out, enc_lens, ctc_logits

        def pool_cosine_logits(
            self,
            enc_out: "torch.Tensor",
            enc_lens: "torch.Tensor",
            scale: float = 16.0,
        ):
            if self.sent_head is None:
                raise RuntimeError("sent_head is not configured")
            max_t = enc_out.size(1)
            mask = (
                torch.arange(max_t, device=enc_out.device).unsqueeze(0)
                < enc_lens.unsqueeze(1)
            ).unsqueeze(-1)
            mask_f = mask.float()
            h_mean = (enc_out * mask_f).sum(dim=1) / torch.clamp(mask_f.sum(dim=1), min=1.0)
            h_max = enc_out.masked_fill(~mask, -1e4).max(dim=1).values
            pooled = F.normalize(torch.cat([h_mean, h_max], dim=-1), dim=-1)
            w_norm = F.normalize(self.sent_head.weight, dim=-1)
            return scale * (pooled @ w_norm.T) + self.sent_head.bias

        def forward_decoder(
            self,
            enc_out: "torch.Tensor",
            enc_lens: "torch.Tensor",
            target_ids: "torch.Tensor",
            *,
            teacher_forcing: float = 0.85,
        ):
            bsz, tgt_len = target_ids.shape
            max_t = enc_out.size(1)
            mask = (
                torch.arange(max_t, device=enc_out.device).unsqueeze(0)
                < enc_lens.unsqueeze(1)
            )

            mask_f = mask.unsqueeze(-1).float()
            h_mean = (enc_out * mask_f).sum(dim=1) / torch.clamp(mask_f.sum(dim=1), min=1.0)
            s = torch.tanh(self.dec_init(h_mean))
            keys = self.enc_key(enc_out)

            logits_steps = []
            prev_tok = target_ids[:, 0]
            for step in range(1, tgt_len):
                emb = self.drop(self.tok_emb(prev_tok))
                query = self.dec_query(s).unsqueeze(1)
                energy = torch.matmul(torch.tanh(query + keys), self.attn_v)
                energy = energy.masked_fill(~mask, -1e4)
                alpha = F.softmax(energy, dim=-1).unsqueeze(-1)
                ctx = (alpha * enc_out).sum(dim=1)

                s = self.dec_gru(torch.cat([emb, ctx], dim=-1), s)
                out_h = torch.tanh(self.out_proj(self.drop(torch.cat([s, ctx, emb], dim=-1))))
                step_logits = self.out_vocab(self.drop(out_h))
                logits_steps.append(step_logits)

                if self.training and torch.rand(1).item() < teacher_forcing:
                    prev_tok = target_ids[:, step]
                else:
                    prev_tok = step_logits.argmax(dim=-1)

            return torch.stack(logits_steps, dim=1)

    return ContinuousIslNet()


def export_model_manifest(
    model,
    *,
    feature_mean: np.ndarray,
    feature_std: np.ndarray,
    ctc_vocab: Sequence[str],
    en_vocab: Sequence[str],
    metrics: dict[str, Any],
    dataset_summary: str,
    license_tag: str,
    model_version: str = "isl-continuous-translator-v1",
    max_frames: int = 64,
    max_decode_len: int = 16,
    beam_width: int = 4,
) -> dict[str, Any]:
    # Omit training-only auxiliary `sent_head` parameters from runtime bundle.
    state = {
        k: v.detach().cpu().numpy()
        for k, v in model.state_dict().items()
        if not k.startswith("sent_head.")
    }
    weights = {name: pack_f16_tensor(arr) for name, arr in state.items()}
    return {
        "format_version": MODEL_FORMAT_VERSION,
        "model_version": model_version,
        "feature_schema": "isl-multimodal-holistic-v1",
        "feature_transform": getattr(model, "feature_transform", FEATURE_TRANSFORM_RAW),
        "raw_input_dim": int(getattr(model, "raw_input_dim", MULTIMODAL_FEATURE_DIM)),
        "input_dim": int(model.input_dim),
        "max_frames": int(max_frames),
        "max_decode_len": int(max_decode_len),
        "beam_width": int(beam_width),
        "dims": {
            "conv_dim": int(model.conv_dim),
            "gru_hidden": int(model.gru_hidden),
            "enc_dim": int(model.enc_dim),
            "attn_dim": int(model.attn_dim),
            "emb_dim": int(model.emb_dim),
            "dec_dim": int(model.dec_dim),
        },
        "normalization": {
            "mean": [round(float(x), 6) for x in feature_mean.tolist()],
            "std": [round(float(x), 6) for x in feature_std.tolist()],
            "clip": 6.0,
        },
        "ctc_vocab": list(ctc_vocab),
        "en_vocab": list(en_vocab),
        "dataset": dataset_summary,
        "license": license_tag,
        # Honest scope: the corpus contains only 100 ISL-CSLTR everyday
        # sentences. No medical signs are present, so "medical" must not be
        # advertised as a supported domain.
        "supported_domains": ["everyday", "communication"],
        "metrics": metrics,
        "weights": weights,
    }


def _conv1d_np(x: np.ndarray, weight: np.ndarray, bias: np.ndarray, *, stride: int, padding: int) -> np.ndarray:
    _, c_in = x.shape
    c_out, _, k = weight.shape
    padded = np.pad(x, ((padding, padding), (0, 0)), mode="constant")
    t_out = (len(padded) - k) // stride + 1
    out = np.empty((t_out, c_out), dtype=np.float32)
    w_flat = weight.reshape(c_out, c_in * k)
    for t in range(t_out):
        s = t * stride
        patch = padded[s : s + k, :].T.reshape(-1)
        out[t] = w_flat @ patch + bias
    return out


def _layernorm_np(x: np.ndarray, gamma: np.ndarray, beta: np.ndarray, eps: float = 1e-5) -> np.ndarray:
    mean = np.mean(x, axis=-1, keepdims=True)
    var = np.mean((x - mean) ** 2, axis=-1, keepdims=True)
    return ((x - mean) / np.sqrt(var + eps)) * gamma + beta


def _gru_direction_np(
    x: np.ndarray,
    w_ih: np.ndarray,
    w_hh: np.ndarray,
    b_ih: np.ndarray,
    b_hh: np.ndarray,
    *,
    reverse: bool = False,
) -> np.ndarray:
    t_len = len(x)
    hidden = w_hh.shape[1]
    h = np.zeros((hidden,), dtype=np.float32)
    outs = np.empty((t_len, hidden), dtype=np.float32)
    indices = range(t_len - 1, -1, -1) if reverse else range(t_len)
    for idx in indices:
        gi = w_ih @ x[idx] + b_ih
        gh = w_hh @ h + b_hh
        r = sigmoid_np(gi[:hidden] + gh[:hidden])
        z = sigmoid_np(gi[hidden : 2 * hidden] + gh[hidden : 2 * hidden])
        n = np.tanh(gi[2 * hidden :] + r * gh[2 * hidden :])
        h = (1.0 - z) * n + z * h
        outs[idx] = h
    return outs


def forward_manifest(manifest: dict[str, Any], raw_seq: np.ndarray) -> dict[str, Any]:
    """Runs exact Float16-dequantized NumPy inference matching the Dart runtime."""
    arr = np.asarray(raw_seq, dtype=np.float32)
    if len(arr) == 0:
        return {
            "english": "",
            "decoded_tokens": [],
            "seq_confidence": 0.0,
            "ctc_tokens": [],
            "ctc_confidence": 0.0,
            "enc_mean_head": [],
            "first_step_logits_head": [],
        }

    w = {k: unpack_f16_tensor(v) for k, v in manifest["weights"].items()}
    norm = manifest["normalization"]
    mean = np.asarray(norm["mean"], dtype=np.float32)
    std = np.asarray(norm["std"], dtype=np.float32)
    clip = float(norm.get("clip", 6.0))
    max_frames = int(manifest.get("max_frames", 64))
    max_decode_len = int(manifest.get("max_decode_len", 16))
    beam_width = max(1, int(manifest.get("beam_width", 1)))
    feat_transform = str(manifest.get("feature_transform", FEATURE_TRANSFORM_RAW))
    ctc_vocab: list[str] = manifest["ctc_vocab"]
    en_vocab: list[str] = manifest["en_vocab"]

    seq = resample_sequence(arr, max_frames=max_frames)
    if feat_transform == FEATURE_TRANSFORM_V2:
        seq = extract_canonical_features_v2(seq)
    x = np.clip((seq - mean) / std, -clip, clip)

    h = _conv1d_np(x, w["conv1.weight"], w["conv1.bias"], stride=1, padding=2)
    h = gelu_tanh_np(_layernorm_np(h, w["norm1.weight"], w["norm1.bias"]))
    h = _conv1d_np(h, w["conv2.weight"], w["conv2.bias"], stride=2, padding=1)
    h = gelu_tanh_np(_layernorm_np(h, w["norm2.weight"], w["norm2.bias"]))

    fwd = _gru_direction_np(
        h,
        w["bigru.weight_ih_l0"],
        w["bigru.weight_hh_l0"],
        w["bigru.bias_ih_l0"],
        w["bigru.bias_hh_l0"],
        reverse=False,
    )
    bwd = _gru_direction_np(
        h,
        w["bigru.weight_ih_l0_reverse"],
        w["bigru.weight_hh_l0_reverse"],
        w["bigru.bias_ih_l0_reverse"],
        w["bigru.bias_hh_l0_reverse"],
        reverse=True,
    )
    enc = np.concatenate([fwd, bwd], axis=-1)
    if "enc_norm.weight" in w and "enc_norm.bias" in w:
        enc = _layernorm_np(enc, w["enc_norm.weight"], w["enc_norm.bias"])

    ctc_logits = enc @ w["ctc_head.weight"].T + w["ctc_head.bias"]
    ctc_probs = softmax_np(ctc_logits, axis=-1)
    ctc_ids = np.argmax(ctc_probs, axis=-1)

    tokens: list[str] = []
    peak_probs: list[float] = []
    prev_id = -1
    for t in range(len(ctc_ids)):
        idx = int(ctc_ids[t])
        p = float(ctc_probs[t, idx])
        if idx != 0 and idx != prev_id:
            tokens.append(ctc_vocab[idx])
            peak_probs.append(p)
        elif idx != 0 and idx == prev_id and peak_probs:
            peak_probs[-1] = max(peak_probs[-1], p)
        prev_id = idx
    ctc_conf = float(np.mean(peak_probs)) if peak_probs else 0.0

    # Seq2Seq Bahdanau Attention Decoder (Beam Search with length penalty alpha=0.7)
    h_mean = np.mean(enc, axis=0)
    s0 = np.tanh(w["dec_init.weight"] @ h_mean + w["dec_init.bias"])
    keys = enc @ w["enc_key.weight"].T + w["enc_key.bias"]
    tok_emb = w["tok_emb.weight"]
    attn_v = w["attn_v"]

    bos_id = en_vocab.index(BOS_TOKEN)
    eos_id = en_vocab.index(EOS_TOKEN)
    dec_hidden = w["dec_gru.weight_hh"].shape[1]

    def _dec_step(prev_tok_id: int, state_s: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        emb = tok_emb[prev_tok_id]
        query = w["dec_query.weight"] @ state_s + w["dec_query.bias"]
        energy = np.tanh(keys + query[None, :]) @ attn_v
        alpha = softmax_np(energy, axis=-1)
        ctx = alpha @ enc

        dec_in = np.concatenate([emb, ctx], axis=0)
        gi = w["dec_gru.weight_ih"] @ dec_in + w["dec_gru.bias_ih"]
        gh = w["dec_gru.weight_hh"] @ state_s + w["dec_gru.bias_hh"]
        r = sigmoid_np(gi[:dec_hidden] + gh[:dec_hidden])
        z = sigmoid_np(gi[dec_hidden : 2 * dec_hidden] + gh[dec_hidden : 2 * dec_hidden])
        n = np.tanh(gi[2 * dec_hidden :] + r * gh[2 * dec_hidden :])
        next_s = (1.0 - z) * n + z * state_s

        proj_in = np.concatenate([next_s, ctx, emb], axis=0)
        out_h = np.tanh(w["out_proj.weight"] @ proj_in + w["out_proj.bias"])
        logits = w["out_vocab.weight"] @ out_h + w["out_vocab.bias"]
        return logits, next_s

    first_step_logits: list[float] = []
    beams: list[tuple[float, list[int], np.ndarray, bool]] = [(0.0, [bos_id], s0, False)]

    for step in range(max_decode_len):
        candidates: list[tuple[float, list[int], np.ndarray, bool]] = []
        for beam_idx, (score, seq_ids, state_s, done) in enumerate(beams):
            if done:
                candidates.append((score, seq_ids, state_s, True))
                continue
            logits, next_s = _dec_step(seq_ids[-1], state_s)
            if step == 0 and beam_idx == 0:
                first_step_logits = [float(v) for v in logits[:12]]
            lp = log_softmax_np(logits, axis=-1)
            k = min(beam_width, len(lp))
            top_ids = np.argsort(-lp, kind="stable")[:k]
            for tid_raw in top_ids:
                tid = int(tid_raw)
                cand_score = score + float(lp[tid])
                candidates.append((cand_score, seq_ids + [tid], next_s, tid == eos_id))

        candidates.sort(key=lambda item: item[0] / (len(item[1]) ** 0.7), reverse=True)
        beams = candidates[:beam_width]
        if all(b[3] for b in beams):
            break

    best_score, best_seq_ids, _, _ = beams[0]
    decoded_tokens = [en_vocab[tid] for tid in best_seq_ids[1:] if tid != eos_id]
    seq_conf = math.exp(best_score / max(1, len(decoded_tokens) + 1))
    english = detokenize_english_tokens(decoded_tokens)

    return {
        "english": english,
        "decoded_tokens": decoded_tokens,
        "seq_confidence": float(seq_conf),
        "ctc_tokens": tokens,
        "ctc_confidence": ctc_conf,
        "enc_mean_head": [float(v) for v in h_mean[:8]],
        "first_step_logits_head": first_step_logits,
    }
