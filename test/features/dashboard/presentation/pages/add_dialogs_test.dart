import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/services/user_provisioning_service.dart';
import 'package:attendance_app/core/theme/app_theme.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';
import 'package:attendance_app/core/widgets/phone_whatsapp_fields.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/classes_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/students_content.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/institute_form_dialogs.dart';
import 'package:attendance_app/features/users/presentation/widgets/department_scope_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_enrollment_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/unified_user_dialog.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_account_link_section.dart';

class _FakeClassRepo extends ClassRepository {
  final List<SchoolClass> items = [];

  @override
  Future<List<SchoolClass>> getAll({bool includeDeleted = false}) async =>
      List.from(items);

  @override
  Future<SchoolClass> insert({
    required String name,
    String section = '',
    String room = '',
    String? departmentId,
    String? academicSessionId,
    String? className,
    String currentYear = '',
  }) async {
    final c = SchoolClass(
      id: UuidUtils.generate(),
      name: name,
      section: section,
      room: room,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      className: className ?? name,
      currentYear: currentYear,
    );
    items.insert(0, c);
    return c;
  }

  @override
  Future<void> softDelete(String id) async {
    items.removeWhere((i) => i.id == id);
  }
}

class _FakeFacultyRepo extends FacultyRepository {
  final List<Teacher> items = [];

  @override
  Future<List<Teacher>> getAll({bool includeDeleted = false}) async =>
      List.from(items);

  @override
  Future<Teacher> insert({
    required String name,
    required String subject,
    String email = '',
    String username = '',
    String password = '',
    String? classId,
    String? employeeCode,
    String designation = 'Instructor',
    String? departmentId,
  }) async {
    final id = UuidUtils.generate();
    final t = Teacher(
      id: id,
      name: name,
      subject: subject,
      email: email,
      username: username,
      password: password,
      classId: classId,
      employeeCode: employeeCode ?? 'FAC-${id.substring(0, 8)}',
      designation: designation,
      departmentId: departmentId,
    );
    items.insert(0, t);
    return t;
  }

  @override
  Future<void> update(Teacher teacher, {DatabaseExecutor? executor}) async {
    final idx = items.indexWhere((t) => t.id == teacher.id);
    if (idx >= 0) items[idx] = teacher;
  }

  @override
  Future<void> softDelete(String id, {DatabaseExecutor? executor}) async {
    items.removeWhere((t) => t.id == id);
  }
}

class _FakeStudentRepo extends StudentRepository {
  final List<Student> items = [];

  @override
  Future<List<Student>> getAll({bool includeDeleted = false}) async =>
      List.from(items);

  @override
  Future<Student> insert({
    required String name,
    required String rollNumber,
    required String classId,
    String? registrationNo,
    String fatherName = '',
    String? departmentId,
    String? academicSessionId,
    String currentYear = '1st Year',
    String status = 'ACTIVE',
    String? studentPhone,
    String? studentWhatsapp,
    String? parentPhone,
    String? parentWhatsapp,
  }) async {
    final s = Student(
      id: UuidUtils.generate(),
      name: name,
      rollNumber: rollNumber,
      classId: classId,
      registrationNo: registrationNo ?? 'REG-$rollNumber',
      fatherName: fatherName,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      studentPhone: studentPhone,
      studentWhatsapp: studentWhatsapp,
      parentPhone: parentPhone,
      parentWhatsapp: parentWhatsapp,
      currentYear: currentYear,
      status: status,
    );
    items.insert(0, s);
    return s;
  }

  @override
  Future<void> softDelete(String id) async {
    items.removeWhere((s) => s.id == id);
  }
}

class _FastRefreshInstituteStore extends InstituteStore {
  _FastRefreshInstituteStore({
    required super.classRepository,
    required super.facultyRepository,
    required super.studentRepository,
    required super.subjectRepository,
    required super.databaseHelper,
  });

  @override
  Future<void> init({bool silent = false}) async {}
}

class _FastRefreshUserStore extends UserStore {
  _FastRefreshUserStore({this.testUsers = const []});

  final List<User> testUsers;

  @override
  List<User> get users => List.unmodifiable(testUsers);

  @override
  Future<void> loadUsers({bool silent = false}) async {}
}

class _CapturingProvisioningService extends UserProvisioningService {
  UnifiedUserRequest? lastRequest;

  @override
  Future<UnifiedUserResult> provision(UnifiedUserRequest request) async {
    lastRequest = request;
    return UnifiedUserResult(
      userId: 'test-user',
      teacherId: request.linkedTeacherId,
    );
  }
}

class _FakeSubjectRepo extends SubjectRepository {
  final List<Subject> items = [];
  final List<String> updatedIds = [];

  @override
  Future<List<Subject>> getAll({bool includeDeleted = false}) async =>
      List.from(items);

  @override
  Future<Subject> insert({
    required String name,
    required String code,
    required String teacherName,
    required String classId,
    String? departmentId,
    String? academicSessionId,
    String year = '',
    SubjectType subjectType = SubjectType.theory,
    double contactHours = 0,
    String? teacherId,
  }) async {
    final s = Subject(
      id: UuidUtils.generate(),
      name: name,
      code: code,
      teacherName: teacherName,
      classId: classId,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      year: year,
      subjectType: subjectType,
      contactHours: contactHours,
      teacherId: teacherId,
    );
    items.insert(0, s);
    return s;
  }

  @override
  Future<void> update(Subject subject, {DatabaseExecutor? executor}) async {
    updatedIds.add(subject.id);
    final idx = items.indexWhere((s) => s.id == subject.id);
    if (idx >= 0) items[idx] = subject;
  }

  @override
  Future<void> softDelete(String id) async {
    items.removeWhere((s) => s.id == id);
  }
}

void main() {
  late InstituteStore store;
  late RBACStore rbac;
  late Database testDb;
  late _FakeFacultyRepo facultyRepo;
  late _FakeSubjectRepo subjectRepo;
  late _FakeStudentRepo studentRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    testDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(testDb);
    await SchemaMigrationV9.execute(testDb);
    await SchemaMigrationV15.execute(testDb);
    DatabaseHelper.setTestDatabase(testDb);
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.forTesting(initialOnline: true),
    );
    // Reset the global permission service so each test starts from a clean,
    // unauthenticated state, then populate the RBACStore with the permissions
    // required by the PermissionGuard-wrapped "Add ..." buttons.
    PermissionService.instance.reset();
    rbac = RBACStore();

    final catalog = (await testDb.query('roles'))
        .map(Role.fromMap)
        .where((role) => !role.isDeleted)
        .toList();
    final adminRole = catalog.firstWhere((role) => role.code == 'admin');
    PermissionService.instance.loadRoles(catalog);
    for (final permission in <String>[
      PermissionCodes.classManage,
      PermissionCodes.teacherCreate,
      PermissionCodes.studentCreate,
      PermissionCodes.studentEdit,
      PermissionCodes.userCreate,
      PermissionCodes.userManageRoles,
    ]) {
      PermissionService.instance.grantPermissionToRole(
        adminRole.id,
        permission,
      );
    }
    PermissionService.instance.assignRoleToUser('u1', adminRole.id);
    PermissionService.instance.currentUserId = 'u1';

    facultyRepo = _FakeFacultyRepo();
    subjectRepo = _FakeSubjectRepo();
    studentRepo = _FakeStudentRepo();
    store = _FastRefreshInstituteStore(
      classRepository: _FakeClassRepo(),
      facultyRepository: facultyRepo,
      studentRepository: studentRepo,
      subjectRepository: subjectRepo,
      databaseHelper: DatabaseHelper.forTesting(testDb),
    );
    await store.addClass(name: 'Grade 10', section: 'A', room: 'R-101');
  });

  tearDown(() async {
    PermissionService.instance.reset();
    SyncService.instance.resetStatusForTesting();
    DatabaseHelper.setTestDatabase(null);
    await testDb.close();
  });

  Widget wrap(Widget child, {List<User> users = const []}) {
    return ChangeNotifierProvider<InstituteStore>.value(
      value: store,
      child: ChangeNotifierProvider<RBACStore>.value(
        value: rbac,
        child: ChangeNotifierProvider<UserStore>(
          create: (_) => _FastRefreshUserStore(testUsers: users),
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
  }

  Future<void> openStudentLoginDialog(
    WidgetTester tester, {
    String? username,
  }) async {
    final studentRole = PermissionService.instance.roles.firstWhere(
      (role) => role.code == 'student',
    );
    await tester.pumpWidget(
      wrap(
        Builder(
          key: const Key('launch-student-login-dialog'),
          builder: (_) => const SizedBox(),
        ),
      ),
    );
    unawaited(
      showDialog<bool>(
        context: tester.element(
          find.byKey(const Key('launch-student-login-dialog')),
        ),
        builder: (context) => UnifiedUserDialog(
          mode: UnifiedUserEntryMode.createUser,
          classes: store.classes,
          departments: store.activeDepartments,
          subjects: store.subjectsSortedByAssignment,
          store: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add role'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(studentRole.name));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Student Login');
    final createLoginToggle = find.text('Create login account');
    await tester.ensureVisible(createLoginToggle);
    await tester.tap(createLoginToggle);
    await tester.pumpAndSettle();
    if (username != null) {
      final usernameField = find.widgetWithText(TextFormField, 'Username *');
      await tester.ensureVisible(usernameField);
      await tester.enterText(usernameField, username);
    }
    final nextButton = find.text('Next');
    await tester.ensureVisible(nextButton);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();
  }

  testWidgets('add class dialog submits without crashing', (tester) async {
    await tester.pumpWidget(wrap(const ClassesContent()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add class'));
    await tester.pumpAndSettle();

    expect(find.text('Add class'), findsWidgets);

    await tester.enterText(find.byKey(const Key('classNameField')), 'Grade 7');

    await tester.ensureVisible(find.byKey(const Key('confirmAddButton')));
    await tester.tap(find.byKey(const Key('confirmAddButton')));
    await tester.pumpAndSettle();

    expect(find.text('Grade 7'), findsOneWidget);
  });

  testWidgets(
    'student login toggle stays available and preserves custom username',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await openStudentLoginDialog(tester, username: 'custom.student');
      expect(find.byType(StudentAccountLinkSection), findsOneWidget);
      expect(find.text('Create login account'), findsNothing);

      final rollField = find.widgetWithText(TextFormField, 'Roll Number *');
      await tester.ensureVisible(rollField);
      await tester.enterText(rollField, 'S-100');
      await tester.pump();

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      final loginToggle = find.text('Create login account');
      await tester.ensureVisible(loginToggle);
      await tester.tap(loginToggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.byType(StudentAccountLinkSection), findsNothing);
      expect(find.byType(StudentEnrollmentSection), findsOneWidget);
      expect(tester.widget<TextFormField>(rollField).controller!.text, 'S-100');

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(loginToggle);
      await tester.tap(loginToggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.byType(StudentAccountLinkSection), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Username *'),
            )
            .controller!
            .text,
        'custom.student',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'empty username auto-fills from roll number during student enrollment',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await openStudentLoginDialog(tester);
      final rollField = find.widgetWithText(TextFormField, 'Roll Number *');
      await tester.ensureVisible(rollField);
      await tester.enterText(rollField, 'S-200');
      await tester.pump();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Username *'),
            )
            .controller!
            .text,
        'S-200',
      );
    },
  );

  testWidgets(
    'department scope syncs primary-class updates and renders one sparkle',
    (tester) async {
      final department = Department(
        id: 'department-primary',
        name: 'Science',
        code: 'SCI',
      );
      final primaryClass = store.classes.first;
      primaryClass.departmentId = department.id;
      String? primaryClassId;
      Set<String>? changedDepartments;

      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                TextButton(
                  onPressed: () =>
                      setState(() => primaryClassId = primaryClass.id),
                  child: const Text('Set primary class'),
                ),
                DepartmentScopeSection(
                  departments: [department],
                  initialSelectedIds: const {},
                  primaryClassId: primaryClassId,
                  store: store,
                  onChanged: (ids) => changedDepartments = ids,
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('Set primary class'));
      await tester.pump();

      expect(changedDepartments, contains(department.id));
      expect(
        tester
            .widget<FilterChip>(
              find.byKey(ValueKey('dept_chip_${department.id}')),
            )
            .selected,
        isTrue,
      );
      expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'edit teacher displays linked username and auto-selects primary department',
    (tester) async {
      final department = Department(
        id: 'department-edit-teacher',
        name: 'Science',
        code: 'SCI',
      );
      final primaryClass = store.classes.first;
      primaryClass.departmentId = department.id;
      final teacher = Teacher(
        id: 'teacher-linked',
        name: 'Morgan Lee',
        subject: '',
        classId: primaryClass.id,
        departmentId: department.id,
        userId: 'user-linked',
      );
      final linkedUser = User(
        id: 'user-linked',
        username: 'morgan.lee',
        displayName: 'Morgan Lee',
        email: 'morgan@example.test',
        role: UserRole.teacher,
      );

      await tester.pumpWidget(
        wrap(
          EditTeacherDialog(
            teacher: teacher,
            subjects: const [],
            assignedSubjectIds: const {},
            departments: [department],
            classes: store.classes,
            store: store,
          ),
          users: [linkedUser],
        ),
      );

      expect(find.text('@morgan.lee'), findsOneWidget);
      expect(find.textContaining('User ID:'), findsNothing);
      expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('edit teacher with login keeps email and password optional', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final teacher = Teacher(
      id: 'teacher-linked-credentials',
      name: 'Hassan Ali',
      subject: '',
      username: 'hassan.teacher',
      password: 'saved-password',
      userId: 'user-linked-credentials',
    );
    final linkedUser = User(
      id: 'user-linked-credentials',
      username: 'hassan.teacher',
      displayName: 'Hassan Ali',
      email: '',
      role: UserRole.teacher,
    );
    await tester.pumpWidget(
      wrap(
        Builder(
          key: const Key('launch-edit-linked-teacher'),
          builder: (_) => const SizedBox(),
        ),
        users: [linkedUser],
      ),
    );
    final resultFuture = showDialog<EditTeacherResult>(
      context: tester.element(
        find.byKey(const Key('launch-edit-linked-teacher')),
      ),
      builder: (_) => EditTeacherDialog(
        teacher: teacher,
        subjects: const [],
        assignedSubjectIds: const {},
        store: store,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Create login account'), findsNothing);
    expect(find.text('Login Credentials'), findsOneWidget);
    expect(find.text('Username *'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).last)
          .controller!
          .text,
      isEmpty,
    );
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final result = await resultFuture;
    expect(find.textContaining('Required'), findsNothing);
    expect(result?.email, isEmpty);
    expect(result?.password, 'saved-password');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'edit teacher without login requires credentials only when enabled',
    (tester) async {
      final teacher = Teacher(
        id: 'teacher-unlinked-credentials',
        name: 'Avery Teacher',
        subject: '',
        username: 'legacy.teacher',
        password: 'legacy-password',
      );
      await tester.pumpWidget(
        wrap(
          Builder(
            key: const Key('launch-edit-unlinked-teacher'),
            builder: (_) => const SizedBox(),
          ),
        ),
      );
      final resultFuture = showDialog<EditTeacherResult>(
        context: tester.element(
          find.byKey(const Key('launch-edit-unlinked-teacher')),
        ),
        builder: (_) => EditTeacherDialog(
          teacher: teacher,
          subjects: const [],
          assignedSubjectIds: const {},
          store: store,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Create login account'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text('Username *'), findsNothing);
      expect(find.text('Initial Password *'), findsNothing);

      await tester.tap(find.text('Create login account'));
      await tester.pumpAndSettle();
      expect(find.text('Username *'), findsOneWidget);
      expect(find.text('Initial Password *'), findsOneWidget);

      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Username is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);

      await tester.tap(find.text('Create login account'));
      await tester.pumpAndSettle();
      expect(find.text('Username *'), findsNothing);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final result = await resultFuture;
      expect(result?.username, 'legacy.teacher');
      expect(result?.password, 'legacy-password');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('student save flow shows only its contextual SnackBar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(
      () => testDb.insert('classes', store.classes.first.toMap()),
    );
    await tester.pumpWidget(wrap(const StudentsContent()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add student'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Avery Student');
    final nextButton = find.text('Next');
    await tester.ensureVisible(nextButton);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Roll Number *'),
      'AV-101',
    );
    final classField = find.byKey(const ValueKey('enrollment-class-none'));
    await tester.ensureVisible(classField);
    await tester.tap(classField);
    await tester.pumpAndSettle();
    await tester.tap(find.text(store.classes.first.displayName).last);
    await tester.pumpAndSettle();
    final createButton = find.text('Create').last;
    await tester.ensureVisible(createButton);
    await tester.tap(createButton);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Student added'),
      findsOneWidget,
      reason:
          'Visible SnackBars: ${tester.widgetList<SnackBar>(find.byType(SnackBar)).map((snackBar) => (snackBar.content as Text).data).toList()}',
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'UnifiedUserDialog passes the selected existing teacher to provisioning',
    (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await store.addTeacher(
        name: 'Existing Teacher',
        email: '',
        username: '',
        password: '',
        subjectIds: const [],
      );
      final existingTeacher = store.teachers.single;
      final provisioningService = _CapturingProvisioningService();
      await tester.pumpWidget(
        wrap(
          Builder(
            key: const Key('launch-teacher-user-dialog'),
            builder: (_) => const SizedBox(),
          ),
        ),
      );
      unawaited(
        showDialog<bool>(
          context: tester.element(
            find.byKey(const Key('launch-teacher-user-dialog')),
          ),
          builder: (context) => UnifiedUserDialog(
            mode: UnifiedUserEntryMode.addTeacher,
            classes: store.classes,
            departments: store.activeDepartments,
            subjects: store.subjectsSortedByAssignment,
            store: store,
            provisioningService: provisioningService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Teacher Login');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Username *'),
        'teacher.login',
      );
      final nextButton = find.text('Next');
      await tester.ensureVisible(nextButton);
      await tester.tap(nextButton);
      await tester.pumpAndSettle();

      final existingTeacherOption = find.byKey(
        ValueKey('unlinked-teacher-${existingTeacher.id}'),
      );
      await tester.ensureVisible(existingTeacherOption);
      await tester.tap(existingTeacherOption);
      await tester.pumpAndSettle();
      expect(find.text('Selected: Existing Teacher'), findsOneWidget);
      final createButton = find.text('Create').last;
      await tester.ensureVisible(createButton);
      await tester.tap(createButton);
      await tester.pumpAndSettle();

      expect(
        provisioningService.lastRequest?.linkedTeacherId,
        existingTeacher.id,
      );
      expect(find.text('Account created successfully!'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'UnifiedUserDialog hides super_admin for non-super-admin and omits removed preset roles',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        wrap(
          Builder(
            key: const Key('launch-user-dialog'),
            builder: (_) => const SizedBox(),
          ),
        ),
      );
      showDialog<bool>(
        context: tester.element(find.byKey(const Key('launch-user-dialog'))),
        builder: (context) => UnifiedUserDialog(
          mode: UnifiedUserEntryMode.createUser,
          classes: store.classes,
          departments: store.activeDepartments,
          subjects: store.subjectsSortedByAssignment,
          store: store,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add role'));
      await tester.pumpAndSettle();

      for (final removedCode in const <String>[
        'super_admin',
        'principal',
        'vice_principal',
        'parent',
        'accountant',
        'lab_in_charge',
        'assistant',
      ]) {
        expect(
          PermissionService.instance.roles.where((r) => r.code == removedCode),
          isEmpty,
          reason: 'Expected $removedCode not to be seeded',
        );
      }

      for (final coreName in const <String>[
        'Administrator',
        'Head of Department',
        'Teacher',
        'Student',
      ]) {
        expect(find.text(coreName), findsOneWidget);
      }
      expect(find.text('Super Administrator'), findsNothing);
    },
  );

  testWidgets(
    'UnifiedUserDialog links a searched existing unlinked student for a new login',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await store.addStudent(
        name: 'Existing Student',
        rollNumber: 'E-10',
        classId: store.classes.first.id,
      );
      final student = store.students.single;
      await tester.runAsync(() async {
        await testDb.insert('students', {
          'id': student.id,
          'name': student.name,
          'roll_number': student.rollNumber,
          'roll_no': student.rollNumber,
          'class_id': student.classId,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'sync_status': 'SYNCED',
        });
      });

      final studentRole = PermissionService.instance.roles.firstWhere(
        (role) => role.code == 'student',
      );
      final teacherRole = PermissionService.instance.roles.firstWhere(
        (role) => role.code == 'teacher',
      );
      final provisioningService = _CapturingProvisioningService();
      await tester.pumpWidget(
        wrap(
          Builder(
            key: const Key('launch-student-dialog'),
            builder: (_) => const SizedBox(),
          ),
        ),
      );
      final dialogResult = showDialog<bool>(
        context: tester.element(find.byKey(const Key('launch-student-dialog'))),
        builder: (context) => UnifiedUserDialog(
          mode: UnifiedUserEntryMode.createUser,
          classes: store.classes,
          departments: store.activeDepartments,
          subjects: store.subjectsSortedByAssignment,
          store: store,
          provisioningService: provisioningService,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add role'));
      await tester.pumpAndSettle();
      final studentRoleChip = find.text(studentRole.name);
      await tester.ensureVisible(studentRoleChip);
      await tester.tap(studentRoleChip);
      await tester.pumpAndSettle();
      final teacherRoleChip = find.text(teacherRole.name);
      await tester.ensureVisible(teacherRoleChip);
      await tester.tap(teacherRoleChip);
      await tester.pumpAndSettle();
      final loginToggle = find.text('Create login account');
      await tester.ensureVisible(loginToggle);
      await tester.tap(loginToggle);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.byType(StudentAccountLinkSection), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('link-existing-student-choice')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Find unlinked student'),
        'E-10',
      );
      await tester.pump();
      final studentOption = find.byKey(
        ValueKey('unlinked-student-${student.id}'),
      );
      await tester.ensureVisible(studentOption);
      await tester.tap(studentOption);
      await tester.pump();

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        'Existing Student',
      );
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Existing Student'), findsOneWidget);
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.byType(UnifiedUserDialog), findsNothing);
      expect(await dialogResult, isTrue);
      expect(
        provisioningService.lastRequest?.linkExistingStudentId,
        student.id,
      );
    },
  );

  test('teacher subject updates only changed assignments', () async {
    final unchanged = await store.addSubject(
      name: 'Math',
      code: 'MATH',
      teacherName: 'Nadia Ali',
      classId: 'class-1',
    );
    final changed = await store.addSubject(
      name: 'Science',
      code: 'SCI',
      teacherName: 'Other Teacher',
      classId: 'class-1',
    );
    await store.addTeacher(
      name: 'Nadia Ali',
      email: '',
      username: '',
      password: '',
      subjectIds: [unchanged.id],
    );
    final teacher = store.teachers.first;
    subjectRepo.updatedIds.clear();

    await store.updateTeacher(
      id: teacher.id,
      name: 'Nadia Ali',
      email: '',
      username: '',
      password: '',
      subjectIds: [unchanged.id, changed.id],
    );

    expect(subjectRepo.updatedIds, [changed.id]);
    expect(
      subjectRepo.items
          .singleWhere((subject) => subject.id == unchanged.id)
          .teacherId,
      teacher.id,
    );
    expect(
      subjectRepo.items
          .singleWhere((subject) => subject.id == changed.id)
          .teacherName,
      'Nadia Ali',
    );
  });

  for (final mode in UnifiedUserEntryMode.values) {
    for (final width in <double>[360, 375, 390, 412, 1280]) {
      testWidgets(
        '${mode.name} preset renders at ${width.toInt()} dp without overflow',
        (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            wrap(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => UnifiedUserDialog(
                      mode: mode,
                      classes: store.classes,
                      departments: store.activeDepartments,
                      subjects: store.subjectsSortedByAssignment,
                      store: store,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();

          expect(find.byType(UnifiedUserDialog), findsOneWidget);
          expect(
            find.text(switch (mode) {
              UnifiedUserEntryMode.createUser => 'Create User Account',
              UnifiedUserEntryMode.addTeacher => 'Add Teacher',
              UnifiedUserEntryMode.addStudent => 'Add Student',
            }),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final width in <double>[360, 412, 1280]) {
    testWidgets('standalone student enrollment fits at ${width.toInt()} dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => UnifiedUserDialog(
                  mode: UnifiedUserEntryMode.addStudent,
                  classes: store.classes,
                  departments: store.activeDepartments,
                  subjects: store.subjectsSortedByAssignment,
                  store: store,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Sam Student');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.byType(StudentEnrollmentSection), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in <double>[360, 412, 1280]) {
    testWidgets('edit student contacts fit at ${width.toInt()} dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final student = Student(
        name: 'Sam Student',
        rollNumber: 'S-102',
        classId: store.classes.first.id,
        studentPhone: '0300-1000000',
        studentWhatsapp: '0300-1000001',
        parentPhone: '0300-2000000',
      );
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    EditStudentDialog(student: student, classes: store.classes),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(PhoneWhatsAppFields), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }
}
