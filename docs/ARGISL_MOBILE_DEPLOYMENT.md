# Mobile deployment status

No ARGISL weights, export, quantization, Android benchmark or Python-to-Android model parity result exists yet. First inspect the existing app runtime and official model operators, then compare an appropriate ONNX Runtime Mobile, ExecuTorch or TensorFlow Lite path. Select based on measured supported operators, sequence shape/mask fidelity, memory, latency and accuracy; do not assume format compatibility.

The staged generic preprocessing is not an official model adapter. A deployment must version and checksum the model, labels, input layout, coordinate system, temporal masks, normalization and source license. Compare intermediate landmark tensors, logits and class ordering against Python on golden inputs before a device pilot. Retain original full precision weights and report quantization loss and coverage on signer-disjoint data.
