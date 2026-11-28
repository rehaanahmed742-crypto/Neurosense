import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/mindpicture/domain/visual_assist_analyzers.dart';

void main() {
  group('PixelColorLightAnalyzer', () {
    test('classifies light conditions across luminance buckets', () {
      final veryDark = PixelColorLightAnalyzer.analyzeRgbSamples([10, 10, 10, 12, 12, 12]);
      expect(veryDark.lightCondition, LightCondition.veryDark);
      expect(veryDark.lightCue, 'Room lights appear off or very dark');
      expect(veryDark.colorName, 'Black');

      final dim = PixelColorLightAnalyzer.analyzeRgbSamples([55, 55, 55]);
      expect(dim.lightCondition, LightCondition.dim);
      expect(dim.lightCue, 'Lighting is dim');

      final normal = PixelColorLightAnalyzer.analyzeRgbSamples([130, 130, 130]);
      expect(normal.lightCondition, LightCondition.indoorNormal);
      expect(normal.lightCue, 'Indoor lighting looks normal');
      expect(normal.colorName, 'Gray');

      final bright = PixelColorLightAnalyzer.analyzeRgbSamples([245, 245, 245]);
      expect(bright.lightCondition, LightCondition.bright);
      expect(bright.lightCue, 'Lighting is bright');
      expect(bright.colorName, 'White');
    });

    test('maps accessible clothing and object color names accurately', () {
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([25, 50, 130]).colorName, 'Dark blue');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([135, 195, 245]).colorName, 'Light blue');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([190, 25, 45]).colorName, 'Crimson red');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([95, 115, 45]).colorName, 'Olive green');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([120, 70, 35]).colorName, 'Brown');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([245, 220, 50]).colorName, 'Yellow');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([245, 135, 30]).colorName, 'Orange');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([135, 55, 175]).colorName, 'Purple');
      expect(PixelColorLightAnalyzer.analyzeRgbSamples([245, 150, 185]).colorName, 'Pink');
    });

    test('analyzes center patch from planar YUV420 buffers', () {
      const width = 16;
      const height = 16;
      final yPlane = Uint8List.fromList(List<int>.filled(width * height, 180));
      const uvSize = (width ~/ 2) * (height ~/ 2);
      // Neutral gray-ish center except high V (reddish) or neutral gray
      final uPlane = Uint8List.fromList(List<int>.filled(uvSize, 128));
      final vPlane = Uint8List.fromList(List<int>.filled(uvSize, 128));

      final neutral = PixelColorLightAnalyzer.analyzeYuvCenterPatch(
        yPlane,
        uPlane,
        vPlane,
        width: width,
        height: height,
        yRowStride: width,
        uvRowStride: width ~/ 2,
        uvPixelStride: 1,
        sampleStep: 2,
      );

      expect(neutral.sampleCount, greaterThan(0));
      expect(neutral.lightCondition, LightCondition.indoorNormal);
      expect(neutral.colorName, 'Gray');

      // Now tint center with blue (high U, low V) and darker Y.
      final darkY = Uint8List.fromList(List<int>.filled(width * height, 45));
      final blueU = Uint8List.fromList(List<int>.filled(uvSize, 200));
      final blueV = Uint8List.fromList(List<int>.filled(uvSize, 100));
      final blueResult = PixelColorLightAnalyzer.analyzeYuvCenterPatch(
        darkY,
        blueU,
        blueV,
        width: width,
        height: height,
        yRowStride: width,
        uvRowStride: width ~/ 2,
        uvPixelStride: 1,
        sampleStep: 2,
      );
      expect(blueResult.colorName, 'Dark blue');
    });
  });

  group('OcrHighlightsExtractor', () {
    test('extracts medicine expiry dates, dosages, prices, and banknote hints', () {
      const rawText = r'''
        PARACETAMOL TABLETS IP
        500 mg | Take 2 tablets twice daily
        MFG/EXP: 01/2025 / 08/2027
        EXP 08/2027 | Expiry: 12-2026 | Use Before 05/26 | Best Before 09/2026
        MRP ₹450 | Discounted Rs. 250.00 | Extra $24.99 | Total 1,200
        Reserve Bank of India - Five Hundred Rupees - One Hundred Rupees - Fifty Rupees - Twenty Dollars
      ''';

      final highlights = OcrHighlightsExtractor.extract(rawText);

      expect(highlights.hasHighlights, isTrue);
      expect(
        highlights.expiryDates,
        containsAll([
          'MFG/EXP: 01/2025 / 08/2027',
          'EXP 08/2027',
          'Expiry: 12-2026',
          'Use Before 05/26',
          'Best Before 09/2026',
        ]),
      );
      expect(
        highlights.dosages,
        containsAll([
          '500 mg',
          '2 tablets',
          'twice daily',
        ]),
      );
      expect(
        highlights.pricesAndAmounts,
        containsAll([
          'MRP ₹450',
          'Rs. 250.00',
          r'$24.99',
          'Total 1,200',
        ]),
      );
      expect(
        highlights.banknoteHints,
        containsAll([
          'Reserve Bank of India',
          'Five Hundred Rupees',
          'One Hundred Rupees',
          'Fifty Rupees',
          'Twenty Dollars',
        ]),
      );

      final summary = highlights.spokenHighlightsSummary;
      expect(summary, contains('Banknote detected:'));
      expect(summary, contains('Expiry:'));
      expect(summary, contains('Dosage:'));
      expect(summary, contains('Amount:'));
    });

    test('returns empty highlights and empty spoken summary when nothing matches', () {
      final highlights = OcrHighlightsExtractor.extract('Welcome to the library lobby.');
      expect(highlights.hasHighlights, isFalse);
      expect(highlights.spokenHighlightsSummary, isEmpty);
    });
  });

  group('TrafficSignalAdvisory', () {
    test('classifies walk, stop, crosswalk/caution, and none with mandatory disclaimer', () {
      final walk = TrafficSignalAdvisory.analyze(['green traffic light', 'crosswalk']);
      expect(walk.state, CrosswalkSignalState.walkGreen);
      expect(walk.advisoryDisclaimer, TrafficSignalAdvisory.defaultDisclaimer);

      final pedWalk = TrafficSignalAdvisory.analyze(['pedestrian walk signal']);
      expect(pedWalk.state, CrosswalkSignalState.walkGreen);

      // Safety-first: red overrides crosswalk or walk.
      final stop = TrafficSignalAdvisory.analyze(['crosswalk', 'red traffic light']);
      expect(stop.state, CrosswalkSignalState.stopRed);
      expect(stop.advisoryDisclaimer, TrafficSignalAdvisory.defaultDisclaimer);

      final stopSign = TrafficSignalAdvisory.analyze(['stop sign']);
      expect(stopSign.state, CrosswalkSignalState.stopRed);

      final crosswalk = TrafficSignalAdvisory.analyze(['crosswalk']);
      expect(crosswalk.state, CrosswalkSignalState.cautionYellow);
      expect(crosswalk.advisoryDisclaimer, TrafficSignalAdvisory.defaultDisclaimer);

      // Generic traffic light uses RGB hint when supplied.
      final redGeneric = TrafficSignalAdvisory.analyze(
        ['traffic light'],
        rgbHint: [220, 30, 30],
      );
      expect(redGeneric.state, CrosswalkSignalState.stopRed);

      final none = TrafficSignalAdvisory.analyze(['tree', 'bench']);
      expect(none.state, CrosswalkSignalState.none);
      expect(none.advisoryDisclaimer, TrafficSignalAdvisory.defaultDisclaimer);
    });
  });
}
