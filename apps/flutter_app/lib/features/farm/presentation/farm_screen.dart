import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'farm_count_screen.dart';
import 'farm_dashboard_screen.dart';
import 'farm_events_screen.dart';
import 'farm_farms_screen.dart';
import 'farm_history_screen.dart';

class FarmScreen extends ConsumerStatefulWidget {
  const FarmScreen({super.key});

  @override
  ConsumerState<FarmScreen> createState() => _FarmScreenState();
}

class _FarmScreenState extends ConsumerState<FarmScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Farm Manager'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Count', icon: Icon(Icons.camera_alt_outlined)),
            Tab(text: 'History', icon: Icon(Icons.history)),
            Tab(text: 'Farms', icon: Icon(Icons.home_work_outlined)),
            Tab(text: 'Events', icon: Icon(Icons.event_note_outlined)),
            Tab(text: 'Dashboard', icon: Icon(Icons.dashboard_outlined)),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: const [
          FarmCountScreen(),
          FarmHistoryScreen(),
          FarmFarmsScreen(),
          FarmEventsScreen(),
          FarmDashboardScreen(),
        ],
      ),
    );
  }
}
