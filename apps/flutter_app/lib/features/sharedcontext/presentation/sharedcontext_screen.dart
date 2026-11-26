import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../app/providers.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../../shared/widgets/app_sheet.dart';
import '../../../../shared/widgets/state_view.dart';
import '../../../../shared/widgets/status_pill.dart';
import '../data/conversation_message.dart';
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

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? SharedContextController();
    _ownsController = widget.controller == null;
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
      _draftController.text = _controller.draft;
    }
    final rate = ref.read(settingsProvider).value?.speechRate;
    if (rate != null) _controller.speechRate = rate;
    setState(() {});
  }

  Future<void> _confirm() async {
    await _controller.confirmDraft(sender: _sender, channel: _channel);
    _draftController.clear();
  }

  Future<void> _clearConversation() async {
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Clear conversation?',
      message: 'All saved messages will be removed from this device.',
      confirmLabel: 'Clear',
    );
    if (confirmed == true) await _controller.clearConversation();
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
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(theme),
              const SizedBox(height: AppTokens.spaceL),
              if (_controller.status == SharedContextStatus.error &&
                  (_controller.errorMessage ?? '').contains('permission'))
                PermissionState(
                  title: 'Microphone permission needed',
                  message: _controller.errorMessage ?? 'Speech input needs microphone access.',
                  onRequest: _controller.startListening,
                  onOpenSettings: openAppSettings,
                )
              else if (_controller.status == SharedContextStatus.error)
                ErrorState(
                  message: _controller.errorMessage ?? 'Speech recognition failed.',
                  onRetry: _controller.startListening,
                )
              else if (_controller.status == SharedContextStatus.initializing)
                const LoadingState(message: 'Preparing speech recognition…')
              else if (_controller.status == SharedContextStatus.unsupported)
                const ErrorState(
                  message: 'Speech recognition is not available on this device. Text input still works.',
                  retryLabel: 'Dismiss',
                )
              else ...[
                _speechCard(theme),
                const SizedBox(height: AppTokens.spaceXL),
                const SectionHeader(title: 'Conversation'),
                const SizedBox(height: AppTokens.spaceL),
                _conversation(theme),
              ],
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

  Widget _speechCard(ThemeData theme) {
    final listening = _controller.isListening;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(
                label: listening ? 'Listening' : 'Ready',
                tone: listening ? StatusTone.info : StatusTone.neutral,
              ),
              const Spacer(),
              if (_controller.hasMessages)
                TextButton(
                  onPressed: _clearConversation,
                  child: const Text('Clear history'),
                ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceL),
          TextField(
            controller: _draftController,
            maxLines: 3,
            onChanged: _controller.updateDraft,
            decoration: const InputDecoration(
              labelText: 'Transcript — edit before confirming',
              hintText: 'Speak or type a message…',
            ),
          ),
          const SizedBox(height: AppTokens.spaceL),
          Wrap(
            spacing: AppTokens.spaceS,
            runSpacing: AppTokens.spaceS,
            children: [
              ChoiceChip(
                label: const Text('Speech'),
                selected: _channel == 'speech',
                onSelected: (_) => setState(() => _channel = 'speech'),
              ),
              ChoiceChip(
                label: const Text('Text'),
                selected: _channel == 'text',
                onSelected: (_) => setState(() => _channel = 'text'),
              ),
              const SizedBox(width: AppTokens.spaceS),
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
              PrimaryAction(
                label: listening ? 'Stop listening' : 'Start listening',
                icon: listening ? Icons.stop : Icons.mic,
                onPressed: listening ? _controller.stopListening : _controller.startListening,
              ),
              SecondaryAction(
                label: 'Confirm & add',
                icon: Icons.check,
                onPressed: _controller.draft.trim().isEmpty ? null : _confirm,
              ),
              SecondaryAction(
                label: 'Speak draft',
                icon: Icons.volume_up,
                onPressed: _controller.draft.trim().isEmpty
                    ? null
                    : () => _controller.speak(_controller.draft),
              ),
              TextButton(
                onPressed: _controller.draft.isEmpty ? null : _controller.clearDraft,
                child: const Text('Clear text'),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceM),
          Text(
            'Gesture replies are not integrated in this module. Your text is never silently rewritten.',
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
            _MessageBubble(message: message, onSpeak: () => _controller.speak(message.text)),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.onSpeak});

  final ConversationMessage message;
  final VoidCallback onSpeak;

  @override
  Widget build(BuildContext context) {
    final mine = message.sender == 'blind_user';
    return Semantics(
      label: '${mine ? 'Blind user' : 'Non-speaking user'}, ${message.channel}, ${message.text}',
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(mine ? Icons.hearing : Icons.back_hand, size: 18),
        ),
        title: Text(message.text),
        subtitle: Text(
          '${mine ? 'Blind user' : 'Non-speaking user'} · ${message.channel} · '
          '${message.createdAt.hour.toString().padLeft(2, '0')}:'
          '${message.createdAt.minute.toString().padLeft(2, '0')}',
        ),
        trailing: IconAction(icon: Icons.volume_up, label: 'Speak message', onPressed: onSpeak),
      ),
    );
  }
}
