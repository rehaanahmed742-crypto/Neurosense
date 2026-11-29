import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/providers.dart' show sharedPreferencesProvider;
import '../domain/farm_models.dart';
import 'farm_detector.dart';
import 'farm_scan_repository.dart';

final farmRepositoryProvider = Provider<FarmScanRepository>((ref) {
  final repo = SqliteFarmScanRepository();
  ref.onDispose(repo.close);
  return repo;
});

final farmHistoryFilterProvider = StateProvider<FarmHistoryFilter>(
  (ref) => const FarmHistoryFilter(),
);

final farmScansProvider = FutureProvider<List<FarmScan>>((ref) async {
  final repo = ref.watch(farmRepositoryProvider);
  final filter = ref.watch(farmHistoryFilterProvider);
  return repo.query(filter);
});

final lastUsedFarmNameProvider = StateProvider<String>((ref) => 'Farm 1');

final pendingFarmVoiceActionProvider = StateProvider<FarmVoiceAction?>(
  (ref) => null,
);

final farmDetectorProvider = Provider<FarmDetector>((ref) {
  final detector = MediaPipeFarmDetector();
  ref.onDispose(detector.dispose);
  return detector;
});

class FarmRangeController extends ChangeNotifier {
  FarmRangeController([SharedPreferences? prefs]) {
    if (prefs != null) _attach(prefs);
  }

  /// Hook used by providers to invalidate dashboard data when ranges change.
  void Function()? onChanged;

  SharedPreferences? _prefs;
  Map<String, Map<String, Map<String, int?>>> _raw = {};
  bool _loaded = false;

  bool get isLoaded => _loaded;

  void attach(SharedPreferences prefs) {
    _attach(prefs);
    notifyListeners();
    onChanged?.call();
  }

  void _attach(SharedPreferences prefs) {
    _prefs = prefs;
    _load();
  }

  static const String _key = 'farm_expected_ranges_v1';

  void _load() {
    final json = _prefs?.getString(_key);
    if (json == null || json.isEmpty) {
      _raw = {};
      _loaded = true;
      return;
    }
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        final out = <String, Map<String, Map<String, int?>>>{};
        for (final entry in decoded.entries) {
          final farmKey = entry.key.toString();
          final v = entry.value;
          if (v is! Map) continue;
          final classMap = <String, Map<String, int?>>{};
          for (final ce in v.entries) {
            final className = ce.key.toString();
            final rv = ce.value;
            if (rv is! Map) continue;
            final rangeMap = <String, int?>{};
            for (final re in rv.entries) {
              final val = re.value;
              rangeMap[re.key.toString()] =
                  val is num ? val.toInt() : null;
            }
            classMap[className] = rangeMap;
          }
          out[farmKey] = classMap;
        }
        _raw = out;
      }
    } catch (_) {
      _raw = {};
    }
    _loaded = true;
  }

  void _save() {
    _prefs?.setString(_key, jsonEncode(_raw));
  }

  Map<FarmClass, FarmExpectedRange> rangesFor(String farmName) {
    final key = farmName.trim().toLowerCase();
    final entry = _raw[key];
    if (entry == null) return const {};
    final out = <FarmClass, FarmExpectedRange>{};
    for (final fc in FarmClass.values) {
      final r = FarmExpectedRange.fromJson(entry[fc.name]);
      if (r != null) out[fc] = r;
    }
    return out;
  }

  void setRange(String farmName, FarmClass fc, FarmExpectedRange range) {
    final key = farmName.trim().toLowerCase();
    _raw.putIfAbsent(key, () => {});
    _raw[key]![fc.name] = range.toJson().map(
      (k, v) => MapEntry(k, v is num ? v.toInt() : null),
    );
    _save();
    notifyListeners();
    onChanged?.call();
  }

  void clearRange(String farmName, FarmClass fc) {
    final key = farmName.trim().toLowerCase();
    _raw[key]?.remove(fc.name);
    if (_raw[key]?.isEmpty ?? false) _raw.remove(key);
    _save();
    notifyListeners();
  }
}

final farmRangesRevisionProvider = StateProvider<int>((ref) => 0);

final farmRangeControllerProvider = Provider<FarmRangeController>((ref) {
  final revision = ref.read(farmRangesRevisionProvider.notifier);
  final controller = FarmRangeController();
  controller.onChanged = () => revision.state++;
  ref.read(sharedPreferencesProvider.future).then((prefs) {
    controller.attach(prefs);
  });
  ref.onDispose(controller.dispose);
  return controller;
});

final farmDashboardProvider = FutureProvider<FarmDashboardData>((ref) async {
  final repo = ref.watch(farmRepositoryProvider);
  final rangesCtrl = ref.watch(farmRangeControllerProvider);
  ref.watch(farmRangesRevisionProvider);
  if (!rangesCtrl.isLoaded) {
    rangesCtrl.attach(await ref.read(sharedPreferencesProvider.future));
  }
  final now = DateTime.now();
  final all = await repo.all();
  final latest = all.isEmpty ? null : all.first;
  final sevenDaysAgo = now.subtract(const Duration(days: 7));
  final fourteenDaysAgo = now.subtract(const Duration(days: 14));
  final last7 = all
      .where((s) => !s.createdAt.isBefore(sevenDaysAgo))
      .toList();
  final prev7 = all
      .where(
        (s) =>
            !s.createdAt.isBefore(fourteenDaysAgo) &&
            s.createdAt.isBefore(sevenDaysAgo),
      )
      .toList();
  final last7Totals = <FarmClass, int>{
    for (final fc in FarmClass.values) fc: 0,
  };
  final prev7Totals = <FarmClass, int>{
    for (final fc in FarmClass.values) fc: 0,
  };
  for (final s in last7) {
    for (final fc in FarmClass.values) {
      last7Totals[fc] = last7Totals[fc]! + s.counts.of(fc);
    }
  }
  for (final s in prev7) {
    for (final fc in FarmClass.values) {
      prev7Totals[fc] = prev7Totals[fc]! + s.counts.of(fc);
    }
  }
  final thirtyDaysAgo = now.subtract(const Duration(days: 30));
  final last30 = all.where((s) => !s.createdAt.isBefore(thirtyDaysAgo)).toList();
  final last30Totals = <FarmClass, int>{for (final fc in FarmClass.values) fc: 0};
  for (final s in last30) {
    for (final fc in FarmClass.values) {
      last30Totals[fc] = last30Totals[fc]! + s.counts.of(fc);
    }
  }
  FarmScan? peak;
  for (final s in all) {
    if (peak == null || s.counts.total > peak.counts.total) peak = s;
  }
  final ranges = latest == null
      ? const <FarmClass, FarmExpectedRange>{}
      : rangesCtrl.rangesFor(latest.farmName);
  final alerts = latest == null
      ? const <FarmAlert>[]
      : evaluateFarmAlerts(counts: latest.counts, ranges: ranges);
  return FarmDashboardData(
    latest: latest,
    last7Totals: last7Totals,
    previous7Totals: prev7Totals,
    last30Totals: last30Totals,
    scanCountLast7Days: last7.length,
    scanCountLast30Days: last30.length,
    peakScan: peak,
    alerts: alerts,
  );
});
