import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/gesturemind/data/camera_frame_conversion.dart';
import 'package:neurosense_x/features/gesturemind/domain/frame_scheduler.dart';

void main() {
  group('LatestFrameScheduler', () {
    test('enforces maxInFlight=1 and drops busy frames without conversion', () {
      final scheduler = LatestFrameScheduler(
        minInterval: const Duration(milliseconds: 45),
        maxInterval: const Duration(milliseconds: 220),
      );
      final t0 = DateTime(2026, 11, 28, 12, 0, 0);

      expect(scheduler.evaluateIncoming(t0), FrameDispatchDecision.dispatchNow);
      scheduler.markDispatched(timestampMs: 10, now: t0, conversionMs: 2.0);
      expect(scheduler.inFlight, isTrue);

      // While in flight, newer frames are dropped immediately as busy.
      expect(
        scheduler.evaluateIncoming(t0.add(const Duration(milliseconds: 33))),
        FrameDispatchDecision.dropBusy,
      );
      expect(
        scheduler.evaluateIncoming(t0.add(const Duration(milliseconds: 66))),
        FrameDispatchDecision.dropBusy,
      );
      expect(scheduler.framesDroppedBusy, 2);

      // Completing inference clears inFlight and updates EMA latency.
      final accepted = scheduler.completeResult(
        timestampMs: 10,
        now: t0.add(const Duration(milliseconds: 70)),
      );
      expect(accepted, isTrue);
      expect(scheduler.inFlight, isFalse);
      expect(scheduler.lastInferenceMs, closeTo(70.0, 0.1));
    });

    test('adapts dispatch interval based on EMA latency and throttles rapid frames', () {
      final scheduler = LatestFrameScheduler(
        minInterval: const Duration(milliseconds: 45),
        maxInterval: const Duration(milliseconds: 220),
      );
      var t = DateTime(2026, 11, 28, 12, 0, 0);

      expect(scheduler.evaluateIncoming(t), FrameDispatchDecision.dispatchNow);
      scheduler.markDispatched(timestampMs: 100, now: t);
      // Simulate slow 150ms native inference -> adaptive interval rises above 45ms.
      scheduler.completeResult(
        timestampMs: 100,
        now: t.add(const Duration(milliseconds: 150)),
      );
      expect(scheduler.targetIntervalMs, greaterThan(100));

      // Frame arriving 50ms after dispatch is throttled because adaptive interval > 50ms.
      expect(
        scheduler.evaluateIncoming(t.add(const Duration(milliseconds: 50))),
        FrameDispatchDecision.dropThrottled,
      );
      expect(scheduler.framesDroppedThrottled, 1);

      // Once adaptive interval elapses, next frame dispatches cleanly.
      t = t.add(Duration(milliseconds: scheduler.targetIntervalMs + 5));
      expect(scheduler.evaluateIncoming(t), FrameDispatchDecision.dispatchNow);
    });

    test('rejects out-of-order/stale results and recovers after stallTimeout', () {
      final scheduler = LatestFrameScheduler(
        stallTimeout: const Duration(milliseconds: 500),
      );
      final t0 = DateTime(2026, 11, 28, 12, 0, 0);

      expect(scheduler.evaluateIncoming(t0), FrameDispatchDecision.dispatchNow);
      scheduler.markDispatched(timestampMs: 200, now: t0);

      // Stale timestamp older than in-flight timestamp is rejected and keeps in-flight lock.
      expect(
        scheduler.completeResult(
          timestampMs: 150,
          now: t0.add(const Duration(milliseconds: 40)),
        ),
        isFalse,
      );
      expect(scheduler.inFlight, isTrue);
      expect(scheduler.framesDroppedStale, 1);

      // After stallTimeout, scheduler auto-recovers so subsequent frames can dispatch.
      expect(
        scheduler.evaluateIncoming(t0.add(const Duration(milliseconds: 600))),
        FrameDispatchDecision.dispatchNow,
      );
    });
  });

  group('yuv420ToRgb', () {
    test('converts YUV420 to 3-channel RGB matching RGBA color values and reuses buffer', () {
      const w = 4;
      const h = 4;
      final y = Uint8List.fromList(List<int>.filled(w * h, 180));
      final u = Uint8List.fromList(List<int>.filled(4, 100));
      final v = Uint8List.fromList(List<int>.filled(4, 160));

      final reusable = Uint8List(w * h * 3);
      final rgb = yuv420ToRgb(
        width: w,
        height: h,
        y: y,
        u: u,
        v: v,
        yRowStride: w,
        uvRowStride: 2,
        vRowStride: 2,
        yPixelStride: 1,
        uvPixelStride: 1,
        vPixelStride: 1,
        reusableOutput: reusable,
      );
      final rgba = yuv420ToRgba(
        width: w,
        height: h,
        y: y,
        u: u,
        v: v,
        yRowStride: w,
        uvRowStride: 2,
        vRowStride: 2,
        yPixelStride: 1,
        uvPixelStride: 1,
        vPixelStride: 1,
      );

      expect(rgb.width, w);
      expect(rgb.height, h);
      expect(identical(rgb.bytes, reusable), isTrue);
      for (var p = 0; p < w * h; p++) {
        expect(rgb.bytes[p * 3], rgba[p * 4]);
        expect(rgb.bytes[p * 3 + 1], rgba[p * 4 + 1]);
        expect(rgb.bytes[p * 3 + 2], rgba[p * 4 + 2]);
      }
    });

    test('downsamples oversized frames when maxDimension is exceeded', () {
      const w = 1280;
      const h = 720;
      final y = Uint8List(w * h);
      final u = Uint8List((w ~/ 2) * (h ~/ 2));
      final v = Uint8List((w ~/ 2) * (h ~/ 2));

      final rgb = yuv420ToRgb(
        width: w,
        height: h,
        y: y,
        u: u,
        v: v,
        yRowStride: w,
        uvRowStride: w ~/ 2,
        vRowStride: w ~/ 2,
        yPixelStride: 1,
        uvPixelStride: 1,
        vPixelStride: 1,
        maxDimension: 640,
      );

      expect(rgb.width, 640);
      expect(rgb.height, 360);
      expect(rgb.bytes.length, 640 * 360 * 3);
    });
  });
}
