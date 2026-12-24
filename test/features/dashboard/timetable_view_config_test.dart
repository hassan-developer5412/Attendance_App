import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/features/dashboard/presentation/timetable_view_config.dart';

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
    bool isLoaded = true,
    bool isSuspended = false,
  })  : _loaded = isLoaded,
        _suspended = isSuspended;

  final String? userId;
  final List<Role> testRoles;
  final List<String> departmentIds;
  final bool _loaded;
  final bool _suspended;

  @override
  String? get currentUserId => userId;

  @override
  List<Role> get currentUserRoles => List.unmodifiable(testRoles);

  @override
  List<String> get currentUserDepartmentIds => List.unmodifiable(departmentIds);

  @override
  bool get isLoaded => _loaded;

  @override
  bool get isSuspended => _suspended;

  @override
  bool get isAuthenticated => userId != null && !_suspended;
}

class _FakeInstituteStore extends InstituteStore {
  _FakeInstituteStore({this.testTeachers = const []});
  final List<Teacher> testTeachers;

  @override
  List<Teacher> get teachers => List.unmodifiable(testTeachers);
}

void main() {
  const deptCit = 'dept-cit';
  const deptLt = 'dept-lt';

  final citClass = SchoolClass(
    id: 'cls-cit-1',
    name: 'CIT',
    section: 'A',
    room: 'Room 101',
    departmentId: deptCit,
  );
  final ltClass = SchoolClass(
    id: 'cls-lt-1',
    name: 'LT',
    section: 'A',
    room: 'Room 201',
    departmentId: deptLt,
  );

  User makeUser(String id, UserRole role) {
    return User(
      id: id,
      username: 'user_$id',
      displayName: 'User $id',
      email: '$id@institute.edu',
      role: role,
      isDefaultPassword: false,
    );
  }

  Teacher makeTeacher({
    required String id,
    required String userId,
    String? departmentId,
    bool isActive = true,
    bool isDeleted = false,
  }) {
    return Teacher(
      id: id,
      name: 'Teacher $id',
      subject: 'CS',
      userId: userId,
      departmentId: departmentId,
      isActive: isActive,
      isDeleted: isDeleted,
    );
  }

  void configurePermissions({
    required String userId,
    required List<Role> roles,
    required Map<String, Set<String>> grants,
    Iterable<String> departmentIds = const [],
  }) {
    final ps = PermissionService.instance;
    ps.reset();
    ps.currentUserId = userId;
    ps.loadPermissions(
      PermissionCodes.allCodes.map(
        (code) => Permission(
          id: 'perm-$code',
          code: code,
          module: code.split('.').first,
          description: code,
        ),
      ),
    );
    ps.loadRoles(roles);
    ps.loadRolePermissions(grants);
    ps.setUserRoles(userId, roles.map((r) => r.id));
    ps.setUserDepartments(userId, departmentIds);
  }

  setUp(() {
    PermissionService.instance.reset();
  });

  tearDown(() {
    PermissionService.instance.reset();
  });

  test('Admin (institute-wide) defaults to live and can manage all classes', () {
    const userId = 'u-admin';
    final adminRole = Role(
      id: 'r-admin',
      name: 'Administrator',
      code: 'admin',
      isInstituteWide: true,
    );
    configurePermissions(
      userId: userId,
      roles: [adminRole],
      grants: {adminRole.id: PermissionCodes.allCodes.toSet()},
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.admin)),
      rbacStore: _FakeRBACStore(userId: userId, testRoles: [adminRole]),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(),
    );

    expect(config.defaultMode, TimetableViewMode.live);
    expect(config.allowedModes, [
      TimetableViewMode.live,
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.linkedTeacher, isNull);
    expect(config.scopedDepartmentIds, isNull);
    expect(config.isDepartmentScoped, isFalse);
    expect(config.defaultLabsOnly, isFalse);
    expect(config.canManageAny, isTrue);
    expect(config.canManageClass(citClass), isTrue);
    expect(config.canManageClass(ltClass), isTrue);
    expect(config.showQuickAttendance, isFalse);
  });

  test('Principal with linked teacher includes mySchedule first', () {
    const userId = 'u-principal';
    final principalRole = Role(
      id: 'r-principal',
      name: 'Principal',
      code: 'principal',
      isInstituteWide: true,
    );
    final teacher = makeTeacher(
      id: 't-principal',
      userId: userId,
      departmentId: deptCit,
    );
    configurePermissions(
      userId: userId,
      roles: [principalRole],
      grants: {principalRole.id: PermissionCodes.allCodes.toSet()},
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.principal)),
      rbacStore: _FakeRBACStore(userId: userId, testRoles: [principalRole]),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(testTeachers: [teacher]),
    );

    expect(config.defaultMode, TimetableViewMode.live);
    expect(config.allowedModes, [
      TimetableViewMode.mySchedule,
      TimetableViewMode.live,
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.linkedTeacher, equals(teacher));
    expect(config.canManageAny, isTrue);
    expect(config.showQuickAttendance, isTrue);
  });

  test('HOD without linked teacher is department-scoped and manages own dept only', () {
    const userId = 'u-hod-1';
    final hodRole = Role(
      id: 'r-hod',
      name: 'Head of Department',
      code: 'hod',
      isInstituteWide: false,
    );
    configurePermissions(
      userId: userId,
      roles: [hodRole],
      grants: {
        hodRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.timetableManage,
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.hod)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [hodRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(),
    );

    expect(config.defaultMode, TimetableViewMode.byClass);
    expect(config.allowedModes, [
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.linkedTeacher, isNull);
    expect(config.scopedDepartmentIds, {deptCit});
    expect(config.isDepartmentScoped, isTrue);
    expect(config.canManageAny, isTrue);
    expect(config.canManageClass(citClass), isTrue);
    expect(config.canManageClass(ltClass), isFalse);
    expect(config.canManageDepartment(null), isFalse);
    expect(config.showQuickAttendance, isFalse);
  });

  test('HOD with linked teacher keeps mySchedule first and defaults to byClass', () {
    const userId = 'u-hod-2';
    final hodRole = Role(
      id: 'r-hod',
      name: 'Head of Department',
      code: 'hod',
      isInstituteWide: false,
    );
    final teacher = makeTeacher(
      id: 't-hod',
      userId: userId,
      departmentId: deptCit,
    );
    configurePermissions(
      userId: userId,
      roles: [hodRole],
      grants: {
        hodRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.timetableManage,
          PermissionCodes.attendanceMark,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.hod)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [hodRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(testTeachers: [teacher]),
    );

    expect(config.defaultMode, TimetableViewMode.byClass);
    expect(config.allowedModes, [
      TimetableViewMode.mySchedule,
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.linkedTeacher, equals(teacher));
    expect(config.showQuickAttendance, isTrue);
  });

  test('Teacher with linked record defaults to mySchedule and shows quick attendance', () {
    const userId = 'u-teacher-1';
    final teacherRole = Role(
      id: 'r-teacher',
      name: 'Teacher',
      code: 'teacher',
      isInstituteWide: false,
    );
    final teacher = makeTeacher(
      id: 't-1',
      userId: userId,
      departmentId: deptCit,
    );
    configurePermissions(
      userId: userId,
      roles: [teacherRole],
      grants: {
        teacherRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.teacher)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [teacherRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(testTeachers: [teacher]),
    );

    expect(config.defaultMode, TimetableViewMode.mySchedule);
    expect(config.allowedModes, [
      TimetableViewMode.mySchedule,
      TimetableViewMode.byClass,
      TimetableViewMode.room,
    ]);
    expect(config.linkedTeacher, equals(teacher));
    expect(config.defaultLabsOnly, isFalse);
    expect(config.canManageAny, isFalse);
    expect(config.canManageClass(citClass), isFalse);
    expect(config.showQuickAttendance, isTrue);
  });

  test('Teacher without linked record falls back safely to byClass', () {
    const userId = 'u-teacher-unlinked';
    final teacherRole = Role(
      id: 'r-teacher',
      name: 'Teacher',
      code: 'teacher',
      isInstituteWide: false,
    );
    final inactiveTeacher = makeTeacher(
      id: 't-inactive',
      userId: userId,
      departmentId: deptCit,
      isActive: false,
    );
    final deletedTeacher = makeTeacher(
      id: 't-deleted',
      userId: userId,
      departmentId: deptCit,
      isDeleted: true,
    );
    configurePermissions(
      userId: userId,
      roles: [teacherRole],
      grants: {
        teacherRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.attendanceMark,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.teacher)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [teacherRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(
        testTeachers: [inactiveTeacher, deletedTeacher],
      ),
    );

    expect(config.linkedTeacher, isNull);
    expect(config.defaultMode, TimetableViewMode.byClass);
    expect(config.allowedModes, [
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.showQuickAttendance, isFalse);
  });

  test('Lab In-Charge defaults to room with defaultLabsOnly true', () {
    const userId = 'u-lab';
    final labRole = Role(
      id: 'r-lab',
      name: 'Lab In-Charge',
      code: 'lab_in_charge',
      isInstituteWide: false,
    );
    configurePermissions(
      userId: userId,
      roles: [labRole],
      grants: {
        labRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.labView,
          PermissionCodes.labManage,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.labInCharge)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [labRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(),
    );

    expect(config.defaultMode, TimetableViewMode.room);
    expect(config.defaultLabsOnly, isTrue);
    expect(config.allowedModes, [
      TimetableViewMode.room,
      TimetableViewMode.live,
      TimetableViewMode.byClass,
    ]);
    expect(config.canManageAny, isFalse);
    expect(config.showQuickAttendance, isFalse);
  });

  test('Assistant and Accountant resolve to read-only byClass preset', () {
    for (final entry in [
      (id: 'u-assistant', role: UserRole.assistant, code: 'assistant', name: 'Assistant'),
      (id: 'u-accountant', role: UserRole.accountant, code: 'accountant', name: 'Accountant'),
    ]) {
      final role = Role(
        id: 'r-${entry.code}',
        name: entry.name,
        code: entry.code,
        isInstituteWide: false,
      );
      configurePermissions(
        userId: entry.id,
        roles: [role],
        grants: {
          role.id: {PermissionCodes.timetableView},
        },
        departmentIds: [deptCit],
      );

      final config = TimetableViewConfig.resolve(
        authStore: _FakeAuthStore(makeUser(entry.id, entry.role)),
        rbacStore: _FakeRBACStore(
          userId: entry.id,
          testRoles: [role],
          departmentIds: [deptCit],
        ),
        permissionService: PermissionService.instance,
        instituteStore: _FakeInstituteStore(),
      );

      expect(config.defaultMode, TimetableViewMode.byClass);
      expect(config.allowedModes, [
        TimetableViewMode.byClass,
        TimetableViewMode.byTeacher,
        TimetableViewMode.room,
      ]);
      expect(config.defaultLabsOnly, isFalse);
      expect(config.canManageAny, isFalse);
      expect(config.isDepartmentScoped, isTrue);
      expect(config.showQuickAttendance, isFalse);
    }
  });

  test('Institute-wide custom role resolves purely from isInstituteWide', () {
    const userId = 'u-custom-wide';
    final customWide = Role(
      id: 'r-custom-wide',
      name: 'Academic Coordinator',
      code: 'academic_coordinator',
      isCustom: true,
      isInstituteWide: true,
    );
    configurePermissions(
      userId: userId,
      roles: [customWide],
      grants: {customWide.id: {PermissionCodes.timetableView}},
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.assistant)),
      rbacStore: _FakeRBACStore(userId: userId, testRoles: [customWide]),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(),
    );

    expect(config.defaultMode, TimetableViewMode.live);
    expect(config.allowedModes, [
      TimetableViewMode.live,
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.scopedDepartmentIds, isNull);
    expect(config.isDepartmentScoped, isFalse);
    expect(config.canManageAny, isTrue);
    expect(config.canManageClass(ltClass), isTrue);
  });

  test('Department-scoped read-only custom role resolves to byClass without manage', () {
    const userId = 'u-custom-ro';
    final customRo = Role(
      id: 'r-custom-ro',
      name: 'Department Observer',
      code: 'dept_observer',
      isCustom: true,
      isInstituteWide: false,
    );
    configurePermissions(
      userId: userId,
      roles: [customRo],
      grants: {customRo.id: {PermissionCodes.timetableView}},
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.assistant)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [customRo],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(),
    );

    expect(config.defaultMode, TimetableViewMode.byClass);
    expect(config.allowedModes, [
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.scopedDepartmentIds, {deptCit});
    expect(config.isDepartmentScoped, isTrue);
    expect(config.canManageAny, isFalse);
    expect(config.canManageClass(citClass), isFalse);
  });

  test('Multi-role HOD + Teacher chooses HOD preset and keeps mySchedule', () {
    const userId = 'u-hod-teacher';
    final hodRole = Role(
      id: 'r-hod',
      name: 'Head of Department',
      code: 'hod',
      isInstituteWide: false,
    );
    final teacherRole = Role(
      id: 'r-teacher',
      name: 'Teacher',
      code: 'teacher',
      isInstituteWide: false,
    );
    final teacher = makeTeacher(
      id: 't-multi',
      userId: userId,
      departmentId: deptCit,
    );
    configurePermissions(
      userId: userId,
      roles: [hodRole, teacherRole],
      grants: {
        hodRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.timetableManage,
        },
        teacherRole.id: {
          PermissionCodes.timetableView,
          PermissionCodes.attendanceMark,
        },
      },
      departmentIds: [deptCit],
    );

    final config = TimetableViewConfig.resolve(
      authStore: _FakeAuthStore(makeUser(userId, UserRole.hod)),
      rbacStore: _FakeRBACStore(
        userId: userId,
        testRoles: [hodRole, teacherRole],
        departmentIds: [deptCit],
      ),
      permissionService: PermissionService.instance,
      instituteStore: _FakeInstituteStore(testTeachers: [teacher]),
    );

    expect(config.defaultMode, TimetableViewMode.byClass);
    expect(config.allowedModes, [
      TimetableViewMode.mySchedule,
      TimetableViewMode.byClass,
      TimetableViewMode.byTeacher,
      TimetableViewMode.room,
    ]);
    expect(config.canManageAny, isTrue);
    expect(config.canManageClass(citClass), isTrue);
    expect(config.canManageClass(ltClass), isFalse);
    expect(config.showQuickAttendance, isTrue);
  });
}
