// ignore_for_file: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/student_view/presentation/widgets/portal_shared_widgets.dart';

class _FakeTimetableRepo extends TimetableRepository {
  _FakeTimetableRepo(this.items);
  final List<TimetableSlot> items;

  @override
  Future<List<TimetableSlot>> getAll({bool includeDeleted = false}) async =>
      List.from(items.where((s) => includeDeleted || !s.isDeleted));
}

void main() {
  late Database db;
  late InstituteStore instituteStore;

  const classId = 'class_cs_1';
  const deptId = 'dept_cs';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    DatabaseHelper.setTestDatabase(db);
  });

  tearDownAll(() async {
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  setUp(() async {
    await db.delete('subjects');
    await db.delete('teachers');
    await db.delete('classes');
    await db.delete('departments');
    await db.delete('academic_sessions');

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('departments', {
      'id': deptId,
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Computer Science',
      'code': 'CS',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('classes', {
      'id': classId,
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'BSCS-A',
      'section': 'A',
      'room': 'Room 101',
      'department_id': deptId,
      'current_year': '1st Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('teachers', {
      'id': 'tea_1',
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Dr. Tariq',
      'subject': 'Algorithms',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('teachers', {
      'id': 'tea_2',
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Prof. Ayesha',
      'subject': 'Databases',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('subjects', {
      'id': 'sub_alg',
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Algorithms',
      'code': 'CS-201',
      'class_id': classId,
      'teacher_id': 'tea_1',
      'teacher_name': 'Dr. Tariq',
      'subject_type': 'theory',
      'year': '1st Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('subjects', {
      'id': 'sub_db',
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Database Systems',
      'code': 'CS-301',
      'class_id': classId,
      'teacher_id': 'tea_2',
      'teacher_name': 'Prof. Ayesha',
      'subject_type': 'theory',
      'year': '1st Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });
    await db.insert('subjects', {
      'id': 'sub_lab',
      'institute_id': AppConstants.defaultInstituteId,
      'name': 'Database Lab',
      'code': 'CS-301L',
      'class_id': classId,
      'teacher_id': 'tea_2',
      'teacher_name': 'Prof. Ayesha',
      'subject_type': 'lab',
      'year': '1st Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'synced',
      'is_deleted': 0,
    });

    instituteStore = InstituteStore();
    await instituteStore.init();
  });

  List<TimetableSlot> sampleSlots() {
    final sessionId = instituteStore.currentAcademicSession?.id;
    return [
      TimetableSlot(
        id: 'slot_mon',
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: sessionId,
        classId: classId,
        subjectId: 'sub_alg',
        teacherId: 'tea_1',
        roomName: 'Room 101',
        dayOfWeek: 1, // Monday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '10:00',
        isLab: false,
      ),
      TimetableSlot(
        id: 'slot_wed',
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: sessionId,
        classId: classId,
        subjectId: 'sub_db',
        teacherId: 'tea_2',
        roomName: 'Room 204',
        dayOfWeek: 3, // Wednesday
        periodSlot: 2,
        startTime: '10:00',
        endTime: '11:00',
        isLab: false,
      ),
      TimetableSlot(
        id: 'slot_thu_lab',
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: sessionId,
        classId: classId,
        subjectId: 'sub_lab',
        teacherId: 'tea_2',
        roomName: 'DB Lab 2',
        dayOfWeek: 4, // Thursday
        periodSlot: 3,
        startTime: '13:00',
        endTime: '14:30',
        isLab: true,
      ),
    ];
  }

  Future<void> pumpSection(
    WidgetTester tester, {
    required List<TimetableSlot> slots,
    required DateTime now,
    String? overrideClassId = classId,
    bool isLinked = true,
    Size surfaceSize = const Size(360, 740),
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final timetableStore = TimetableStore(repository: _FakeTimetableRepo(slots));
    await timetableStore.init();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
          ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: PortalWeeklyTimetableSection(
                classId: overrideClassId,
                isLinked: isLinked,
                now: now,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('PortalWeeklyTimetableSection', () {
    testWidgets('defaults to today weekday chip and highlights NOW banner and slot card',
        (tester) async {
      // Wednesday 2026-12-23 at 10:30 AM (during slot_wed 10:00-11:00)
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 23, 10, 30),
      );

      // Selected day header shows Wednesday (Today)
      expect(find.text('Wednesday (Today)'), findsOneWidget);
      // NOW badge appears in banner AND on the active slot card
      expect(find.text('NOW'), findsNWidgets(2));
      expect(find.text('Database Systems (CS-301)'), findsNWidgets(2));
      expect(find.text('10:00 AM - 11:00 AM'), findsNWidgets(2));
      expect(find.text('Prof. Ayesha'), findsNWidgets(2));
      expect(find.text('Room 204'), findsNWidgets(2));
      expect(find.text('Theory'), findsOneWidget);

      // Other days are hidden until switched or Full Week is toggled
      expect(find.text('Algorithms (CS-201)'), findsNothing);
      expect(find.text('Database Lab (CS-301L)'), findsNothing);

      // Verify ChoiceChip for Wed is selected
      final wedChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Wed'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(wedChip.selected, isTrue);

      // Strictly read-only: no dropdowns or edit controls
      expect(find.byType(DropdownButton<dynamic>), findsNothing);
      expect(find.byType(DropdownButtonFormField<dynamic>), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);
      expect(find.byIcon(Icons.edit), findsNothing);
    });

    testWidgets('falls back to Monday on Sunday and shows NEXT CLASS with Mon label',
        (tester) async {
      // Sunday 2026-12-27 at 08:00 AM -> falls back to Monday
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 27, 8, 0),
      );

      expect(find.text('Monday'), findsOneWidget);
      expect(find.text('NEXT CLASS'), findsOneWidget);
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.text('Algorithms (CS-201)'), findsNWidgets(2));

      final monChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Mon'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(monChip.selected, isTrue);
    });

    testWidgets('shows NEXT CLASS with Tomorrow or weekday label when upcoming',
        (tester) async {
      // Wednesday 2026-12-23 at 12:00 PM -> next class is Thursday (Tomorrow)
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 23, 12, 0),
      );

      expect(find.text('NEXT CLASS'), findsOneWidget);
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.text('Database Lab (CS-301L)'), findsOneWidget);
    });

    testWidgets('shows NEXT CLASS with weekday abbreviation when more than 1 day away',
        (tester) async {
      // Friday 2026-12-25 at 09:00 AM -> next class is Monday ('Mon')
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 25, 9, 0),
      );

      expect(find.text('NEXT CLASS'), findsOneWidget);
      // 'Mon' appears in both the banner badge and the Mon day chip
      expect(find.text('Mon'), findsNWidgets(2));
      expect(find.text('No classes scheduled for Friday'), findsOneWidget);
    });

    testWidgets('switches between day chips and shows free-day empty state',
        (tester) async {
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 23, 8, 0), // Wednesday
      );

      // Tap Tuesday (free day)
      await tester.tap(find.text('Tue'));
      await tester.pumpAndSettle();

      expect(find.text('Tuesday'), findsOneWidget);
      expect(find.text('No classes scheduled for Tuesday'), findsOneWidget);

      // Tap Thursday (has lab)
      await tester.tap(find.text('Thu'));
      await tester.pumpAndSettle();

      expect(find.text('Thursday'), findsOneWidget);
      expect(find.text('Database Lab (CS-301L)'), findsOneWidget);
      expect(find.text('Lab'), findsOneWidget);
    });

    testWidgets('toggles Full Week to show all scheduled days omitting empty days',
        (tester) async {
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 23, 8, 0), // Wednesday
      );

      await tester.tap(find.text('Full Week'));
      await tester.pumpAndSettle();

      expect(find.text('Full Week Schedule'), findsOneWidget);
      // Scheduled days appear
      expect(find.text('Monday'), findsOneWidget);
      expect(find.text('Wednesday'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Thursday'), findsOneWidget);
      // Empty days omitted in Full Week
      expect(find.text('Tuesday'), findsNothing);
      expect(find.text('Friday'), findsNothing);
      expect(find.text('Saturday'), findsNothing);

      // All three subjects visible
      expect(find.text('Algorithms (CS-201)'), findsOneWidget);
      // Database Systems appears in banner + Wednesday card
      expect(find.text('Database Systems (CS-301)'), findsNWidgets(2));
      expect(find.text('Database Lab (CS-301L)'), findsOneWidget);

      // Tapping a day chip exits Full Week
      await tester.tap(find.text('Mon'));
      await tester.pumpAndSettle();
      expect(find.text('Full Week Schedule'), findsNothing);
      expect(find.text('Monday'), findsOneWidget);
    });

    testWidgets('renders Class Not Linked state when unlinked', (tester) async {
      await pumpSection(
        tester,
        slots: sampleSlots(),
        now: DateTime(2026, 12, 23, 8, 0),
        overrideClassId: null,
        isLinked: false,
      );

      expect(find.text('Class Not Linked'), findsOneWidget);
    });

    testWidgets('renders No Timetable Scheduled when class has no slots',
        (tester) async {
      await pumpSection(
        tester,
        slots: const [],
        now: DateTime(2026, 12, 23, 8, 0),
      );

      expect(find.text('No Timetable Scheduled'), findsOneWidget);
    });

    for (final width in [360.0, 412.0, 1024.0]) {
      testWidgets('renders cleanly with no overflow at ${width.toInt()}px width',
          (tester) async {
        await pumpSection(
          tester,
          slots: sampleSlots(),
          now: DateTime(2026, 12, 23, 10, 30),
          surfaceSize: Size(width, 800),
        );

        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Full Week'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
