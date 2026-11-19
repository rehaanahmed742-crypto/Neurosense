import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../shared/widgets/app_shell.dart';
import '../../../../shared/widgets/module_page.dart';

class ResearchLabScreen extends StatelessWidget {
  const ResearchLabScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedIndex: 7,
      child: Scaffold(
        body: ModulePage(
          title: AppStrings.researchLab,
          description: 'Reproducible dataset preparation, training and evaluation workflows.',
          icon: Icons.science_outlined,
          status: 'No experiment has been run in this workspace',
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
            Text('Research workflow', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            SizedBox(height: 12),
            Text('• Datasets are documented with source, licence and limitations.'),
            Text('• Training and test sets are split, especially across different signers.'),
            Text('• Reports include accuracy, macro-F1, precision, recall and a confusion matrix.'),
            Text('• Models are versioned and exported to the shared JSON format.'),
            SizedBox(height: 12),
            Text('No dataset, result or score is invented. Until an experiment is actually '
                'run with real data, this screen reports no metrics.'),
          ],
        ),
      ),
    );
  }
}
