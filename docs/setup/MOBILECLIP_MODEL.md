# MobileCLIP-S2 Open-Vocabulary Vision Model (MindPicture)

MindPicture uses Apple's **MobileCLIP-S2** image encoder (`mobileclip_s2_image.tflite`)
paired with an offline-compiled open-vocabulary text embedding index
(`mindpicture_vocab_index_v1.json`) for on-device zero-shot everyday object recognition.

## Pinned Model Artifact & Checksum

- **Upstream Repository:** `plainhub/mobileclip-s2-tflite` (Apple `MobileCLIP-S2`)
- **License:** Apache License 2.0
- **Destination Path:** `apps/flutter_app/assets/models/mobileclip_s2_image.tflite` (git-ignored binary)
- **Exact Size:** `144,120,668` bytes (`137.44 MiB`)
- **Pinned SHA-256:** `9190906f0af7c7da7fb64635332d739ace538a0421aacda912a8abe2f946c027`

## Tensor Specification (Verified via `ai_edge_litert`)

- **Image Encoder (`mobileclip_s2_image.tflite`):**
  - **Signature:** `serving_default`
  - **Input (`serving_default_args_0:0`):** `[1, 3, 256, 256]` `float32` in **NCHW (channels-first)** layout:
    - Channel `0` (`R`), channel `1` (`G`), channel `2` (`B`)
    - Pixel values scaled strictly to **`0.0 .. 1.0`** (`pixel / 255.0`). Do **not** apply CLIP or ImageNet mean/std subtraction; empirical verification confirmed `0..1` preserves image-text cosine alignment while mean/std breaks it.
  - **Output (`StatefulPartitionedCall:0`):** `[1, 512]` `float32` unnormalized image embedding (must be L2-normalized prior to cosine dot-product against the vocabulary index).
- **Text Encoder (`mobileclip_s2_text.tflite`, offline build-time only):**
  - **Input (`serving_default_args_0:0`):** `[1, 77]` `int64` OpenCLIP BPE token IDs (`<start_of_text>` = `49406`, `<end_of_text>` = `49407`, `0`-padded after `<end_of_text>`).
  - **Output (`StatefulPartitionedCall:0`):** `[1, 512]` `float32` text embedding.

## Verification

```bash
sha256sum apps/flutter_app/assets/models/mobileclip_s2_image.tflite
stat -c%s apps/flutter_app/assets/models/mobileclip_s2_image.tflite
```

## Regenerating the Open-Vocabulary Index (`mindpicture_vocab_index_v1.json`)

The text encoder does not need to ship inside the mobile APK. Instead,
`scripts/build_open_vocab_index.py` encodes the curated everyday-object catalog
using 3 averaged CLIP prompt templates:

1. `"a photo of {label}"`
2. `"a close-up photo of {label}"`
3. `"an everyday object: {label}"`

Each prompt embedding is L2-normalized, averaged across the 3 templates,
re-normalized to unit L2 norm, and packed as little-endian IEEE-754 `float16`
base64 (`embeddings_f16_b64`), matching the `decodeFloat16` little-endian
decoder in `apps/flutter_app/lib/features/gesturemind/data/isl_prototype_service.dart`.

```bash
python3 scripts/build_open_vocab_index.py \
  --text-model /path/to/mobileclip_s2_text.tflite \
  --tokenizer /path/to/tokenizer.json \
  --output apps/flutter_app/assets/models/mindpicture_vocab_index_v1.json
```

## Safety & Scope Boundaries

- Zero-shot cosine similarity provides **semantic recognition hints**, not safety-critical verification (e.g., medication dosage, allergen detection, or obstacle avoidance).
- Top-1 scores depend on framing, lighting, occlusion, and domain vocabulary coverage.
