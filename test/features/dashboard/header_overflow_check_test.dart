// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/tests_management_page.dart';

class _FakeAuthStore extends AuthStore {
  _FakeAuthStore(this._user);
  final User? _user;

  @override
  User? get currentUser => _user;

  @override
  bool get isLoggedIn => _user != null;

  @override
  UserRole? get currentUserRole => _user?.role;
}

/// Temporary verification that the `TestsManagementPage` header produces no
/// RenderFlex overflow at 360x800 (mobile) and 1280x800 (desktop).
void main() {
  late Database db;
  late DatabaseHelper dbHelper;

  late InstituteStore instituteStore;
  late TimetableStore timetableStore;
  late SyllabusStore syllabusStore;
  late ScheduledTestStore testStore;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON;');
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);

    instituteStore = InstituteStore(
      departmentRepository: DepartmentRepository(dbHelper: dbHelper),
      academicSessionRepository: AcademicSessionRepository(dbHelper: dbHelper),
      classRepository: ClassRepository(dbHelper: dbHelper),
      subjectRepository: SubjectRepository(dbHelper: dbHelper),
      facultyRepository: FacultyRepository(dbHelper: dbHelper),
      studentRepository: StudentRepository(dbHelper: dbHelper),
      databaseHelper: dbHelper,
    );
    timetableStore = TimetableStore(repository: TimetableRepository(dbHelper: dbHelper));
    syllabusStore = SyllabusStore(repository: SyllabusRepository(dbHelper: dbHelper));
    testStore = ScheduledTestStore(
      repository: ScheduledTestRepository(dbHelper: dbHelper),
    );
    // Best-effort init; layout verification does not require seeded data.
    try {
      await instituteStore.init();
    } catch (_) {}
    try {
      await timetableStore.init();
    } catch (_) {}
    try {
      await syllabusStore.init();
    } catch (_) {}
    try {
      await testStore.init();
    } catch (_) {}
  });

  Widget buildApp({required Widget child}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(
          value: _FakeAuthStore(User(
            id: 'u_teacher_1',
            username: 'ali',
            displayName: 'Mr. Ali',
            email: 'ali@gilt.edu',
            role: UserRole.teacher,
          )),
        ),
        ChangeNotifierProvider<RBACStore>.value(value: RBACStore()),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
        ChangeNotifierProvider<SyllabusStore>.value(value: syllabusStore),
        ChangeNotifierProvider<ScheduledTestStore>.value(value: testStore),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );
  }

  final List<String> overflowMessages = <String>[];
  final originalDebugPrint = debugPrint;

  setUp(() {
    
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.toLowerCase().contains('overflow')) {
        overflowMessages.add(message);
      }
    };
  });

  tearDown(() async {
    DatabaseHelper.setTestDatabase(null);
    await db.close();
    debugPrint = originalDebugPrint;
    overflowMessages.clear();
  });

  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(buildApp(child: const TestsManagementPage()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('no RenderFlex overflow at 360x800 (mobile)', (tester) async {
    await pumpAt(tester, const Size(360, 800));
    expect(overflowMessages, isEmpty, reason: overflowMessages.join('\n'));
  });

  testWidgets('no RenderFlex overflow at 1280x800 (desktop)', (tester) async {
    await pumpAt(tester, const Size(1280, 800));
    expect(overflowMessages, isEmpty, reason: overflowMessages.join('\n'));
  });
}