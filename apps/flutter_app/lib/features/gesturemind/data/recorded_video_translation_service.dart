import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'continuous_translation_service.dart';
import 'isl_inference_service.dart';

/// Timestamped English subtitle segment produced from a local ISL video.
@immutable
class VideoSubtitleSegment {
  const VideoSubtitleSegment({
    required this.index,
    required this.startMs,
    required this.endMs,
    required this.englishText,
    this.signTokens = const [],
    this.isUncertain = false,
  });

  final int index;
  final int startMs;
  final int endMs;
  final String englishText;
  final List<String> signTokens;
  final bool isUncertain;

  VideoSubtitleSegment copyWith({
    String? englishText,
    bool? isUncertain,
  }) {
    return VideoSubtitleSegment(
      index: index,
      startMs: startMs,
      endMs: endMs,
      englishText: englishText ?? this.englishText,
      signTokens: signTokens,
      isUncertain: isUncertain ?? this.isUncertain,
    );
  }
}

/// Local video processing outcome with SRT/VTT/TXT export helpers.
@immutable
class RecordedVideoTranslationResult {
  const RecordedVideoTranslationResult({
    required this.videoPath,
    required this.segments,
    required this.modelAvailable,
    this.statusMessage,
  });

  final String videoPath;
  final List<VideoSubtitleSegment> segments;
  final bool modelAvailable;
  final String? statusMessage;

  String toSrt() {
    final buf = StringBuffer();
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      buf.writeln('${i + 1}');
      buf.writeln('${_formatSrtTime(seg.startMs)} --> ${_formatSrtTime(seg.endMs)}');
      buf.writeln(seg.englishText.trim());
      buf.writeln();
    }
    return buf.toString().trimRight();
  }

  String toVtt() {
    final buf = StringBuffer()..writeln('WEBVTT\n');
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      buf.writeln('${i + 1}');
      buf.writeln('${_formatVttTime(seg.startMs)} --> ${_formatVttTime(seg.endMs)}');
      buf.writeln(seg.englishText.trim());
      buf.writeln();
    }
    return buf.toString().trimRight();
  }

  String toPlainText() {
    return segments
        .map((s) => s.englishText.trim())
        .where((s) => s.isNotEmpty)
        .join('\n');
  }

  static String _formatSrtTime(int ms) => _formatTime(ms, decimalSep: ',');
  static String _formatVttTime(int ms) => _formatTime(ms, decimalSep: '.');

  static String _formatTime(int totalMs, {required String decimalSep}) {
    final safe = totalMs < 0 ? 0 : totalMs;
    final hours = safe ~/ 3600000;
    final minutes = (safe % 3600000) ~/ 60000;
    final seconds = (safe % 60000) ~/ 1000;
    final millis = safe % 1000;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}$decimalSep'
        '${millis.toString().padLeft(3, '0')}';
  }
}

/// Abstract frame/landmark extractor for local recorded video files.
abstract class LocalVideoLandmarkSource {
  Future<List<({int timestampMs, List<List<double>> windowFrames})>> extractWindows(
    String videoPath, {
    required bool Function() isCancelled,
    void Function(double progress)? onProgress,
  });
}

/// Processes local ISL video files strictly on-device without uploading video.
class RecordedVideoTranslationService {
  RecordedVideoTranslationService({
    required ContinuousIslTranslationService translationService,
    LocalVideoLandmarkSource? videoSource,
  })  : _translationService = translationService,
        _videoSource = videoSource;

  final ContinuousIslTranslationService _translationService;
  final LocalVideoLandmarkSource? _videoSource;

  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
  }

  Future<RecordedVideoTranslationResult> processVideo(
    String videoPath, {
    void Function(double progress)? onProgress,
    double confidenceThreshold = 0.6,
  }) async {
    _cancelled = false;
    final trimmed = videoPath.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Video file path must not be empty');
    }
    final file = File(trimmed);
    if (!await file.exists()) {
      throw FileSystemException('Selected local video file does not exist', trimmed);
    }

    final availability = await _translationService.load();
    if (_cancelled) {
      throw StateError('Video processing cancelled');
    }
    if (availability != IslModelAvailability.available) {
      return RecordedVideoTranslationResult(
        videoPath: trimmed,
        segments: const [],
        modelAvailable: false,
        statusMessage:
            'Continuous ISL-to-English model (isl-continuous-translator-v1) is not bundled in this build. Local video was not uploaded or processed.',
      );
    }

    final source = _videoSource;
    if (source == null) {
      return RecordedVideoTranslationResult(
        videoPath: trimmed,
        segments: const [],
        modelAvailable: true,
        statusMessage:
            'On-device video frame decoder is not available on this platform.',
      );
    }

    final windows = await source.extractWindows(
      trimmed,
      isCancelled: () => _cancelled,
      onProgress: onProgress,
    );
    if (_cancelled) {
      throw StateError('Video processing cancelled');
    }

    final segments = <VideoSubtitleSegment>[];
    for (var i = 0; i < windows.length; i++) {
      if (_cancelled) {
        throw StateError('Video processing cancelled');
      }
      final w = windows[i];
      final res = _translationService.translate(
        sequenceFrames: w.windowFrames,
        observedTokens: const [],
        isPartial: false,
        threshold: confidenceThreshold,
      );
      if (res != null) {
        final endMs = i + 1 < windows.length
            ? windows[i + 1].timestampMs
            : w.timestampMs + 1500;
        segments.add(
          VideoSubtitleSegment(
            index: segments.length + 1,
            startMs: w.timestampMs,
            endMs: endMs > w.timestampMs ? endMs : w.timestampMs + 1000,
            englishText: res.englishText,
            signTokens: res.signTokens,
            isUncertain: res.isUncertain,
          ),
        );
      }
      onProgress?.call((i + 1) / (windows.isEmpty ? 1 : windows.length));
    }

    return RecordedVideoTranslationResult(
      videoPath: trimmed,
      segments: segments,
      modelAvailable: true,
      statusMessage: segments.isEmpty
          ? 'No supported ISL signing segments detected in video.'
          : null,
    );
  }
}
