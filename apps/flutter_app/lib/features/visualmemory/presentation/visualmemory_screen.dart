import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/accessible_controls.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/observation.dart';
import '../data/observation_store.dart';
import 'visualmemory_controller.dart';

class VisualMemoryScreen extends ConsumerStatefulWidget {
  const VisualMemoryScreen({super.key, this.controller});

  final VisualMemoryController? controller;

  @override
  ConsumerState<VisualMemoryScreen> createState() => _VisualMemoryScreenState();
}

class _VisualMemoryScreenState extends ConsumerState<VisualMemoryScreen> {
  late final VisualMemoryController _controller;
  late final bool _ownsController;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        VisualMemoryController(
          storeLoader: () async => PreferencesObservationStore(
            await ref.read(sharedPreferencesProvider.future),
          ),
        );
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
        Builder(
          builder: (sheetContext) => _AddObservationForm(
            onSave: (values) => Navigator.of(sheetContext).pop(values),
          ),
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
    if (mounted) ref.invalidate(recentActivityProvider);
  }

  Future<void> _edit(Observation item) async {
    final result = await showAppSheet<Map<String, dynamic>>(
      context: context,
      title: 'Edit observation',
      children: [
        Builder(
          builder: (sheetContext) => _AddObservationForm(
            initialObservation: item,
            onSave: (values) => Navigator.of(sheetContext).pop(values),
          ),
        ),
      ],
    );
    if (result == null) return;
    await _controller.update(
      id: item.id,
      objectName: result['name'] as String,
      relativePosition: result['position'] as String,
      confidence: result['confidence'] as double,
      note: result['note'] as String?,
    );
    if (mounted) ref.invalidate(recentActivityProvider);
  }

  Future<void> _remove(String id) async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Delete observation?',
      message: 'This observation will be removed from this device.',
      confirmLabel: 'Delete',
    );
    if (confirmed == true) {
      await _controller.remove(id);
      if (mounted) ref.invalidate(recentActivityProvider);
    }
  }

  Future<void> _clearAll() async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Clear all observations?',
      message: 'Every saved observation will be removed from this device.',
      confirmLabel: 'Clear all',
    );
    if (confirmed == true) {
      _search.clear();
      await _controller.clear();
      if (mounted) ref.invalidate(recentActivityProvider);
    }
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
                onChanged: (value) {
                  _controller.setQuery(value);
                  setState(() {});
                },
                decoration: InputDecoration(
                  labelText: 'Search observations',
                  hintText: 'Object, position, or note',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _search.clear();
                            _controller.setQuery('');
                            setState(() {});
                          },
                        ),
                ),
              ),
              if (!_controller.isEmpty || _controller.errorMessage != null) ...[
                const SizedBox(height: AppTokens.spaceL),
                Wrap(
                  spacing: AppTokens.spaceS,
                  runSpacing: AppTokens.spaceS,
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
              ],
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
              onTap: () => _edit(item),
              leading: const Icon(Icons.place_outlined),
              title: Text(item.objectName),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.relativePosition.isEmpty ? 'No position recorded' : item.relativePosition}'
                    ' · ${(item.confidence * 100).toStringAsFixed(0)}%',
                  ),
                  Text(_formatTimestamp(item.createdAt)),
                  if (item.note != null && item.note!.isNotEmpty) ...[
                    const SizedBox(height: AppTokens.spaceXS),
                    Text(item.note!),
                  ],
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.isStale()) ...[
                    const StatusPill(label: 'May be outdated', tone: StatusTone.warning),
                    const SizedBox(width: AppTokens.spaceXS),
                  ],
                  IconAction(
                    icon: Icons.edit_outlined,
                    label: 'Edit ${item.objectName}',
                    onPressed: () => _edit(item),
                  ),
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

  String _formatTimestamp(DateTime time) {
    final local = time.toLocal();
    final date = '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    final hm = '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
    final age = _formatRelativeAge(DateTime.now().difference(local));
    return '$date $hm · $age';
  }

  String _formatRelativeAge(Duration diff) {
    if (diff.isNegative || diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _AddObservationForm extends StatefulWidget {
  const _AddObservationForm({
    required this.onSave,
    this.initialObservation,
  });

  final void Function(Map<String, dynamic> values) onSave;
  final Observation? initialObservation;

  @override
  State<_AddObservationForm> createState() => _AddObservationFormState();
}

class _AddObservationFormState extends State<_AddObservationForm> {
  final _name = TextEditingController();
  final _position = TextEditingController();
  final _note = TextEditingController();
  double _confidence = 0.7;
  bool _nameTouched = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialObservation;
    if (initial != null) {
      _name.text = initial.objectName;
      _position.text = initial.relativePosition;
      _note.text = initial.note ?? '';
      _confidence = initial.confidence;
    }
    _name.addListener(_onNameChanged);
  }

  void _onNameChanged() {
    if (!mounted) return;
    if (_name.text.isNotEmpty) {
      _nameTouched = true;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _name.removeListener(_onNameChanged);
    _name.dispose();
    _position.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().isEmpty) {
      setState(() => _nameTouched = true);
      return;
    }
    widget.onSave({
      'name': _name.text,
      'position': _position.text,
      'note': _note.text,
      'confidence': _confidence,
    });
  }

  @override
  Widget build(BuildContext context) {
    final trimmedEmpty = _name.text.trim().isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          autofocus: widget.initialObservation == null,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'Object name',
            hintText: 'e.g. bottle',
            helperText: !_nameTouched && trimmedEmpty ? 'Required — enter an object name' : null,
            errorText: _nameTouched && trimmedEmpty ? 'Object name is required' : null,
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _position,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Last relative position',
            hintText: 'e.g. on the table, to my left',
          ),
        ),
        const SizedBox(height: AppTokens.spaceM),
        TextField(
          controller: _note,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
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
          onPressed: trimmedEmpty ? null : _submit,
        ),
      ],
    );
  }
}
