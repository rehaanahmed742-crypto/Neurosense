import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class SafePathScreen extends StatelessWidget {
  const SafePathScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 4,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.safePath,
          description: 'Supplementary environmental awareness with optional audio and '
              'haptic alerts.',
          icon: Icons.explore_outlined,
          status: 'Supplementary only — never a guaranteed safe path',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text('Important limits', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                SizedBox(height: 12),
                Text('• Does not replace a white cane, guide dog, or mobility aid.'),
                Text('• No distance is reported without suitable depth information.'),
                Text('• Uncertainty is shown and false alerts are minimised.'),
                Text('• Alerts need camera permission and an obstacle model.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => context.go(AppRoutes.settings),
          icon: const Icon(Icons.settings_outlined),
          label: const Text('Alert and speech settings'),
        ),
      ],
    );
  }
}
