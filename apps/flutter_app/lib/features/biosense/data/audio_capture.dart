import 'dart:io';

import 'package:record/record.dart';

/// Narrow boundary between BioSense and the platform audio recorder, so the
/// controller can be tested with a fake and the recorder can be replaced later.
abstract class AudioCapture {
  Future<bool> hasPermission();
  Future<void> startWav({
    required String path,
    required int sampleRate,
    required int channels,
  });
  Future<String?> stop();
  Future<void> dispose();
}

class RecordAudioCapture implements AudioCapture {
  RecordAudioCapture([AudioRecorder? recorder])
      : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> startWav({
    required String path,
    required int sampleRate,
    required int channels,
  }) async {
    final directory = Directory(path).parent;
    if (!directory.existsSync()) directory.createSync(recursive: true);
    await _recorder.start(
      RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: sampleRate,
        numChannels: channels,
      ),
      path: path,
    );
  }

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> dispose() => _recorder.dispose();
}
