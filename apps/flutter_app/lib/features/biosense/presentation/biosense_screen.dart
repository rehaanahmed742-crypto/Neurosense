import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class BioSenseScreen extends StatelessWidget {
  const BioSenseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 6,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.bioSense,
          description: 'Experimental animal sound and behaviour classification for research.',
          icon: Icons.graphic_eq_outlined,
          status: '${AppStrings.experimental} — classification only',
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
            Text('Scope of this module', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            SizedBox(height: 12),
            Text('• Records audio only after an explicit user action.'),
            Text('• Outputs are possible sound or behaviour classes with confidence scores.'),
            Text('• Results are kept separate from the accessibility modules.'),
            SizedBox(height: 12),
            Text('This module does not translate animal language or infer thoughts or '
                'emotions. It is not part of the core accessibility claims.'),
          ],
        ),
      ),
    );
  }
}
