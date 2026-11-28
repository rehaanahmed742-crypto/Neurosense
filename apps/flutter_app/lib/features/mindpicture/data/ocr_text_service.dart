import 'package:camera/camera.dart';
import 'package:flutter/services.dart';

/// Parsed offline OCR output from a document, book page, or live camera frame.
class TextOcrResult {
  const TextOcrResult({
    required this.text,
    required this.blocks,
    required this.inferenceMs,
  });

  final String text;
  final List<String> blocks;
  final int inferenceMs;

  static final RegExp _nonAlphanumericPattern =
      RegExp(r'[^\p{L}\p{N}]', unicode: true);
  static final RegExp _whitespaceRunPattern = RegExp(r'\s+');
  static final RegExp _sentenceStopPattern = RegExp(r'[.!?;:…]$');

  /// True when cleaned alphanumeric token content contains meaningful readable text.
  bool get hasReadableText {
    final source = text.trim().isNotEmpty ? text : blocks.join(' ');
    final cleaned = source.replaceAll(_nonAlphanumericPattern, '');
    return cleaned.length >= 2;
  }

  /// Collapses redundant newlines within paragraphs while preserving sentence/block stops
  /// so TTS reads multi-line book pages and labels naturally.
  String get cleanSpeechText {
    final rawSegments = blocks.isNotEmpty
        ? blocks
        : (text.trim().isEmpty ? const <String>[] : <String>[text]);
    final normalizedSegments = <String>[];
    for (final segment in rawSegments) {
      final collapsed = segment.replaceAll(_whitespaceRunPattern, ' ').trim();
      if (collapsed.isNotEmpty) {
        normalizedSegments.add(collapsed);
      }
    }
    if (normalizedSegments.isEmpty) return '';

    final buffer = StringBuffer();
    for (var i = 0; i < normalizedSegments.length; i++) {
      final segment = normalizedSegments[i];
      if (i > 0) {
        final previous = normalizedSegments[i - 1];
        buffer.write(_sentenceStopPattern.hasMatch(previous) ? ' ' : '. ');
      }
      buffer.write(segment);
    }
    return buffer.toString().replaceAll(_whitespaceRunPattern, ' ').trim();
  }
}

/// On-device offline text recognition (OCR) service.
abstract class TextOcrService {
  Future<void> initialize();
  Future<TextOcrResult?> recognizeFile(String imagePath);
  Future<TextOcrResult?> recognizeYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  });
  Future<void> dispose();
}

/// MethodChannel client for native Android ML Kit Latin text recognition.
///
/// Degrades gracefully to `null` when the channel is unavailable (e.g. in unit
/// tests or non-Android builds).
class MethodChannelTextOcrService implements TextOcrService {
  MethodChannelTextOcrService({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.neurosense.neurosense_x/ocr';

  final MethodChannel _channel;
  bool _initialized = false;
  bool _available = false;

  bool get isAvailable => _available;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final result = await _channel.invokeMethod<dynamic>('initialize');
      _available = result != false;
    } on MissingPluginException {
      _available = false;
    } on PlatformException {
      _available = false;
    } catch (_) {
      _available = false;
    }
  }

  @override
  Future<TextOcrResult?> recognizeFile(String imagePath) async {
    if (!_initialized) {
      await initialize();
    }
    if (!_available || imagePath.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'recognizeFile',
        <String, dynamic>{'path': imagePath},
      );
      return _parseResult(raw);
    } on MissingPluginException {
      _available = false;
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<TextOcrResult?> recognizeYuvFrame(
    CameraImage image, {
    required int rotationDegrees,
    required bool mirror,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    if (!_available) return null;

    if (image.format.group != ImageFormatGroup.yuv420 ||
        image.planes.length < 3) {
      return null;
    }
    final planes = image.planes;
    final args = <String, dynamic>{
      'yPlane': planes[0].bytes,
      'uPlane': planes[1].bytes,
      'vPlane': planes[2].bytes,
      'width': image.width,
      'height': image.height,
      'yRowStride': planes[0].bytesPerRow,
      'uvRowStride': planes[1].bytesPerRow,
      'vRowStride': planes[2].bytesPerRow,
      'uvPixelStride': planes[1].bytesPerPixel ?? 1,
      'vPixelStride': planes[2].bytesPerPixel ?? 1,
      'rotationDegrees': rotationDegrees,
      'mirror': mirror,
    };

    try {
      final raw = await _channel.invokeMethod<dynamic>('recognizeYuvFrame', args);
      return _parseResult(raw);
    } on MissingPluginException {
      _available = false;
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    final wasAvailable = _available;
    _initialized = false;
    _available = false;
    if (!wasAvailable) return;
    try {
      await _channel.invokeMethod<void>('dispose');
    } catch (_) {
      // Best-effort native cleanup.
    }
  }

  static TextOcrResult? _parseResult(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final text = map['text']?.toString().trim() ?? '';
    final rawBlocks = map['blocks'];
    final blocks = <String>[];
    if (rawBlocks is List) {
      for (final item in rawBlocks) {
        final trimmed = item?.toString().trim() ?? '';
        if (trimmed.isNotEmpty) {
          blocks.add(trimmed);
        }
      }
    }
    final inferenceMsRaw = map['inferenceMs'];
    final inferenceMs = inferenceMsRaw is num ? inferenceMsRaw.toInt() : 0;
    return TextOcrResult(
      text: text,
      blocks: List<String>.unmodifiable(blocks),
      inferenceMs: inferenceMs,
    );
  }
}
