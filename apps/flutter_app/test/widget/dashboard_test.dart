import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:neurosense_x/app/providers.dart';
import 'package:neurosense_x/core/events/app_event.dart';
import 'package:neurosense_x/core/routing/app_router.dart';
import 'package:neurosense_x/core/theme/app_theme.dart';
import 'package:neurosense_x/features/dashboard/presentation/dashboard_screen.dart';

const _captureScreenshots = bool.fromEnvironment('CAPTURE_SCREENSHOTS');
const _captureDir =
    '/home/irfan/.gemini/antigravity-cli/brain/1724c408-a18f-49ba-8983-d69598504d34/scratch/milestone2_renders';

bool _fontsLoaded = false;

Future<void> _loadRealFontsForCapture(WidgetTester tester) async {
  if (!_captureScreenshots || _fontsLoaded) return;
  _fontsLoaded = true;
  await tester.runAsync(() async {
    Future<void> loadFont(String family, List<String> paths) async {
      final loader = FontLoader(family);
      for (final path in paths) {
        final file = File(path);
        if (file.existsSync()) {
          final bytes = await file.readAsBytes();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
      }
      await loader.load();
    }

    await loadFont('Roboto', [
      'assets/fonts/Roboto-Light.ttf',
      'assets/fonts/Roboto-Regular.ttf',
      'assets/fonts/Roboto-Medium.ttf',
      'assets/fonts/Roboto-Bold.ttf',
    ]);
    await loadFont('MaterialIcons', [
      '/storage/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });
}

Future<void> _settleAsync(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 220));
}

Future<void> _savePng(WidgetTester tester, GlobalKey key, String filename) async {
  if (!_captureScreenshots) return;
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes != null) {
      await Directory(_captureDir).create(recursive: true);
      await File('$_captureDir/$filename').writeAsBytes(bytes.buffer.asUint8List());
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Dashboard shows real 3 bundled models, live permissions, 7 modules, and live recent activity',
    (tester) async {
      await _loadRealFontsForCapture(tester);
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'visual_memory_observations_v1': jsonEncode([
          {
            'id': 'obs-1',
            'objectName': 'house keys',
            'relativePosition': 'desk left',
            'confidence': 0.92,
            'createdAt': now.toIso8601String(),
          },
        ]),
        'shared_context_messages_v1': jsonEncode([
          {
            'id': 'msg-1',
            'text': 'Platform 3 train arriving',
            'sender': 'blind_user',
            'channel': 'speech',
            'createdAt': now.subtract(const Duration(minutes: 2)).toIso8601String(),
          },
        ]),
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final captureKey = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            permissionReaderProvider.overrideWithValue((permission) async {
              if (permission == Permission.camera) return DevicePermissionState.granted;
              if (permission == Permission.microphone) return DevicePermissionState.denied;
              return DevicePermissionState.notRequested;
            }),
          ],
          child: RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.buildTheme(dark: true),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(412, 915),
                  padding: EdgeInsets.only(top: 38, bottom: 20),
                ),
                child: Scaffold(body: SafeArea(bottom: false, child: DashboardScreen())),
              ),
            ),
          ),
        ),
      );
      await _settleAsync(tester);

      // Honest model status — never "No vision model bundled yet".
      expect(find.textContaining('No vision model bundled yet'), findsNothing);
      expect(find.textContaining('no model bundled yet'), findsNothing);
      expect(find.text('hagridv2-singlehand-mlp-baseline'), findsOneWidget);
      expect(find.text('EfficientDet-Lite0 (COCO)'), findsOneWidget);
      expect(find.text('MobileCLIP-S2 (Open-Vocab)'), findsOneWidget);
      expect(find.text('biosense-esc50-animal-mlp'), findsOneWidget);
      expect(find.text('MiDaS v2.1 Small (TFLite)'), findsOneWidget);
      expect(find.text('isl-alphabet-bimanual-mlp-baseline'), findsOneWidget);
      expect(find.text('isl-include50-temporal-seq'), findsOneWidget);
      expect(find.text('asl-citizen-daily-temporal-v1'), findsOneWidget);
      expect(find.text('YAMNet AudioSet Classifier'), findsOneWidget);
      expect(find.text('MediaPipe Pose Landmarker Lite'), findsOneWidget);
      expect(find.text('ISL Prototype Encoder (10K Ready)'), findsOneWidget);
      expect(find.text('ASL Prototype Encoder'), findsOneWidget);
      expect(find.text('ISL Continuous Sentence Translator'), findsOneWidget);

      // Live permissions reflected accurately.
      expect(find.text('Granted'), findsOneWidget);
      expect(find.text('Denied'), findsOneWidget);
      expect(find.text('13 models local'), findsOneWidget);

      // All 7 modules shown.
      for (final name in [
        'GestureMind',
        'MindPicture',
        'SharedContext',
        'SafePath',
        'VisualMemory',
        'BioSense',
        'Research Lab',
      ]) {
        expect(find.text(name), findsWidgets);
      }

      // Live Recent activity populated from SharedPreferences.
      expect(find.text('house keys'), findsOneWidget);
      expect(find.text('Platform 3 train arriving'), findsOneWidget);

      await _savePng(tester, captureKey, 'dashboard_mobile_top.png');

      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -560));
      await _settleAsync(tester);
      await _savePng(tester, captureKey, 'dashboard_mobile_mid.png');

      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1080));
      await _settleAsync(tester);
      await _savePng(tester, captureKey, 'dashboard_mobile_bottom.png');
    },
  );

  testWidgets('Full GoRouter shell Dashboard + Start Assistance sheet renders cleanly', (tester) async {
    await _loadRealFontsForCapture(tester);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final captureKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.granted),
        ],
        child: RepaintBoundary(
          key: captureKey,
          child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.buildTheme(dark: true),
              routerConfig: ref.watch(routerProvider),
            ),
          ),
        ),
      ),
    );
    await _settleAsync(tester);
    await _savePng(tester, captureKey, 'shell_mobile_dashboard.png');

    // Open Start Assistance sheet and verify honest MindPicture & GestureMind wording.
    await tester.ensureVisible(find.text('Start Assistance'));
    await tester.tap(find.text('Start Assistance'));
    await _settleAsync(tester);
    expect(find.text('EfficientDet-Lite0 · 80 COCO object detection + speech'), findsOneWidget);
    expect(find.text('Live camera · 11 generic hand gestures (not ISL)'), findsOneWidget);
    expect(find.textContaining('no model bundled yet'), findsNothing);
    await _savePng(tester, captureKey, 'shell_assistance_sheet.png');

    // Close sheet cleanly before test ends.
    await tester.tapAt(const Offset(20, 40));
    await _settleAsync(tester);
  });

  testWidgets('Desktop shell at 1280x800 renders NavigationRail and Dashboard grid', (tester) async {
    await _loadRealFontsForCapture(tester);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final captureKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
        ],
        child: RepaintBoundary(
          key: captureKey,
          child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.buildTheme(dark: true),
              routerConfig: ref.watch(routerProvider),
            ),
          ),
        ),
      ),
    );
    await _settleAsync(tester);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _savePng(tester, captureKey, 'shell_desktop_dashboard.png');
  });

  testWidgets('ISL & Reference quick entry sets pendingGestureMindSectionProvider and navigates to GestureMind',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            capturedRef = ref;
            return MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.buildTheme(dark: true),
              routerConfig: ref.watch(routerProvider),
            );
          },
        ),
      ),
    );
    await _settleAsync(tester);

    expect(find.text('ISL & Reference'), findsOneWidget);
    await tester.ensureVisible(find.text('ISL & Reference'));
    await tester.tap(find.text('ISL & Reference'));
    await _settleAsync(tester);

    expect(capturedRef.read(pendingGestureMindSectionProvider), 'reference');
    expect(find.text('GestureMind'), findsWidgets);
  });

  testWidgets('Dashboard renders AppEvent provenance alongside recentActivityProvider', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer(
      overrides: [
        permissionReaderProvider.overrideWithValue((_) async => DevicePermissionState.unavailable),
      ],
    );
    addTearDown(container.dispose);

    container.read(appEventLogProvider.notifier).record(
          AppEvent(
            id: 'evt-dash-1',
            sourceModule: 'isl',
            timestamp: DateTime(2026, 11, 27, 10, 15),
            eventType: 'isl_handoff',
            modelVersion: 'isl-bimanual-mlp-v1',
            userConfirmed: true,
            summary: 'Confirmed ISL text sent to SharedContext',
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildTheme(dark: true),
          home: const Scaffold(body: DashboardScreen()),
        ),
      ),
    );
    await _settleAsync(tester);

    expect(find.text('Recent activity'), findsOneWidget);
    expect(find.text('Session event log & provenance'), findsOneWidget);
    expect(find.text('Confirmed ISL text sent to SharedContext'), findsOneWidget);
    expect(find.textContaining('isl · isl_handoff · Confirmed · isl-bimanual-mlp-v1'), findsOneWidget);
  });
}
