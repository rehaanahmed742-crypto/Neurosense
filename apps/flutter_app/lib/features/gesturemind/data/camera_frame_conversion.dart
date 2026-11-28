import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

/// Builds a [VisionImage] from a camera frame without rotating.
///
/// Uses 3-channel [VisionPixelFormat.rgb] for YUV420 frames (25% smaller than
/// RGBA for CPU MediaPipe tasks) with fixed-point integer arithmetic and
/// optional reusable buffer + downsampling when frames exceed [maxDimension].
VisionImage visionImageFromCameraImage(
  CameraImage image, {
  Uint8List? reusableRgbBuffer,
  int maxDimension = 640,
}) {
  if (image.format.group == ImageFormatGroup.bgra8888 && image.planes.length == 1) {
    final plane = image.planes.single;
    return VisionImage.fromPixels(
      pixels: plane.bytes,
      width: image.width,
      height: image.height,
      bytesPerRow: plane.bytesPerRow,
      format: image.format.raw == 'RGBA' ? VisionPixelFormat.rgba : VisionPixelFormat.bgra,
    );
  }
  if (image.format.group == ImageFormatGroup.yuv420 && image.planes.length == 3) {
    final planes = image.planes;
    final converted = yuv420ToRgb(
      width: image.width,
      height: image.height,
      y: planes[0].bytes,
      u: planes[1].bytes,
      v: planes[2].bytes,
      yRowStride: planes[0].bytesPerRow,
      uvRowStride: planes[1].bytesPerRow,
      vRowStride: planes[2].bytesPerRow,
      yPixelStride: planes[0].bytesPerPixel ?? 1,
      uvPixelStride: planes[1].bytesPerPixel ?? 1,
      vPixelStride: planes[2].bytesPerPixel ?? 1,
      reusableOutput: reusableRgbBuffer,
      maxDimension: maxDimension,
    );
    return VisionImage.fromPixels(
      pixels: converted.bytes,
      width: converted.width,
      height: converted.height,
      bytesPerRow: converted.width * 3,
      format: VisionPixelFormat.rgb,
    );
  }
  throw StateError('Unsupported camera image format: ${image.format.group}');
}

/// Output buffer and effective dimensions produced by [yuv420ToRgb].
class RgbFrameBuffer {
  const RgbFrameBuffer({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

void _validateYuvPlanes({
  required int width,
  required int height,
  required Uint8List y,
  required Uint8List u,
  required Uint8List v,
  required int yRowStride,
  required int uvRowStride,
  required int vRowStride,
  required int yPixelStride,
  required int uvPixelStride,
  required int vPixelStride,
}) {
  void validate(Uint8List plane, int cols, int rows, int row, int pixel) {
    if (cols <= 0 ||
        rows <= 0 ||
        pixel <= 0 ||
        row < (cols - 1) * pixel + 1 ||
        plane.length < (rows - 1) * row + (cols - 1) * pixel + 1) {
      throw ArgumentError('Invalid YUV plane dimensions or strides');
    }
  }

  validate(y, width, height, yRowStride, yPixelStride);
  validate(u, (width + 1) ~/ 2, (height + 1) ~/ 2, uvRowStride, uvPixelStride);
  validate(v, (width + 1) ~/ 2, (height + 1) ~/ 2, vRowStride, vPixelStride);
}

/// Converts Android YUV_420_888 planes into packed 3-channel RGB using
/// integer fixed-point math (`>> 8`) and zero floating-point divisions.
///
/// When [maxDimension] > 0 and `max(width, height) > maxDimension`, applies
/// integer stride downsampling (`step = 2`) to bound CPU & transfer overhead.
RgbFrameBuffer yuv420ToRgb({
  required int width,
  required int height,
  required Uint8List y,
  required Uint8List u,
  required Uint8List v,
  required int yRowStride,
  required int uvRowStride,
  required int vRowStride,
  required int yPixelStride,
  required int uvPixelStride,
  required int vPixelStride,
  Uint8List? reusableOutput,
  int maxDimension = 0,
}) {
  _validateYuvPlanes(
    width: width,
    height: height,
    y: y,
    u: u,
    v: v,
    yRowStride: yRowStride,
    uvRowStride: uvRowStride,
    vRowStride: vRowStride,
    yPixelStride: yPixelStride,
    uvPixelStride: uvPixelStride,
    vPixelStride: vPixelStride,
  );

  var step = 1;
  if (maxDimension > 0) {
    final largest = width > height ? width : height;
    if (largest > maxDimension) {
      step = (largest / maxDimension).ceil();
      if (step < 2) step = 2;
    }
  }

  final outWidth = (width + step - 1) ~/ step;
  final outHeight = (height + step - 1) ~/ step;
  final requiredBytes = outWidth * outHeight * 3;
  final rgb = reusableOutput == null || reusableOutput.length < requiredBytes
      ? Uint8List(requiredBytes)
      : (reusableOutput.length == requiredBytes
          ? reusableOutput
          : Uint8List.sublistView(reusableOutput, 0, requiredBytes));

  var outIdx = 0;
  for (var row = 0; row < height; row += step) {
    final yRowOffset = row * yRowStride;
    final uvRow = row >> 1;
    final uRowOffset = uvRow * uvRowStride;
    final vRowOffset = uvRow * vRowStride;

    for (var col = 0; col < width; col += step) {
      final luma = y[yRowOffset + col * yPixelStride] - 16;
      final uvCol = col >> 1;
      final cb = u[uRowOffset + uvCol * uvPixelStride] - 128;
      final cr = v[vRowOffset + uvCol * vPixelStride] - 128;

      final yScaled = 298 * luma + 128;
      final r = (yScaled + 409 * cr) >> 8;
      final g = (yScaled - 100 * cb - 208 * cr) >> 8;
      final b = (yScaled + 516 * cb) >> 8;

      rgb[outIdx++] = (r & ~0xFF) == 0 ? r : (r < 0 ? 0 : 255);
      rgb[outIdx++] = (g & ~0xFF) == 0 ? g : (g < 0 ? 0 : 255);
      rgb[outIdx++] = (b & ~0xFF) == 0 ? b : (b < 0 ? 0 : 255);
    }
  }

  return RgbFrameBuffer(bytes: rgb, width: outWidth, height: outHeight);
}

/// Converts Android YUV_420_888 planes into packed RGBA using integer
/// arithmetic (`>> 8`), kept for compatibility with RGBA callers and tests.
Uint8List yuv420ToRgba({
  required int width,
  required int height,
  required Uint8List y,
  required Uint8List u,
  required Uint8List v,
  required int yRowStride,
  required int uvRowStride,
  required int vRowStride,
  required int yPixelStride,
  required int uvPixelStride,
  required int vPixelStride,
}) {
  _validateYuvPlanes(
    width: width,
    height: height,
    y: y,
    u: u,
    v: v,
    yRowStride: yRowStride,
    uvRowStride: uvRowStride,
    vRowStride: vRowStride,
    yPixelStride: yPixelStride,
    uvPixelStride: uvPixelStride,
    vPixelStride: vPixelStride,
  );

  final rgba = Uint8List(width * height * 4);
  var outIdx = 0;
  for (var row = 0; row < height; row++) {
    final yRowOffset = row * yRowStride;
    final uvRow = row >> 1;
    final uRowOffset = uvRow * uvRowStride;
    final vRowOffset = uvRow * vRowStride;

    for (var col = 0; col < width; col++) {
      final luma = y[yRowOffset + col * yPixelStride] - 16;
      final uvCol = col >> 1;
      final cb = u[uRowOffset + uvCol * uvPixelStride] - 128;
      final cr = v[vRowOffset + uvCol * vPixelStride] - 128;

      final yScaled = 298 * luma + 128;
      final r = (yScaled + 409 * cr) >> 8;
      final g = (yScaled - 100 * cb - 208 * cr) >> 8;
      final b = (yScaled + 516 * cb) >> 8;

      rgba[outIdx++] = (r & ~0xFF) == 0 ? r : (r < 0 ? 0 : 255);
      rgba[outIdx++] = (g & ~0xFF) == 0 ? g : (g < 0 ? 0 : 255);
      rgba[outIdx++] = (b & ~0xFF) == 0 ? b : (b < 0 ? 0 : 255);
      rgba[outIdx++] = 255;
    }
  }
  return rgba;
}
