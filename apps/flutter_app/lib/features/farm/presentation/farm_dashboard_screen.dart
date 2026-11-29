import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/status_pill.dart';
import '../data/farm_providers.dart';
import '../domain/farm_models.dart';

class FarmDashboardScreen extends ConsumerStatefulWidget {
  const FarmDashboardScreen({super.key});

  @override
  ConsumerState<FarmDashboardScreen> createState() =>
      _FarmDashboardScreenState();
}

class _FarmDashboardScreenState extends ConsumerState<FarmDashboardScreen> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dataAsync = ref.watch(farmDashboardProvider);
    return Scaffold(
      body: SafeArea(
        child: dataAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
          data: (data) => ListView(
            padding: const EdgeInsets.all(AppTokens.spaceL),
            children: [
              _latestCard(theme, data),
              const SizedBox(height: AppTokens.spaceL),
              _totalsCard(theme, data),
              const SizedBox(height: AppTokens.spaceL),
              _thirtyDayCard(theme, data),
              const SizedBox(height: AppTokens.spaceL),
              _alertsCard(theme, data),
              const SizedBox(height: AppTokens.spaceL),
              _rangesCard(theme, data),
            ],
          ),
        ),
      ),
    );
  }

  Widget _latestCard(ThemeData theme, FarmDashboardData data) {
    final latest = data.latest;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Last scan', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          if (latest == null)
            Text('No scans saved yet.', style: theme.textTheme.bodyMedium)
          else ...[
            Text(latest.farmName, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppTokens.spaceXS),
            Text(
              _formatDate(latest.createdAt),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceS),
            Text(latest.summaryText, style: theme.textTheme.bodyLarge),
            const SizedBox(height: AppTokens.spaceS),
            StatusPill(
              label: 'Verify manually',
              tone: StatusTone.warning,
            ),
          ],
        ],
      ),
    );
  }

  Widget _totalsCard(ThemeData theme, FarmDashboardData data) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Last 7 days', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            '${data.scanCountLast7Days} scans · ${data.last7Total} total entities',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceM),
          for (final fc in FarmClass.values) ...[
            Row(
              children: [
                Expanded(child: Text(fc.label)),
                Text('${data.last7Totals[fc] ?? 0}'),
                const SizedBox(width: AppTokens.spaceS),
                _trendChip(theme, data, fc),
              ],
            ),
            const SizedBox(height: AppTokens.spaceS),
          ],
        ],
      ),
    );
  }

  Widget _trendChip(ThemeData theme, FarmDashboardData data, FarmClass fc) {
    final pct = data.trendPercentFor(fc);
    if (pct == null) {
      return Text('no baseline', style: theme.textTheme.bodySmall);
    }
    final sign = pct >= 0 ? '+' : '';
    return Text(
      '$sign${pct.toStringAsFixed(0)}%',
      style: theme.textTheme.bodySmall?.copyWith(
        color: pct >= 0 ? theme.colorScheme.primary : theme.colorScheme.error,
      ),
    );
  }

  Widget _thirtyDayCard(ThemeData theme, FarmDashboardData data) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Last 30 days', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            '${data.scanCountLast30Days} scans',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTokens.spaceM),
          for (final fc in FarmClass.values) ...[
            Row(
              children: [
                Expanded(child: Text(fc.label)),
                Text('${data.last30Totals[fc] ?? 0}'),
              ],
            ),
            const SizedBox(height: AppTokens.spaceS),
          ],
          if (data.peakScan != null) ...[
            const SizedBox(height: AppTokens.spaceS),
            Text(
              'Peak scan: ${data.peakScan!.farmName} — ${data.peakScan!.counts.total} entities',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _alertsCard(ThemeData theme, FarmDashboardData data) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Alerts', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          if (data.alerts.isEmpty)
            Text('No range alerts.', style: theme.textTheme.bodyMedium)
          else
            for (final alert in data.alerts) ...[
              Container(
                margin: const EdgeInsets.only(bottom: AppTokens.spaceS),
                padding: const EdgeInsets.all(AppTokens.spaceM),
                decoration: BoxDecoration(
                  color: theme.colorScheme.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTokens.radiusCard),
                  border: Border.all(color: theme.colorScheme.error),
                ),
                child: Text(
                  alert.detail,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _rangesCard(ThemeData theme, FarmDashboardData data) {
    final latest = data.latest;
    final farmName = latest?.farmName ?? ref.read(lastUsedFarmNameProvider).toString();
    final rangesCtrl = ref.read(farmRangeControllerProvider);
    final ranges = rangesCtrl.rangesFor(farmName);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Expected ranges — $farmName', style: theme.textTheme.titleLarge),
          const SizedBox(height: AppTokens.spaceS),
          Text(
            'Set expected counts per class to enable alerts.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppTokens.spaceM),
          for (final fc in FarmClass.values) ...[
            Row(
              children: [
                Expanded(child: Text(fc.label)),
                Text(ranges[fc]?.describe() ?? 'not set'),
                const SizedBox(width: AppTokens.spaceS),
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editRange(farmName, fc, ranges[fc]),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _editRange(
    String farmName,
    FarmClass fc,
    FarmExpectedRange? current,
  ) async {
    final minCtrl = TextEditingController(text: current?.min?.toString() ?? '');
    final maxCtrl = TextEditingController(text: current?.max?.toString() ?? '');
    final result = await showDialog<FarmExpectedRange>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Expected ${fc.label}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: minCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Min'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: maxCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final min = int.tryParse(minCtrl.text.trim());
              final max = int.tryParse(maxCtrl.text.trim());
              Navigator.of(ctx).pop(FarmExpectedRange(min: min, max: max));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    minCtrl.dispose();
    maxCtrl.dispose();
    if (result == null) return;
    final rangesCtrl = ref.read(farmRangeControllerProvider);
    if (!result.isSet) {
      rangesCtrl.clearRange(farmName, fc);
    } else {
      rangesCtrl.setRange(farmName, fc, result);
    }
    ref.invalidate(farmDashboardProvider);
    AppFeedback.selection();
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}
