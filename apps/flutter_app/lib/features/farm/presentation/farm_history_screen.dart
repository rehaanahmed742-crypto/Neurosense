import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../data/farm_providers.dart';
import '../data/farm_csv.dart';
import '../data/farm_scan_repository.dart';
import '../domain/farm_models.dart';

class FarmHistoryScreen extends ConsumerStatefulWidget {
  const FarmHistoryScreen({super.key});

  @override
  ConsumerState<FarmHistoryScreen> createState() => _FarmHistoryScreenState();
}

class _FarmHistoryScreenState extends ConsumerState<FarmHistoryScreen> {
  final TextEditingController _farmFilterController = TextEditingController();

  @override
  void dispose() {
    _farmFilterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scansAsync = ref.watch(farmScansProvider);
    final filter = ref.watch(farmHistoryFilterProvider);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _filterBar(theme, filter),
            Expanded(
              child: scansAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e')),
                data: (scans) {
                  if (scans.isEmpty) {
                    return Center(
                      child: Text(
                        'No saved scans yet.',
                        style: theme.textTheme.bodyLarge,
                      ),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.all(AppTokens.spaceL),
                    itemCount: scans.length,
                    itemBuilder: (context, i) => _scanTile(scans[i], theme),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppTokens.spaceL),
              child: PrimaryAction(
                label: 'Export CSV',
                icon: Icons.download_outlined,
                expand: true,
                onPressed: _exportCsv,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterBar(ThemeData theme, FarmHistoryFilter filter) {
    return Padding(
      padding: const EdgeInsets.all(AppTokens.spaceL),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _farmFilterController,
            decoration: InputDecoration(
              labelText: 'Farm name filter',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: const Icon(Icons.search),
                onPressed: () {
                  ref.read(farmHistoryFilterProvider.notifier).state =
                      filter.copyWith(farmName: _farmFilterController.text);
                },
              ),
            ),
            onSubmitted: (v) {
              ref.read(farmHistoryFilterProvider.notifier).state =
                  filter.copyWith(farmName: v);
            },
          ),
          const SizedBox(height: AppTokens.spaceS),
          Wrap(
            spacing: AppTokens.spaceXS,
            children: [
              for (final fc in FarmClass.values)
                FilterChip(
                  label: Text(fc.label),
                  selected: filter.farmClass == fc,
                  onSelected: (_) {
                    ref.read(farmHistoryFilterProvider.notifier).state =
                        filter.farmClass == fc
                            ? filter.copyWith(clearFarmClass: true)
                            : filter.copyWith(farmClass: fc);
                  },
                ),
              FilterChip(
                label: const Text('Clear filters'),
                onSelected: (_) {
                  _farmFilterController.clear();
                  ref.read(farmHistoryFilterProvider.notifier).state =
                      const FarmHistoryFilter();
                },
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final range = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 1)),
                  );
                  if (range == null) return;
                  ref.read(farmHistoryFilterProvider.notifier).state = filter.copyWith(
                    from: range.start,
                    to: range.end.add(const Duration(days: 1)),
                  );
                },
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                  filter.from == null
                      ? 'Date range'
                      : '${filter.from!.toLocal().toString().split(' ').first} → ${filter.to!.toLocal().toString().split(' ').first}',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scanTile(FarmScan scan, ThemeData theme) {
    return AppCard(
      padding: AppTokens.spaceL,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  scan.farmName,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                _formatDate(scan.createdAt),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXS),
          Text(scan.summaryText, style: theme.textTheme.bodyMedium),
          if (scan.notes != null && scan.notes!.isNotEmpty) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text('Notes: ${scan.notes}', style: theme.textTheme.bodySmall),
          ],
          if (scan.locationLabel != null) ...[
            const SizedBox(height: AppTokens.spaceXS),
            Text('Location: ${scan.locationLabel}', style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: AppTokens.spaceS),
          Row(
            children: [
              SecondaryAction(
                label: 'Edit',
                icon: Icons.edit_outlined,
                onPressed: () => _editScan(scan),
              ),
              const SizedBox(width: AppTokens.spaceS),
              SecondaryAction(
                label: 'Delete',
                icon: Icons.delete_outline,
                onPressed: () => _deleteScan(scan),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _editScan(FarmScan scan) async {
    final counts = ValueNotifier<FarmCounts>(scan.counts);
    final notesCtrl = TextEditingController(text: scan.notes ?? '');
    final farmCtrl = TextEditingController(text: scan.farmName);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Edit scan'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: farmCtrl,
                  decoration: const InputDecoration(labelText: 'Farm name'),
                ),
                const SizedBox(height: AppTokens.spaceS),
                for (final fc in FarmClass.values)
                  ValueListenableBuilder<FarmCounts>(
                    valueListenable: counts,
                    builder: (_, c, __) => Row(
                      children: [
                        Expanded(child: Text(fc.label)),
                        IconButton(
                          onPressed: () => counts.value = c.adjusted(fc, -1),
                          icon: const Icon(Icons.remove),
                        ),
                        Text('${c.of(fc)}'),
                        IconButton(
                          onPressed: () => counts.value = c.adjusted(fc, 1),
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: AppTokens.spaceS),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(labelText: 'Notes'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final repo = ref.read(farmRepositoryProvider);
                await repo.update(
                  scan.copyWith(
                    farmName: farmCtrl.text.trim().isEmpty
                        ? scan.farmName
                        : farmCtrl.text.trim(),
                    counts: counts.value,
                    notes: notesCtrl.text.trim().isEmpty
                        ? null
                        : notesCtrl.text.trim(),
                  ),
                );
                ref.invalidate(farmScansProvider);
                ref.invalidate(farmDashboardProvider);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    counts.dispose();
    notesCtrl.dispose();
    farmCtrl.dispose();
  }

  Future<void> _deleteScan(FarmScan scan) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete scan?'),
        content: Text('Delete scan for ${scan.farmName}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || scan.id == null) return;
    final repo = ref.read(farmRepositoryProvider);
    await repo.delete(scan.id!);
    ref.invalidate(farmScansProvider);
    ref.invalidate(farmDashboardProvider);
    AppFeedback.medium();
  }

  Future<void> _exportCsv() async {
    final repo = ref.read(farmRepositoryProvider);
    final filter = ref.read(farmHistoryFilterProvider);
    final scans = await repo.query(filter);
    final csv = buildFarmScansCsv(scans);
    await Clipboard.setData(ClipboardData(text: csv));
    String? path;
    try {
      path = await exportFarmScansCsv(scans: scans);
    } catch (_) {
      path = null;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          path == null
              ? 'CSV copied to clipboard.'
              : 'CSV copied to clipboard. Saved to $path',
        ),
      ),
    );
  }
}
