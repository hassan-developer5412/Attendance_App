import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/features/dashboard/presentation/dashboard_shell.dart';

/// Home screen that delegates to the responsive [DashboardShell].
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, this.hydrateOnEnter = false});

  final bool hydrateOnEnter;

  @override
  Widget build(BuildContext context) {
    return DashboardShell(waitForInitialHydration: hydrateOnEnter);
  }
}
