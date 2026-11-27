# MiDaS v2.1 Small Monocular Depth Model (SafePath)

SafePath uses the official **MiDaS v2.1 Small** TensorFlow Lite model (`model_opt.tflite`)
for experimental on-device **relative inverse disparity** awareness.

## Pinned Official Release & Checksum

- **Source URL:** `https://github.com/isl-org/MiDaS/releases/download/v2_1/model_opt.tflite`
- **Release Tag:** `isl-org/MiDaS` `v2_1`
- **License:** MIT License
- **Destination Path:** `apps/flutter_app/assets/models/midas_v2_1_small.tflite` (git-ignored binary)
- **Exact Size:** `66,338,288` bytes (`63.26 MiB`)
- **Pinned SHA-256:** `93d871071edff1218973ce25ee27ce95ccd20450c70a55e1b89efa3f5a772cdd`

## Tensor Specification (Verified via `ai_edge_litert`)

- **Input:** `[1, 256, 256, 3]` `float32` RGB normalized with ImageNet statistics:
  - `mean = [0.485, 0.456, 0.406]`
  - `std  = [0.229, 0.224, 0.225]`
- **Output:** `[1, 256, 256, 1]` `float32` (`ReLU` relative inverse depth disparity; higher values indicate regions relatively closer to the camera within that single frame).

## Re-download / Verification

```bash
curl -L -o apps/flutter_app/assets/models/midas_v2_1_small.tflite \
  "https://github.com/isl-org/MiDaS/releases/download/v2_1/model_opt.tflite"
sha256sum apps/flutter_app/assets/models/midas_v2_1_small.tflite
```

## Safety & Calibration Boundaries

- Outputs **relative inverse depth only**, NOT calibrated metric meters or feet.
- Known failure modes: low lighting, glass doors, mirrors/reflective floors, uniform walls, and downward drop-offs (stairs/curbs).
- Supplementary awareness only; never a navigation system or replacement for a white cane, guide dog, or mobility aid.
