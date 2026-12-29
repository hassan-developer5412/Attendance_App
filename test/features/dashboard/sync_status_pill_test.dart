import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/sync_status_pill.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    DatabaseHelper.setTestDatabase(db);
  });

  tearDown(() async {
    SyncService.instance.stop();
    SyncService.instance.resetStatusForTesting();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  Widget buildSubject(ThemeData theme) {
    return MaterialApp(
      theme: theme,
      home: const Scaffold(
        body: Center(child: SyncStatusPill()),
      ),
    );
  }

  testWidgets('renders neutral grey "No Internet" pill when offline',
      (WidgetTester tester) async {
    final connectivity = ConnectivityService.forTesting(initialOnline: false);
    addTearDown(connectivity.dispose);

    SyncService.instance.setConnectivityServiceForTesting(connectivity);
    SyncService.instance.resetStatusForTesting(
      state: SyncState.offline,
      pendingCount: 3,
      lastSyncedAt: DateTime.now().subtract(const Duration(minutes: 5)),
    );

    final theme = ThemeData(useMaterial3: true);
    final cs = theme.colorScheme;

    await tester.pumpWidget(buildSubject(theme));

    expect(find.text('No Internet'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);

    final textWidget = tester.widget<Text>(find.text('No Internet'));
    expect(textWidget.style?.color, cs.onSurfaceVariant);

    final iconWidget =
        tester.widget<Icon>(find.byIcon(Icons.wifi_off_rounded));
    expect(iconWidget.color, cs.onSurfaceVariant);

    final container = tester.widget<Container>(
      find.descendant(
        of: find.byType(SyncStatusPill),
        matching: find.byType(Container),
      ).first,
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, cs.surfaceContainerHighest);
    expect(
      (decoration.border! as Border).top.color,
      cs.outlineVariant,
    );
    expect(decoration.color, isNot(Colors.amber.withValues(alpha: 0.12)));
    expect(decoration.color, isNot(Colors.red.withValues(alpha: 0.12)));
  });

  testWidgets(
      'opens bottom sheet offline showing last synced and disabled Sync Now',
      (WidgetTester tester) async {
    final connectivity = ConnectivityService.forTesting(initialOnline: false);
    addTearDown(connectivity.dispose);

    SyncService.instance.setConnectivityServiceForTesting(connectivity);
    SyncService.instance.resetStatusForTesting(
      state: SyncState.offline,
      lastSyncedAt: DateTime.now().subtract(const Duration(minutes: 10)),
    );

    await tester.pumpWidget(buildSubject(ThemeData(useMaterial3: true)));

    await tester.tap(find.text('No Internet'));
    await tester.pumpAndSettle();

    expect(find.text('Sync queue'), findsOneWidget);
    expect(find.text('Last synced'), findsOneWidget);
    expect(find.text('10 minutes ago'), findsOneWidget);

    final syncNowButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Sync Now'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(syncNowButton.onPressed, isNull);
  });

  testWidgets('renders "Synced" pill when online and idle',
      (WidgetTester tester) async {
    final connectivity = ConnectivityService.forTesting(initialOnline: true);
    addTearDown(connectivity.dispose);

    SyncService.instance.setConnectivityServiceForTesting(connectivity);

    await tester.pumpWidget(buildSubject(ThemeData(useMaterial3: true)));

    expect(find.text('Synced'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });
}
