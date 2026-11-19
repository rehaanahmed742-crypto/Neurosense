import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class VisualMemoryScreen extends StatelessWidget {
  const VisualMemoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 5,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.visualMemory,
          description: 'Save observations you approve, then search them later by voice or text.',
          icon: Icons.psychology_outlined,
          status: 'Local-first storage with delete and clear controls',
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
            Text('How memory works', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            SizedBox(height: 12),
            Text('• You decide what to save; nothing is stored automatically.'),
            Text('• Each entry keeps the object name, last relative position, time and confidence.'),
            Text('• Entries can be searched, edited or deleted at any time.'),
            SizedBox(height: 12),
            Text('A remembered location may be out of date. The app will never claim that '
                'an object is still where it was last seen.'),
          ],
        ),
      ),
    );
  }
}
