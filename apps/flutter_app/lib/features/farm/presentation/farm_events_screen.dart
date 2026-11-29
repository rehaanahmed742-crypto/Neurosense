import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../data/farm_providers.dart';
import '../data/farm_scan_repository.dart';
import '../domain/farm_models.dart';

class FarmEventsScreen extends ConsumerStatefulWidget {
  const FarmEventsScreen({super.key});

  @override
  ConsumerState<FarmEventsScreen> createState() => _FarmEventsScreenState();
}

class _FarmEventsScreenState extends ConsumerState<FarmEventsScreen> {
  String? _farmFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repo = ref.watch(farmRepositoryProvider);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppTokens.spaceL),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        labelText: 'Farm name filter',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => setState(() => _farmFilter = v.trim().isEmpty ? null : v.trim()),
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceS),
                  PrimaryAction(
                    label: 'Add event',
                    icon: Icons.add,
                    onPressed: () => _addEvent(context, repo),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<FarmEvent>>(
                future: repo.listEvents(farmName: _farmFilter),
                builder: (context, snap) {
                  final events = snap.data ?? const [];
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (events.isEmpty) {
                    return Center(child: Text('No events yet.', style: theme.textTheme.bodyLarge));
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.all(AppTokens.spaceL),
                    itemCount: events.length,
                    itemBuilder: (context, i) => _eventTile(events[i], repo, theme),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _eventTile(FarmEvent e, FarmScanRepository repo, ThemeData theme) {
    return AppCard(
      padding: AppTokens.spaceL,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${e.type.label} — ${e.farmName}', style: theme.textTheme.titleMedium),
                Text(_fmt(e.date), style: theme.textTheme.bodySmall),
                if (e.count != null) Text('Count: ${e.count}', style: theme.textTheme.bodySmall),
                if (e.notes != null && e.notes!.isNotEmpty)
                  Text(e.notes!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (e.id != null) await repo.deleteEvent(e.id!);
              setState(() {});
              AppFeedback.medium();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _addEvent(BuildContext context, FarmScanRepository repo) async {
    final farmCtrl = TextEditingController(text: _farmFilter ?? ref.read(lastUsedFarmNameProvider));
    final countCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    FarmEventType type = FarmEventType.feeding;
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('Add farm event'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: farmCtrl, decoration: const InputDecoration(labelText: 'Farm name')),
                const SizedBox(height: AppTokens.spaceS),
                DropdownButton<FarmEventType>(
                  value: type,
                  isExpanded: true,
                  items: [
                    for (final t in FarmEventType.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: (v) => setSt(() => type = v ?? type),
                ),
                const SizedBox(height: AppTokens.spaceS),
                TextField(controller: countCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Count (optional)')),
                const SizedBox(height: AppTokens.spaceS),
                TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'Notes (optional)')),
                const SizedBox(height: AppTokens.spaceS),
                TextButton(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                    );
                    if (picked != null) setSt(() => date = picked);
                  },
                  child: Text('Date: ${_fmt(date)}'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok == true && farmCtrl.text.trim().isNotEmpty) {
      await repo.insertEvent(FarmEvent(
        farmName: farmCtrl.text.trim(),
        type: type,
        date: date,
        count: int.tryParse(countCtrl.text.trim()),
        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
      ));
      setState(() {});
      AppFeedback.medium();
    }
    farmCtrl.dispose();
    countCtrl.dispose();
    notesCtrl.dispose();
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

}

