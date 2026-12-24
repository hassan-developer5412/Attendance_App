import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/timetable_content.dart';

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

class _FakeRBACStore extends RBACStore {
  _FakeRBACStore({
    required this.userId,
    required this.testRoles,
    this.departmentIds = const [],
  });

  final String userId;
  final List<Role> testRoles;
  final List<String> departmentIds;

  @override
  String? get currentUserId => userId;

  @override
  List<Role> get currentUserRoles => List.unmodifiable(testRoles);

  @override
  List<String> get currentUserDepartmentIds => List.unmodifiable(departmentIds);

  @override
  bool get isLoaded => true;

  @override
  bool get isSuspended => false;

  @override
  bool get isAuthenticated => true;
}

class _FakeTimetableRepository extends TimetableRepository {
  _FakeTimetableRepository(this.slots);
  final List<TimetableSlot> slots;
  TimetableSlot? lastUpdated;
  TimetableSlot? lastInserted;
  String? lastDeletedId;

  @override
  Future<List<TimetableSlot>> getAll() async => List.from(slots);

  @override
  Future<TimetableSlot> insert(TimetableSlot slot) async {
    lastInserted = slot;
    slots.add(slot);
    return slot;
  }

  @override
  Future<TimetableSlot> update(TimetableSlot slot) async {
    lastUpdated = slot;
    final idx = slots.indexWhere((s) => s.id == slot.id);
    if (idx >= 0) slots[idx] = slot;
    return slot;
  }

  @override
  Future<void> softDelete(String id) async {
    lastDeletedId = id;
    slots.removeWhere((s) => s.id == id);
  }
}

class _FakeDepartmentRepository extends DepartmentRepository {
  _FakeDepartmentRepository(this.items);
  final List<Department> items;

  @override
  Future<List<Department>> getAll({bool includeDeleted = false}) async =>
      List.from(items);
}

class _FakeAcademicSessionRepository extends AcademicSessionRepository {
  _FakeAcademicSessionRepository(this.items);
  final List<AcademicSession> items;

  @override
  Future<List<AcademicSession>> getAll({bool includeDeleted = false}) async =>
      List.from(items);

  @override
  Future<AcademicSession?> getCurrent() async =>
      items.where((s) => s.isCurrent).firstOrNull ?? items.firstOrNull;
}

class _FakeClassRepository extends ClassRepository {
  _FakeClassRepository(this.items);
  final List<SchoolClass> items;

  @override
  Future<List<SchoolClass>> getAll({bool includeDeleted = false}) async =>
      List.from(items);
}

class _FakeSubjectRepository extends SubjectRepository {
  _FakeSubjectRepository(this.items);
  final List<Subject> items;

  @override
  Future<List<Subject>> getAll({bool includeDeleted = false}) async =>
      List.from(items);
}

class _FakeFacultyRepository extends FacultyRepository {
  _FakeFacultyRepository(this.items);
  final List<Teacher> items;

  @override
  Future<List<Teacher>> getAll({bool includeDeleted = false}) async =>
      List.from(items);
}

class _FakeStudentRepository extends StudentRepository {
  @override
  Future<List<Student>> getAll({bool includeDeleted = false}) async => [];
}

void main() {
  late Department deptCit;
  late Department deptLt;
  late AcademicSession session2026;
  late SchoolClass citClass;
  late SchoolClass ltClass;
  late Subject citSub;
  late Subject ltSub;
  late Teacher teacherCit;
  late Teacher teacherLt;
  late TimetableSlot slotCitTheory;
  late TimetableSlot slotCitLab;
  late TimetableSlot slotLtTheory;

  final int activeDay = DateTime.now().weekday > 6 ? 1 : DateTime.now().weekday;

  setUp(() {
    PermissionService.instance.reset();

    deptCit = Department(id: 'dept-cit', name: 'Computer Info Tech', code: 'CIT');
    deptLt = Department(id: 'dept-lt', name: 'Leather Technology', code: 'LT');

    session2026 = AcademicSession(
      id: 'sess-2026',
      name: '2026-2027',
      startDate: DateTime(2026, 1, 1),
      endDate: DateTime(2026, 12, 31),
      isCurrent: true,
    );

    citClass = SchoolClass(
      id: 'cls-cit-1',
      name: 'CIT 1st Year',
      className: '1st Year CIT',
      currentYear: '1st Year',
      room: 'Room 4',
      section: 'A',
      departmentId: deptCit.id,
      academicSessionId: session2026.id,
    );

    ltClass = SchoolClass(
      id: 'cls-lt-1',
      name: 'LT 1st Year',
      className: '1st Year LT',
      currentYear: '1st Year',
      room: 'Room 9',
      section: 'A',
      departmentId: deptLt.id,
      academicSessionId: session2026.id,
    );

    citSub = Subject(
      id: 'sub-ds',
      name: 'Data Structures',
      code: 'CIT-101',
      teacherName: 'Alice Teacher',
      classId: citClass.id,
      departmentId: deptCit.id,
      year: '1st Year',
    );

    ltSub = Subject(
      id: 'sub-chem',
      name: 'Leather Chemistry',
      code: 'LT-101',
      teacherName: 'Bob Lecturer',
      classId: ltClass.id,
      departmentId: deptLt.id,
      year: '1st Year',
    );

    teacherCit = Teacher(
      id: 't-alice',
      name: 'Alice Teacher',
      subject: 'Data Structures',
      userId: 'u-teacher',
      departmentId: deptCit.id,
      classId: citClass.id,
    );

    teacherLt = Teacher(
      id: 't-bob',
      name: 'Bob Lecturer',
      subject: 'Leather Chemistry',
      userId: 'u-bob',
      departmentId: deptLt.id,
      classId: ltClass.id,
    );

    slotCitTheory = TimetableSlot(
      id: 'slot-cit-theory',
      instituteId: 'inst-custom-1',
      academicSessionId: session2026.id,
      classId: citClass.id,
      subjectId: citSub.id,
      teacherId: teacherCit.id,
      roomName: 'Room 4',
      dayOfWeek: activeDay,
      periodSlot: 1,
      startTime: '08:00',
      endTime: '23:59',
      isLab: false,
    );

    slotCitLab = TimetableSlot(
      id: 'slot-cit-lab',
      instituteId: 'inst-custom-1',
      academicSessionId: session2026.id,
      classId: citClass.id,
      subjectId: citSub.id,
      teacherId: teacherCit.id,
      roomName: 'Comp Lab A',
      dayOfWeek: activeDay,
      periodSlot: 2,
      startTime: '09:00',
      endTime: '10:30',
      isLab: true,
    );

    slotLtTheory = TimetableSlot(
      id: 'slot-lt-theory',
      instituteId: 'inst-custom-1',
      academicSessionId: session2026.id,
      classId: ltClass.id,
      subjectId: ltSub.id,
      teacherId: teacherCit.id, // Alice also teaches an LT class in another dept!
      roomName: 'Room 9',
      dayOfWeek: activeDay,
      periodSlot: 3,
      startTime: '11:00',
      endTime: '11:50',
      isLab: false,
    );
  });

  tearDown(() {
    PermissionService.instance.reset();
  });

  void configureRole({
    required String userId,
    required List<Role> roles,
    required Set<String> grants,
    List<String> departmentIds = const [],
  }) {
    final ps = PermissionService.instance;
    ps.reset();
    ps.currentUserId = userId;
    ps.loadPermissions(
      PermissionCodes.allCodes.map(
        (code) => Permission(
          id: 'p-$code',
          code: code,
          module: code.split('.').first,
          description: code,
        ),
      ),
    );
    ps.loadRoles(roles);
    ps.loadRolePermissions({for (final r in roles) r.id: grants});
    ps.setUserRoles(userId, roles.map((r) => r.id));
    ps.setUserDepartments(userId, departmentIds);
  }

  Future<
      ({
        InstituteStore instituteStore,
        TimetableStore timetableStore,
        _FakeTimetableRepository ttRepo,
      })> buildStores({
    required List<TimetableSlot> slots,
    List<SchoolClass>? classes,
  }) async {
    final ttRepo = _FakeTimetableRepository(List.from(slots));
    final instituteStore = InstituteStore(
      departmentRepository: _FakeDepartmentRepository([deptCit, deptLt]),
      academicSessionRepository: _FakeAcademicSessionRepository([session2026]),
      classRepository: _FakeClassRepository(classes ?? [citClass, ltClass]),
      subjectRepository: _FakeSubjectRepository([citSub, ltSub]),
      facultyRepository: _FakeFacultyRepository([teacherCit, teacherLt]),
      studentRepository: _FakeStudentRepository(),
    );
    final timetableStore = TimetableStore(repository: ttRepo);
    await instituteStore.init();
    await timetableStore.init();
    return (
      instituteStore: instituteStore,
      timetableStore: timetableStore,
      ttRepo: ttRepo,
    );
  }

  Widget wrap({
    required User user,
    required List<Role> roles,
    List<String> departmentIds = const [],
    required InstituteStore instituteStore,
    required TimetableStore timetableStore,
    void Function({
      required String classId,
      required String subjectId,
      int? periodSlot,
    })? onNavigateToAttendance,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(value: _FakeAuthStore(user)),
        ChangeNotifierProvider<RBACStore>.value(
          value: _FakeRBACStore(
            userId: user.id,
            testRoles: roles,
            departmentIds: departmentIds,
          ),
        ),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: TimetableContent(
            onNavigateToAttendance: onNavigateToAttendance,
          ),
        ),
      ),
    );
  }

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets(
    'Teacher lands on My Schedule, desktop cells show class label (not own name), and Mark Attendance fires callback',
    (tester) async {
      setViewport(tester, const Size(1280, 800));
      final role = Role(
        id: 'r-teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      final user = User(
        id: 'u-teacher',
        username: 'alice',
        displayName: 'Alice Teacher',
        email: 'alice@gilt.edu',
        role: UserRole.teacher,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: {
          PermissionCodes.timetableView,
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
        },
        departmentIds: [deptCit.id],
      );

      final stores = await buildStores(slots: [slotCitTheory, slotCitLab]);

      String? navigatedClass;
      String? navigatedSubject;
      int? navigatedPeriod;

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          departmentIds: [deptCit.id],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
          onNavigateToAttendance: ({
            required classId,
            required subjectId,
            periodSlot,
          }) {
            navigatedClass = classId;
            navigatedSubject = subjectId;
            navigatedPeriod = periodSlot;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Only allowed modes visible; no Add Slot button.
      expect(find.byKey(const ValueKey('timetable_mode_mySchedule')), findsOneWidget);
      expect(find.byKey(const ValueKey('timetable_mode_byClass')), findsOneWidget);
      expect(find.byKey(const ValueKey('timetable_mode_room')), findsOneWidget);
      expect(find.byKey(const ValueKey('timetable_mode_byTeacher')), findsNothing);
      expect(find.byKey(const ValueKey('timetable_mode_live')), findsNothing);
      expect(find.byKey(const ValueKey('add_timetable_slot_button')), findsNothing);

      // Summary strip shows weekly stats.
      expect(find.text('2 periods/wk'), findsOneWidget);
      expect(find.text('1 labs'), findsOneWidget);

      // Desktop cells display class label, NOT teacher's own name.
      expect(find.text(citClass.displayName), findsWidgets);
      expect(find.text('Alice Teacher'), findsNothing);
      expect(find.text('LAB'), findsOneWidget);

      // Tapping summary strip Mark Attendance fires callback.
      await tester.tap(
        find.byKey(const ValueKey('my_schedule_mark_attendance_button')),
      );
      await tester.pump();
      expect(navigatedClass, citClass.id);
      expect(navigatedSubject, citSub.id);
      expect(navigatedPeriod, slotCitTheory.periodSlot);

      // Tapping a read-only slot opens detail sheet with Mark Attendance.
      navigatedClass = null;
      await tester.tap(find.text('Comp Lab A').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sheet_mark_attendance_button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sheet_mark_attendance_button')));
      await tester.pumpAndSettle();
      expect(navigatedPeriod, slotCitLab.periodSlot);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HOD sees department-scoped classes and cannot edit/delete slot in another department',
    (tester) async {
      setViewport(tester, const Size(1280, 800));
      final role = Role(
        id: 'r-hod',
        name: 'HOD',
        code: 'hod',
        isInstituteWide: false,
      );
      final user = User(
        id: 'u-hod',
        username: 'hod_cit',
        displayName: 'HOD CIT',
        email: 'hod@gilt.edu',
        role: UserRole.hod,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: {
          PermissionCodes.timetableView,
          PermissionCodes.timetableManage,
        },
        departmentIds: [deptCit.id],
      );

      final stores = await buildStores(
        slots: [slotCitTheory, slotCitLab, slotLtTheory],
      );

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          departmentIds: [deptCit.id],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
        ),
      );
      await tester.pumpAndSettle();

      // Defaults to Class mode with Add Slot visible & department locked.
      expect(find.byKey(const ValueKey('add_timetable_slot_button')), findsOneWidget);
      expect(find.text(deptCit.code), findsOneWidget);
      expect(find.text(citClass.displayName), findsWidgets);
      expect(find.text(ltClass.displayName), findsNothing);

      // Edit own-department slot -> preserves original instituteId & sessionId.
      await tester.tap(find.text('Room 4').first);
      await tester.pumpAndSettle();
      expect(find.text('Edit Timetable Slot'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(stores.ttRepo.lastUpdated?.instituteId, 'inst-custom-1');
      expect(stores.ttRepo.lastUpdated?.academicSessionId, session2026.id);

      // Switch to Teacher mode: Alice also teaches LT slot in another department.
      await tester.tap(find.byKey(const ValueKey('timetable_mode_byTeacher')));
      await tester.pumpAndSettle();
      expect(find.text('Room 9'), findsOneWidget);

      // Tapping the cross-department slot MUST open read-only sheet (no Edit/Delete).
      await tester.tap(find.text('Room 9'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Timetable Slot'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Close'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Lab In-Charge lands on Lab / Room with Labs Only enabled and utilization badge',
    (tester) async {
      setViewport(tester, const Size(1280, 800));
      final role = Role(
        id: 'r-lab',
        name: 'Lab In-Charge',
        code: 'lab_in_charge',
        isInstituteWide: false,
      );
      final user = User(
        id: 'u-lab',
        username: 'lab_mgr',
        displayName: 'Lab Manager',
        email: 'lab@gilt.edu',
        role: UserRole.labInCharge,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: {
          PermissionCodes.timetableView,
          PermissionCodes.labView,
        },
        departmentIds: [deptCit.id],
      );

      final stores = await buildStores(slots: [slotCitTheory, slotCitLab]);

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          departmentIds: [deptCit.id],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
        ),
      );
      await tester.pumpAndSettle();

      final labsChip = tester.widget<FilterChip>(
        find.byKey(const ValueKey('labs_only_filter_chip')),
      );
      expect(labsChip.selected, isTrue);
      expect(find.text('1 / 42 slots occupied'), findsOneWidget);
      expect(find.text('Comp Lab A'), findsWidgets);
      expect(find.byKey(const ValueKey('add_timetable_slot_button')), findsNothing);
      expect(find.text('LAB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Admin lands on Today Live and can switch modes',
    (tester) async {
      setViewport(tester, const Size(1280, 800));
      final role = Role(
        id: 'r-admin',
        name: 'Administrator',
        code: 'admin',
        isInstituteWide: true,
      );
      final user = User(
        id: 'u-admin',
        username: 'admin',
        displayName: 'Admin User',
        email: 'admin@gilt.edu',
        role: UserRole.admin,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: PermissionCodes.allCodes.toSet(),
      );

      final defaultInstSlot = slotCitTheory.copyWith(
        id: 'slot-default-inst',
        instituteId: AppConstants.defaultInstituteId,
        periodSlot: 1,
        roomName: 'Room 4',
      );
      final stores = await buildStores(
        slots: [defaultInstSlot, slotCitLab, slotLtTheory],
      );

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
        ),
      );
      await tester.pumpAndSettle();

      // Defaults to Today Live matrix with Classes / Rooms toggles.
      expect(find.byKey(const ValueKey('live_toggle_classes')), findsOneWidget);
      expect(find.byKey(const ValueKey('live_toggle_rooms')), findsOneWidget);
      expect(find.byKey(const ValueKey('add_timetable_slot_button')), findsOneWidget);
      expect(find.text(citClass.displayName), findsWidgets);
      expect(find.text(ltClass.displayName), findsWidgets);

      // Toggle to Rooms / Labs rows.
      await tester.tap(find.byKey(const ValueKey('live_toggle_rooms')));
      await tester.pumpAndSettle();
      expect(find.text('Comp Lab A'), findsWidgets);

      // Switch modes freely.
      await tester.tap(find.byKey(const ValueKey('timetable_mode_byClass')));
      await tester.pumpAndSettle();
      expect(find.text('Room 4'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('timetable_mode_byTeacher')));
      await tester.pumpAndSettle();
      expect(find.text(citClass.displayName), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('timetable_mode_room')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('labs_only_filter_chip')), findsOneWidget);

      // Open Add Slot dialog and confirm live conflict warning appears when
      // selecting an already-booked slot.
      await tester.tap(find.byKey(const ValueKey('add_timetable_slot_button')));
      await tester.pumpAndSettle();
      expect(find.text('Add Timetable Slot'), findsOneWidget);
      expect(find.byKey(const ValueKey('dialog_conflict_warning')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Zero RenderFlex overflow on mobile 360x800 across modes and Add Slot dialog',
    (tester) async {
      setViewport(tester, const Size(360, 800));
      final role = Role(
        id: 'r-admin',
        name: 'Administrator',
        code: 'admin',
        isInstituteWide: true,
      );
      final user = User(
        id: 'u-admin',
        username: 'admin',
        displayName: 'Admin User',
        email: 'admin@gilt.edu',
        role: UserRole.admin,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: PermissionCodes.allCodes.toSet(),
      );

      final defaultInstSlot = slotCitTheory.copyWith(
        id: 'slot-default-inst',
        instituteId: AppConstants.defaultInstituteId,
        periodSlot: 1,
        roomName: 'Room 4',
      );
      final stores = await buildStores(
        slots: [defaultInstSlot, slotCitLab, slotLtTheory],
      );

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final mode in ['byClass', 'byTeacher', 'room', 'live']) {
        await tester.tap(find.byKey(ValueKey('timetable_mode_$mode')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow in $mode');
      }

      // Open Add Slot dialog at 360x800.
      await tester.tap(find.byKey(const ValueKey('add_timetable_slot_button')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Zero RenderFlex overflow on mobile 360x800 for Teacher My Schedule',
    (tester) async {
      setViewport(tester, const Size(360, 800));
      final role = Role(
        id: 'r-teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      final user = User(
        id: 'u-teacher',
        username: 'alice',
        displayName: 'Alice Teacher',
        email: 'alice@gilt.edu',
        role: UserRole.teacher,
      );
      configureRole(
        userId: user.id,
        roles: [role],
        grants: {
          PermissionCodes.timetableView,
          PermissionCodes.attendanceMark,
        },
        departmentIds: [deptCit.id],
      );

      final stores = await buildStores(slots: [slotCitTheory, slotCitLab]);

      await tester.pumpWidget(
        wrap(
          user: user,
          roles: [role],
          departmentIds: [deptCit.id],
          instituteStore: stores.instituteStore,
          timetableStore: stores.timetableStore,
          onNavigateToAttendance: ({
            required classId,
            required subjectId,
            periodSlot,
          }) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('my_schedule_summary_strip')), findsOneWidget);
      expect(find.text('2 periods/wk'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Shows clear empty state when HOD department has no classes', (tester) async {
    setViewport(tester, const Size(1280, 800));
    final role = Role(
      id: 'r-hod',
      name: 'HOD',
      code: 'hod',
      isInstituteWide: false,
    );
    final user = User(
      id: 'u-hod',
      username: 'hod_empty',
      displayName: 'HOD Empty',
      email: 'hod@gilt.edu',
      role: UserRole.hod,
    );
    configureRole(
      userId: user.id,
      roles: [role],
      grants: {
        PermissionCodes.timetableView,
        PermissionCodes.timetableManage,
      },
      departmentIds: [deptCit.id],
    );

    final stores = await buildStores(slots: [], classes: [ltClass]);

    await tester.pumpWidget(
      wrap(
        user: user,
        roles: [role],
        departmentIds: [deptCit.id],
        instituteStore: stores.instituteStore,
        timetableStore: stores.timetableStore,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No Classes Available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
