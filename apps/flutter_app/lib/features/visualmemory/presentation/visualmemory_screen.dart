import 'package:flutter/material.dart';

import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/accessible_controls.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import 'visualmemory_controller.dart';

class VisualMemoryScreen extends StatefulWidget {
  const VisualMemoryScreen({super.key, this.controller});

  final VisualMemoryController? controller;

  @override
  State<VisualMemoryScreen> createState() => _VisualMemoryScreenState();
}

class _VisualMemoryScreenState extends State<VisualMemoryScreen> {
  late final VisualMemoryController _controller;
  late final bool _ownsController;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? VisualMemoryController();
    _ownsController = widget.controller == null;
    _controller.addListener(_changed);
    _controller.load();
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (_ownsController) _controller.dispose();
    _search.dispose();
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _add() async {
    final result = await showAppSheet<Map<String, dynamic>>(
      context: context,
      title: 'Add observation',
      children: [
        _AddObservationForm(
          onSave: (values) => Navigator.of(context).pop(values),
        ),
      ],
    );
    if (result == null) return;
    await _controller.add(
      objectName: result['name'] as String,
      relativePosition: result['position'] as String,
      confidence: result['confidence'] as double,
      note: result['note'] as String?,
    );
  }

  Future<void> _remove(String id) async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Delete observation?',
      message: 'This observation will be removed from this device.',
      confirmLabel: 'Delete',
    );
    if (confirmed == true) await _controller.remove(id);
  }

  Future<void> _clearAll() async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Clear all observations?',
      message: 'Every saved observation will be removed from this device.',
      confirmLabel: 'Clear all',
    );
    if (confirmed == true) await _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.psychology_outlined, size: 30, color: theme.colorScheme.primary),
                  const SizedBox(width: AppTokens.spaceM),
                  Expanded(child: Text('VisualMemory', style: theme.textTheme.headlineMedium)),
                ],
              ),
              const SizedBox(height: AppTokens.spaceS),
              const StatusPill(label: 'Local only', tone: StatusTone.success),
              const SizedBox(height: AppTokens.spaceL),
              Text(
                'Only observations you approve are saved. A remembered location may be '
                'outdated — it is never a claim that the object is still there.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppTokens.spaceL),
              TextField(
                controller: _search,
                onChanged: _controller.setQuery,
                decoration: const InputDecoration(
                  labelText: 'Search observations',
                  hintText: 'Object name',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              const SizedBox(height: AppTokens.spaceL),
              Wrap(
                spacing: AppTokens.spaceS,
                children: [
                  PrimaryAction(
                    label: 'Add observation',
                    icon: Icons.add,
                    onPressed: _add,
                  ),
                  if (!_controller.isEmpty)
                    SecondaryAction(
                      label: 'Clear all',
                      icon: Icons.delete_outline,
                      onPressed: _clearAll,
                    ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceXL),
              _list(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(ThemeData theme) {
    if (_controller.errorMessage != null) {
      return ErrorState(message: _controller.errorMessage!, onRetry: _controller.load);
    }
    final items = _controller.visible;
    if (items.isEmpty) {
      return EmptyState(
        icon: Icons.inbox_outlined,
        title: _controller.isEmpty ? 'Nothing saved yet' : 'No matching observations',
        message: _controller.isEmpty
            ? 'Add an observation to remember where you last saw something.'
            : 'Try a different search term.',
        actionLabel: _controller.isEmpty ? 'Add observation' : null,
        onAction: _controller.isEmpty ? _add : null,
      );
    }
    return AppCard(
      padding: AppTokens.spaceS,
      child: Column(
        children: [
          for (final item in items)
            ListTile(
              leading: const Icon(Icons.place_outlined),
              title: Text(item.objectName),
              subtitle: Text(
                '${item.relativePosition.isEmpty ? 'No position recorded' : item.relativePosition}'
                ' · ${_formatTime(item.createdAt)}'
                ' · ${(item.confidence * 100).toStringAsFixed(0)}%',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.isStale())
                    const StatusPill(label: 'May be outdated', tone: StatusTone.warning),
                  IconAction(
                    icon: Icons.delete_outline,
                    label: 'Delete ${item.objectName}',
                    onPressed: () => _remove(item.id),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _formatTime(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

class _AddObservationForm extends StatefulWidget {
  const _AddObservationForm({required this.onSave});

  final void Function(Map<String, dynamic> values) onSave;

  @override
  State<_AddObservationForm> createState() => _AddObservationFormState();
}

class _AddObservationFormState extends State<_AddObservationForm> {
  final _name = TextEditingController();
  final _position = TextEditingController();
  final _note = TextEditingController();
  double _confidence = 0.7;

  @override
  void dispose() {
    _name.dispose();
    _position.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Object name', hintText: 'e.g. bottle'),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _position,
          decoration: const InputDecoration(
            labelText: 'Last relative position',
            hintText: 'e.g. on the table, to my left',
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _note,
          decoration: const InputDecoration(labelText: 'Note (optional)'),
        ),
        const SizedBox(height: AppTokens.spaceM),
        AccessibleSlider(
          label: 'Confidence',
          value: _confidence,
          min: 0.0,
          max: 1.0,
          divisions: 10,
          valueLabel: '${(_confidence * 100).toStringAsFixed(0)}%',
          onChanged: (value) => setState(() => _confidence = value),
        ),
        const SizedBox(height: AppTokens.spaceL),
        PrimaryAction(
          label: 'Save observation',
          icon: Icons.save_outlined,
          onPressed: _name.text.trim().isEmpty
              ? null
              : () => widget.onSave({
                    'name': _name.text,
                    'position': _position.text,
                    'note': _note.text,
                    'confidence': _confidence,
                  }),
        ),
      ],
    );
  }
}
