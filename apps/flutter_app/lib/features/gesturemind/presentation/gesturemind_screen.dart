import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class GestureMindScreen extends StatelessWidget {
  const GestureMindScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 1,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.gestureMind,
          description: 'Communicate with gestures, text and speech. Recognised gestures are '
              'shown as text and can be spoken aloud.',
          icon: Icons.back_hand_outlined,
          status: 'Isolated gesture recognition — not continuous sign-language translation',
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
                Text('What this module needs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                SizedBox(height: 12),
                Text('• Camera permission and a hand-landmark extractor.'),
                Text('• A dataset with proper source and licence.'),
                Text('• A model trained on real data before any prediction is shown.'),
                SizedBox(height: 12),
                Text('Uncertain predictions are labelled and can be corrected; the app '
                    'never silently replaces what you meant to say.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => context.go(AppRoutes.researchLab),
          icon: const Icon(Icons.science_outlined),
          label: const Text('Open Research Lab'),
        ),
      ],
    );
  }
}
