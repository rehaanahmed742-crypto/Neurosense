import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accessibility/feedback.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../data/farm_providers.dart';
import '../data/farm_scan_repository.dart';
import '../domain/farm_models.dart';

class FarmFarmsScreen extends ConsumerStatefulWidget {
  const FarmFarmsScreen({super.key});

  @override
  ConsumerState<FarmFarmsScreen> createState() => _FarmFarmsScreenState();
}

class _FarmFarmsScreenState extends ConsumerState<FarmFarmsScreen> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repo = ref.watch(farmRepositoryProvider);
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<List<FarmProfile>>(
          future: repo.listFarms(),
          builder: (context, snap) {
            final farms = snap.data ?? const [];
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            return ListView(
              padding: const EdgeInsets.all(AppTokens.spaceL),
              children: [
                PrimaryAction(
                  label: 'Add farm',
                  icon: Icons.add,
                  expand: true,
                  onPressed: () => _addFarm(context, repo),
                ),
                const SizedBox(height: AppTokens.spaceL),
                if (farms.isEmpty)
                  Text('No farms registered yet.', style: theme.textTheme.bodyLarge)
                else
                  for (final farm in farms) _farmTile(farm, repo, theme),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _farmTile(FarmProfile farm, FarmScanRepository repo, ThemeData theme) {
    return AppCard(
      padding: AppTokens.spaceL,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(farm.name, style: theme.textTheme.titleMedium)),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (farm.id != null) await repo.deleteFarm(farm.id!);
                  setState(() {});
                  AppFeedback.medium();
                },
              ),
            ],
          ),
          if (farm.locationLabel != null)
            Text('Location: ${farm.locationLabel}', style: theme.textTheme.bodySmall),
          if (farm.notes != null && farm.notes!.isNotEmpty)
            Text(farm.notes!, style: theme.textTheme.bodySmall),
          if (farm.animalTypes.isNotEmpty)
            Text('Animals: ${farm.animalTypes.join(', ')}', style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Future<void> _addFarm(BuildContext context, FarmScanRepository repo) async {
    final nameCtrl = TextEditingController();
    final locCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add farm'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Farm name')),
            const SizedBox(height: AppTokens.spaceS),
            TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Location (optional)')),
            const SizedBox(height: AppTokens.spaceS),
            TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await repo.upsertFarm(FarmProfile(
        name: nameCtrl.text.trim(),
        locationLabel: locCtrl.text.trim().isEmpty ? null : locCtrl.text.trim(),
        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
        createdAt: DateTime.now(),
      ));
      ref.read(lastUsedFarmNameProvider.notifier).state = nameCtrl.text.trim();
      setState(() {});
      AppFeedback.medium();
    }
    nameCtrl.dispose();
    locCtrl.dispose();
    notesCtrl.dispose();
  }
}
