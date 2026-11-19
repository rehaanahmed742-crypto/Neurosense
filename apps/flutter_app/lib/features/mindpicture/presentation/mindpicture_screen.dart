import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class MindPictureScreen extends StatelessWidget {
  const MindPictureScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 2,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.mindPicture,
          description: 'Understand your surroundings through object detection, text reading '
              'and spoken descriptions.',
          icon: Icons.visibility_outlined,
          status: 'Descriptions only from objects the model actually observes',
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
                Text('• Camera permission and an object-detection / OCR model.'),
                Text('• Depth information before any distance is mentioned.'),
                Text('• Adjustable speech speed and a repeat-last-description control.'),
                SizedBox(height: 12),
                Text('The app never invents scene details, and it will not give exact '
                    'distances without suitable depth data.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => context.go(AppRoutes.settings),
          icon: const Icon(Icons.settings_outlined),
          label: const Text('Adjust speech settings'),
        ),
      ],
    );
  }
}
