import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/accessibility/caregiver_sos_service.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/conversation_message.dart';
import '../data/conversation_store.dart';
import '../data/ice_medical_card.dart';
import 'sharedcontext_controller.dart';

class SharedContextScreen extends ConsumerStatefulWidget {
  const SharedContextScreen({
    super.key,
    this.controller,
    this.iceStore,
    this.sosService,
  });

  /// Injectable for widget tests; the app uses its own instance.
  final SharedContextController? controller;

  /// Injectable ICE medical card store; defaults to [PreferencesIceCardStore].
  final IceCardStore? iceStore;

  /// Injectable SOS launcher; defaults to [CaregiverSosService].
  final CaregiverSosService? sosService;

  @override
  ConsumerState<SharedContextScreen> createState() => _SharedContextScreenState();
}

class _SharedContextScreenState extends ConsumerState<SharedContextScreen> {
  late final SharedContextController _controller;
  final _draftController = TextEditingController();
  late final bool _ownsController;
  IceCardStore? _resolvedIceStore;
  String _channel = 'speech';
  String _sender = 'blind_user';
  bool _bannerDismissed = false;

  CaregiverSosService get _sosService =>
      widget.sosService ?? CaregiverSosService();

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

  Future<IceCardStore> _getIceStore() async {
    if (widget.iceStore != null) return widget.iceStore!;
    if (_resolvedIceStore != null) return _resolvedIceStore!;
    final prefs = await ref.read(sharedPreferencesProvider.future);
    _resolvedIceStore = PreferencesIceCardStore(prefs);
    return _resolvedIceStore!;
  }

  Future<void> _openIceQuickCard() async {
    final store = await _getIceStore();
    final latest = await store.load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (dialogContext) => _IceQuickCardDialog(
        initialProfile: latest,
        store: store,
        sosService: _sosService,
        onProfileUpdated: (_) {},
      ),
    );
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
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
        ),
        const SizedBox(height: AppTokens.spaceM),
        Wrap(
          spacing: AppTokens.spaceS,
          runSpacing: AppTokens.spaceS,
          children: [
            PrimaryAction(
              label: 'ICE / Cannot Speak Card',
              icon: Icons.medical_information_outlined,
              onPressed: _openIceQuickCard,
            ),
          ],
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

class _IceQuickCardDialog extends StatefulWidget {
  const _IceQuickCardDialog({
    required this.initialProfile,
    required this.store,
    required this.sosService,
    required this.onProfileUpdated,
  });

  final IceMedicalProfile initialProfile;
  final IceCardStore store;
  final CaregiverSosService sosService;
  final ValueChanged<IceMedicalProfile> onProfileUpdated;

  @override
  State<_IceQuickCardDialog> createState() => _IceQuickCardDialogState();
}

class _IceQuickCardDialogState extends State<_IceQuickCardDialog> {
  late IceMedicalProfile _profile;

  @override
  void initState() {
    super.initState();
    _profile = widget.initialProfile;
  }

  Future<void> _editCard() async {
    final updated = await showDialog<IceMedicalProfile>(
      context: context,
      builder: (dialogContext) => _EditIceCardDialog(initialProfile: _profile),
    );
    if (updated == null) return;
    await widget.store.save(updated);
    if (!mounted) return;
    setState(() => _profile = updated);
    widget.onProfileUpdated(updated);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.highContrast(
      AppTokens.of(dark: theme.brightness == Brightness.dark),
    );
    final hasPhone = _profile.emergencyContactPhone.trim().isNotEmpty;

    return Dialog.fullscreen(
      child: Scaffold(
        backgroundColor: tokens.background,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTokens.spaceL),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: AppTokens.spaceS,
                      runSpacing: AppTokens.spaceS,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.medical_information_outlined,
                              color: tokens.warning,
                              size: 28,
                            ),
                            const SizedBox(width: AppTokens.spaceS),
                            Text(
                              'Emergency & Quick Card',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                color: tokens.ink,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: AppTokens.spaceS,
                          runSpacing: AppTokens.spaceS,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _editCard,
                              icon: const Icon(Icons.edit_outlined),
                              label: const Text('Edit ICE Card'),
                            ),
                            FilledButton.icon(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.close),
                              label: const Text('Close'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTokens.spaceL),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(AppTokens.spaceXL),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius:
                              BorderRadius.circular(AppTokens.radiusHero),
                          border: Border.all(
                            color: tokens.warning,
                            width: 3,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'I CANNOT SPEAK / READ THIS',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: tokens.warning,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: AppTokens.spaceM),
                            Text(
                              _profile.quickMessage.trim().isEmpty
                                  ? IceMedicalProfile.defaultProfile.quickMessage
                                  : _profile.quickMessage,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: tokens.ink,
                                height: 1.3,
                              ),
                            ),
                            if (_profile.fullName.trim().isNotEmpty) ...[
                              const SizedBox(height: AppTokens.spaceM),
                              Text(
                                'Name: ${_profile.fullName.trim()}',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: tokens.muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceL),
                    _IceSectionCard(
                      tokens: tokens,
                      title: 'Emergency Contact',
                      icon: Icons.contact_phone_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_profile.hasEmergencyContact) ...[
                            if (_profile.emergencyContactName.trim().isNotEmpty)
                              Text(
                                _profile.emergencyContactName.trim(),
                                style: theme.textTheme.titleLarge?.copyWith(
                                  color: tokens.ink,
                                ),
                              ),
                            if (_profile.emergencyContactPhone.trim().isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: AppTokens.spaceXS,
                                ),
                                child: Text(
                                  _profile.emergencyContactPhone.trim(),
                                  style: theme.textTheme.headlineSmall?.copyWith(
                                    color: tokens.accent,
                                  ),
                                ),
                              ),
                            const SizedBox(height: AppTokens.spaceM),
                            Wrap(
                              spacing: AppTokens.spaceS,
                              runSpacing: AppTokens.spaceS,
                              children: [
                                FilledButton.icon(
                                  onPressed: hasPhone
                                      ? () => widget.sosService.openDialer(
                                            _profile.emergencyContactPhone,
                                          )
                                      : null,
                                  icon: const Icon(Icons.call),
                                  label: const Text('Call Contact'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: hasPhone
                                      ? () => widget.sosService.openSms(
                                            _profile.emergencyContactPhone,
                                            _profile.sosDefaultMessage,
                                          )
                                      : null,
                                  icon: const Icon(Icons.sms_outlined),
                                  label: const Text('Send SMS'),
                                ),
                              ],
                            ),
                          ] else
                            Text(
                              'No emergency contact added yet. Tap "Edit ICE Card" to add one.',
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    _IceSectionCard(
                      tokens: tokens,
                      title: 'Blood Group',
                      icon: Icons.bloodtype_outlined,
                      child: Text(
                        _profile.bloodGroup.trim().isEmpty
                            ? 'Not specified'
                            : _profile.bloodGroup.trim(),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: tokens.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    _IceSectionCard(
                      tokens: tokens,
                      title: 'Allergies',
                      icon: Icons.warning_amber_outlined,
                      child: Text(
                        _profile.allergies.trim().isEmpty
                            ? 'None listed'
                            : _profile.allergies.trim(),
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: tokens.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTokens.spaceM),
                    _IceSectionCard(
                      tokens: tokens,
                      title: 'Medical Notes',
                      icon: Icons.notes_outlined,
                      child: Text(
                        _profile.medicalNotes.trim().isEmpty
                            ? 'None listed'
                            : _profile.medicalNotes.trim(),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: tokens.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IceSectionCard extends StatelessWidget {
  const _IceSectionCard({
    required this.tokens,
    required this.title,
    required this.icon,
    required this.child,
  });

  final AppColorTokens tokens;
  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppTokens.spaceL),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        border: Border.all(color: tokens.divider, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: tokens.accent, size: 22),
              const SizedBox(width: AppTokens.spaceS),
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: tokens.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          child,
        ],
      ),
    );
  }
}

class _EditIceCardDialog extends StatefulWidget {
  const _EditIceCardDialog({required this.initialProfile});

  final IceMedicalProfile initialProfile;

  @override
  State<_EditIceCardDialog> createState() => _EditIceCardDialogState();
}

class _EditIceCardDialogState extends State<_EditIceCardDialog> {
  late final TextEditingController _fullNameController;
  late final TextEditingController _contactNameController;
  late final TextEditingController _contactPhoneController;
  late final TextEditingController _bloodGroupController;
  late final TextEditingController _allergiesController;
  late final TextEditingController _medicalNotesController;
  late final TextEditingController _quickMessageController;
  late final TextEditingController _sosMessageController;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _fullNameController = TextEditingController(text: p.fullName);
    _contactNameController =
        TextEditingController(text: p.emergencyContactName);
    _contactPhoneController =
        TextEditingController(text: p.emergencyContactPhone);
    _bloodGroupController = TextEditingController(text: p.bloodGroup);
    _allergiesController = TextEditingController(text: p.allergies);
    _medicalNotesController = TextEditingController(text: p.medicalNotes);
    _quickMessageController = TextEditingController(text: p.quickMessage);
    _sosMessageController = TextEditingController(text: p.sosDefaultMessage);
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _contactNameController.dispose();
    _contactPhoneController.dispose();
    _bloodGroupController.dispose();
    _allergiesController.dispose();
    _medicalNotesController.dispose();
    _quickMessageController.dispose();
    _sosMessageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit ICE Card'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _fullNameController,
              decoration: const InputDecoration(labelText: 'Full name'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _contactNameController,
              decoration:
                  const InputDecoration(labelText: 'Emergency contact name'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _contactPhoneController,
              keyboardType: TextInputType.phone,
              decoration:
                  const InputDecoration(labelText: 'Emergency contact phone'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _bloodGroupController,
              decoration: const InputDecoration(labelText: 'Blood group'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _allergiesController,
              decoration: const InputDecoration(labelText: 'Allergies'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _medicalNotesController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Medical notes'),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _quickMessageController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Quick communication message',
              ),
            ),
            const SizedBox(height: AppTokens.spaceS),
            TextField(
              controller: _sosMessageController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'SOS SMS message'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        PrimaryAction(
          label: 'Save',
          onPressed: () {
            final quick = _quickMessageController.text.trim();
            final sos = _sosMessageController.text.trim();
            Navigator.of(context).pop(
              widget.initialProfile.copyWith(
                fullName: _fullNameController.text.trim(),
                emergencyContactName: _contactNameController.text.trim(),
                emergencyContactPhone: _contactPhoneController.text.trim(),
                bloodGroup: _bloodGroupController.text.trim(),
                allergies: _allergiesController.text.trim(),
                medicalNotes: _medicalNotesController.text.trim(),
                quickMessage: quick.isEmpty
                    ? IceMedicalProfile.defaultProfile.quickMessage
                    : quick,
                sosDefaultMessage: sos.isEmpty
                    ? IceMedicalProfile.defaultProfile.sosDefaultMessage
                    : sos,
              ),
            );
          },
        ),
      ],
    );
  }
}
