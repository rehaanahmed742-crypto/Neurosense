import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class SharedContextScreen extends StatelessWidget {
  const SharedContextScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 3,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.sharedContext,
          description: 'A shared conversation bridge: speech in, text on screen, gesture or '
              'text reply, then speech out for the other person.',
          icon: Icons.forum_outlined,
          status: 'Conversation loop — no model loaded yet',
          body: _Content(),
        ),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text('Conversation flow', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            SizedBox(height: 12),
            Text('1. A question is spoken and converted to text.'),
            Text('2. The other person reads it on screen.'),
            Text('3. They reply with a gesture or by typing.'),
            Text('4. The reply is confirmed, then spoken aloud.'),
            SizedBox(height: 12),
            Text('Context can clarify an ambiguous gesture, but the original intended '
                'message is always preserved and shown before it is spoken.'),
          ],
        ),
      ),
    );
  }
}
