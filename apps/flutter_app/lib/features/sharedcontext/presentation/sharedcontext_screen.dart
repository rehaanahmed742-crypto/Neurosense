import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/conversation_message.dart';
import '../data/conversation_store.dart';
import 'sharedcontext_controller.dart';

class SharedContextScreen extends ConsumerStatefulWidget {
  const SharedContextScreen({super.key, this.controller});

  /// Injectable for widget tests; the app uses its own instance.
  final SharedContextController? controller;

  @override
  ConsumerState<SharedContextScreen> createState() => _SharedContextScreenState();
}

class _SharedContextScreenState extends ConsumerState<SharedContextScreen> {
  late final SharedContextController _controller;
  final _draftController = TextEditingController();
  late final bool _ownsController;
  String _channel = 'speech';
  String _sender = 'blind_user';
  bool _bannerDismissed = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        SharedContextController(
          storeLoader: () async => PreferencesConversationStore(
            await ref.read(sharedPreferencesProvider.future),
          ),
        );
    final initialRate = ref.read(settingsProvider).value?.speechRate;
    if (initialRate != null) _controller.speechRate = initialRate;
    _controller.addListener(_onChanged);
    _controller.initialize();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (_ownsController) _controller.dispose();
    _draftController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    if (_draftController.text != _controller.draft) {
      final oldText = _draftController.text;
      final newText = _controller.draft;
      final oldSelection = _draftController.selection;
      final nextSelection = oldText.isEmpty || !oldSelection.isValid
          ? TextSelection.collapsed(offset: newText.length)
          : TextSelection(
              baseOffset: oldSelection.baseOffset.clamp(0, newText.length),
              extentOffset: oldSelection.extentOffset.clamp(0, newText.length),
            );
      _draftController.value = TextEditingValue(
        text: newText,
        selection: nextSelection,
      );
    }
    if (_controller.errorMessage != null || _controller.status == SharedContextStatus.error) {
      _bannerDismissed = false;
    }
    setState(() {});
  }

  Future<void> _confirm() async {
    await _controller.confirmDraft(
      sender: _sender,
      channel: _channel,
      provenance: _channel == 'speech' ? 'speech' : 'typed',
    );
    if (!mounted) return;
    _draftController.clear();
    ref.invalidate(recentActivityProvider);
  }

  Future<void> _copyMessage(ConversationMessage message) async {
    await Clipboard.setData(ClipboardData(text: message.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Message copied to clipboard.')),
    );
  }

  Future<void> _editMessage(ConversationMessage message) async {
    final updatedText = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _EditMessageDialog(initialText: message.text),
    );
    if (updatedText == null || updatedText.trim().isEmpty) return;
    await _controller.editMessage(message.id, updatedText);
    if (mounted) ref.invalidate(recentActivityProvider);
  }

  Future<void> _deleteMessage(ConversationMessage message) async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Delete message?',
      message: 'This message will be removed from this device.',
      confirmLabel: 'Delete',
    );
    if (confirmed == true) {
      await _controller.deleteMessage(message.id);
      if (mounted) ref.invalidate(recentActivityProvider);
    }
  }

  void _lookupInIsl(ConversationMessage message) {
    ref.read(pendingIslLookupQueryProvider.notifier).state = message.text;
    ref.read(pendingSignLanguageProvider.notifier).state =
        message.channel == 'asl' ? 'asl' : 'isl';
    ref.read(pendingGestureMindSectionProvider.notifier).state = 'reference';
    if (GoRouter.maybeOf(context) != null) {
      context.go(AppRoutes.gestureMind);
    }
  }

  Future<void> _clearConversation() async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Clear conversation?',
      message: 'All saved messages will be removed from this device.',
      confirmLabel: 'Clear',
    );
    if (confirmed == true) {
      await _controller.clearConversation();
      if (mounted) ref.invalidate(recentActivityProvider);
    }
  }

  void _dismissBanner() {
    setState(() => _bannerDismissed = true);
    _controller.dismissError();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (_, next) {
      final rate = next.value?.speechRate;
      if (rate != null) _controller.speechRate = rate;
    });
    final currentRate = ref.watch(settingsProvider).value?.speechRate;
    if (currentRate != null) _controller.speechRate = currentRate;

    final theme = Theme.of(context);
    final showBanner = !_bannerDismissed &&
        (_controller.errorMessage != null ||
            _controller.status == SharedContextStatus.error ||
            _controller.status == SharedContextStatus.unsupported);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.gutterMobile,
        AppTokens.spaceXL,
        AppTokens.gutterMobile,
        AppTokens.spaceXXXL,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(theme),
              const SizedBox(height: AppTokens.spaceL),
              if (showBanner) ...[
                _statusBanner(theme),
                const SizedBox(height: AppTokens.spaceL),
              ],
              _speechCard(theme),
              const SizedBox(height: AppTokens.spaceXL),
              const SectionHeader(title: 'Conversation'),
              const SizedBox(height: AppTokens.spaceL),
              _conversation(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SharedContext', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppTokens.spaceXS),
              Text(
                'Speech and text stay in the conversation exactly as intended.',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        if (_controller.hasMessages)
          IconAction(
            icon: Icons.delete_outline,
            label: 'Clear conversation',
            onPressed: _clearConversation,
          ),
      ],
    );
  }

  Widget _statusBanner(ThemeData theme) {
    final tokens = AppTokens.of(dark: theme.brightness == Brightness.dark);
    final isPermission = (_controller.errorMessage ?? '').toLowerCase().contains('permission');
    final isTtsError = (_controller.errorMessage ?? '').startsWith('Speech output failed') ||
        (_controller.errorMessage ?? '').startsWith('Could not stop speech output');
    final isUnsupported = !isTtsError && _controller.status == SharedContextStatus.unsupported;
    final accent = isUnsupported ? tokens.warning : tokens.negative;
    final title = isPermission
        ? 'Microphone permission needed'
        : isUnsupported
            ? 'Speech recognition unavailable'
            : 'Notice';
    final message = _controller.errorMessage ??
        'Speech recognition is not available on this device. Text input still works.';

    return Semantics(
      liveRegion: true,
      label: '$title. $message',
      child: AppCard(
        accentColor: accent,
        padding: AppTokens.spaceL,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isPermission
                      ? Icons.mic_off_outlined
                      : isUnsupported
                          ? Icons.warning_amber_outlined
                          : Icons.error_outline,
                  color: accent,
                ),
                const SizedBox(width: AppTokens.spaceM),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppTokens.spaceXS),
                      Text(message, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                IconAction(
                  icon: Icons.close,
                  label: 'Dismiss notice',
                  onPressed: _dismissBanner,
                ),
              ],
            ),
            const SizedBox(height: AppTokens.spaceS),
            Wrap(
              spacing: AppTokens.spaceS,
              runSpacing: AppTokens.spaceS,
              children: [
                if (isPermission) ...[
                  SecondaryAction(
                    label: 'Grant permission',
                    icon: Icons.check,
                    onPressed: _controller.startListening,
                  ),
                  const TextButton(
                    onPressed: openAppSettings,
                    child: Text('Open settings'),
                  ),
                ] else if (isUnsupported && _channel == 'speech')
                  SecondaryAction(
                    label: 'Use Text mode',
                    icon: Icons.keyboard_outlined,
                    onPressed: () {
                      setState(() => _channel = 'text');
                    },
                  )
                else if (_controller.status == SharedContextStatus.error)
                  SecondaryAction(
                    label: 'Try again',
                    icon: Icons.refresh,
                    onPressed: _controller.startListening,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _speechCard(ThemeData theme) {
    final listening = _controller.isListening;
    final isTextMode = _channel == 'text';
    final statusLabel = listening
        ? 'Listening'
        : _controller.status == SharedContextStatus.initializing
            ? 'Preparing'
            : (!isTextMode && _controller.status == SharedContextStatus.unsupported)
                ? 'Speech unavailable'
                : 'Ready';
    final statusTone = listening
        ? StatusTone.info
        : (!isTextMode && _controller.status == SharedContextStatus.unsupported)
            ? StatusTone.warning
            : StatusTone.neutral;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(
                label: statusLabel,
                tone: statusTone,
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          TextField(
            controller: _draftController,
            keyboardType: isTextMode ? TextInputType.text : TextInputType.multiline,
            textInputAction: isTextMode ? TextInputAction.send : TextInputAction.newline,
            minLines: 1,
            maxLines: isTextMode ? 4 : 3,
            onChanged: _controller.updateDraft,
            onSubmitted: isTextMode ? (_) => _confirm() : null,
            decoration: InputDecoration(
              labelText: isTextMode
                  ? 'Type a message'
                  : 'Transcript — edit before confirming',
              hintText: isTextMode ? 'Type a message to send…' : 'Speak or type a message…',
            ),
          ),
          const SizedBox(height: AppTokens.spaceL),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment<String>(
                value: 'speech',
                label: Text('Speech'),
                icon: Icon(Icons.mic_outlined),
              ),
              ButtonSegment<String>(
                value: 'text',
                label: Text('Text'),
                icon: Icon(Icons.keyboard_outlined),
              ),
            ],
            selected: {_channel},
            onSelectionChanged: (selection) {
              final next = selection.first;
              setState(() => _channel = next);
              if (next == 'text' && _controller.isListening) {
                _controller.stopListening();
              }
            },
          ),
          const SizedBox(height: AppTokens.spaceM),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              ChoiceChip(
                label: const Text('Blind user'),
                selected: _sender == 'blind_user',
                onSelected: (_) => setState(() => _sender = 'blind_user'),
              ),
              ChoiceChip(
                label: const Text('Non-speaking user'),
                selected: _sender == 'non_speaking_user',
                onSelected: (_) => setState(() => _sender = 'non_speaking_user'),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              if (isTextMode)
                PrimaryAction(
                  label: 'Send',
                  icon: Icons.send,
                  onPressed: _controller.draft.trim().isEmpty ? null : _confirm,
                )
              else ...[
                PrimaryAction(
                  label: listening ? 'Stop listening' : 'Start listening',
                  icon: listening ? Icons.stop : Icons.mic,
                  onPressed: listening
                      ? _controller.stopListening
                      : () {
                          setState(() => _bannerDismissed = false);
                          _controller.startListening();
                        },
                ),
                SecondaryAction(
                  label: 'Confirm & add',
                  icon: Icons.check,
                  onPressed: _controller.draft.trim().isEmpty ? null : _confirm,
                ),
              ],
              SecondaryAction(
                label: 'Speak draft',
                icon: Icons.volume_up,
                onPressed: _controller.draft.trim().isEmpty
                    ? null
                    : () => _controller.speak(_controller.draft),
              ),
              if (!isTextMode || _controller.isSpeaking)
                SecondaryAction(
                  label: 'Stop speaking',
                  icon: Icons.volume_off,
                  onPressed: _controller.stopSpeaking,
                ),
              TextButton(
                onPressed: _controller.draft.isEmpty ? null : _controller.clearDraft,
                child: const Text('Clear text'),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          if (!isTextMode) ...[
            Text(
              'Android speech recognition may require network or cloud speech services '
              'depending on your device configuration. Text mode and speech output stay offline.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceS),
          ],
          Text(
            'Your text is never silently rewritten. Use "Look up in ISL" or "Look up in ASL" on any message '
            'to open it in GestureMind Reference.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _conversation(ThemeData theme) {
    if (!_controller.hasMessages) {
      return const EmptyState(
        icon: Icons.forum_outlined,
        title: 'No messages yet',
        message: 'Speak or type a message, confirm it, then read or speak it aloud.',
      );
    }
    return AppCard(
      padding: AppTokens.spaceS,
      child: Column(
        children: [
          for (final message in _controller.messages)
            _MessageBubble(
              message: message,
              onSpeak: () => _controller.speak(message.text),
              onCopy: () => _copyMessage(message),
              onEdit: () => _editMessage(message),
              onDelete: () => _deleteMessage(message),
              onLookupIsl: () => _lookupInIsl(message),
            ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.onSpeak,
    required this.onCopy,
    required this.onEdit,
    required this.onDelete,
    required this.onLookupIsl,
  });

  final ConversationMessage message;
  final VoidCallback onSpeak;
  final VoidCallback onCopy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onLookupIsl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mine = message.sender == 'blind_user';
    final senderLabel = mine ? 'Blind user' : 'Non-speaking user';
    final timestamp =
        '${message.createdAt.hour.toString().padLeft(2, '0')}:'
        '${message.createdAt.minute.toString().padLeft(2, '0')}';
    final editedPart = message.edited ? ', edited' : '';

    return Semantics(
      label: '$senderLabel, ${message.provenanceLabel}$editedPart, ${message.text}',
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(mine ? Icons.hearing : Icons.back_hand, size: 18),
        ),
        title: Text(message.text),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: AppTokens.spaceXS),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppTokens.spaceS,
                runSpacing: AppTokens.spaceXS,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('$senderLabel · $timestamp'),
                  _BubbleTag(label: message.provenanceLabel),
                  if (message.edited) const _BubbleTag(label: 'edited'),
                ],
              ),
              const SizedBox(height: AppTokens.spaceXS),
              Wrap(
                spacing: AppTokens.spaceXS,
                runSpacing: AppTokens.spaceXS,
                children: [
                  TextButton.icon(
                    onPressed: onSpeak,
                    icon: const Icon(Icons.volume_up, size: 18),
                    label: const Text('Speak'),
                  ),
                  TextButton.icon(
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: const Text('Copy'),
                  ),
                  TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                  TextButton.icon(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Delete'),
                  ),
                  TextButton.icon(
                    onPressed: onLookupIsl,
                    icon: const Icon(Icons.sign_language_outlined, size: 18),
                    label: Text(
                      message.channel == 'asl'
                          ? 'Look up in ASL'
                          : 'Look up in ISL',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        trailing: Icon(
          mine ? Icons.hearing : Icons.chat_bubble_outline,
          size: 16,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _BubbleTag extends StatelessWidget {
  const _BubbleTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _EditMessageDialog extends StatefulWidget {
  const _EditMessageDialog({required this.initialText});

  final String initialText;

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSave = _controller.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Text('Edit message'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 1,
        maxLines: 4,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          labelText: 'Message text',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        PrimaryAction(
          label: 'Save',
          onPressed: canSave ? () => Navigator.of(context).pop(_controller.text) : null,
        ),
      ],
    );
  }
}
