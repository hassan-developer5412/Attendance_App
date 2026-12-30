import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/department.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late DatabaseHelper dbHelper;
  late UserRepository userRepo;
  late UserRoleRepository userRoleRepo;
  late RoleRepository roleRepo;
  late DepartmentRepository deptRepo;
  late StreamController<List<ConnectivityResult>> connectivityController;
  late ConnectivityService fakeConnectivity;

  late Role superAdminRole;
  late Role adminRole;
  late Role teacherRole;

  Future<String> seedUser({
    required String id,
    required String username,
    required String role,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('users', {
      'id': id,
      'username': username,
      'password_hash': 'hash',
      'display_name': username,
      'email': '$username@gilt.edu',
      'role': role,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_suspended': 0,
      'failed_login_attempts': 0,
    });
    return id;
  }

  Future<void> seedUserRole({
    required String userId,
    required String roleId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('user_roles', {
      'id': UuidUtils.generate(),
      'user_id': userId,
      'role_id': roleId,
      'institute_id': AppConstants.defaultInstituteId,
      'assigned_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });
  }

  void signInAs({
    required String userId,
    required Role role,
    Iterable<String> permissions = const [],
  }) {
    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([superAdminRole, adminRole, teacherRole]);
    PermissionService.instance.loadPermissions(
      PermissionCodes.allCodes.map(
        (code) => Permission(
          id: 'p_$code',
          code: code,
          module: code.split('.').first,
          description: code,
        ),
      ),
    );
    PermissionService.instance.loadRolePermissions({
      role.id: permissions.toSet(),
    });
    PermissionService.instance.assignRoleToUser(userId, role.id);
    PermissionService.instance.currentUserId = userId;
  }

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    dbHelper = DatabaseHelper.forTesting(db);

    connectivityController =
        StreamController<List<ConnectivityResult>>.broadcast();
    fakeConnectivity = ConnectivityService.forTesting(
      checkConnectivity: () async => const [ConnectivityResult.wifi],
      onConnectivityChanged: connectivityController.stream,
      reachabilityProbe: () async => true,
      debounceDuration: Duration.zero,
    );
    await fakeConnectivity.start();
    SyncService.instance.setConnectivityServiceForTesting(
      fakeConnectivity,
      bypassEnabledCheck: true,
    );

    userRepo = UserRepository(dbHelper: dbHelper);
    userRoleRepo = UserRoleRepository(dbHelper: dbHelper);
    roleRepo = RoleRepository(dbHelper: dbHelper);
    deptRepo = DepartmentRepository(dbHelper: dbHelper);

    adminRole = (await roleRepo.getByCode('admin'))!;
    teacherRole = (await roleRepo.getByCode('teacher'))!;

    final now = DateTime.now().toUtc().toIso8601String();
    superAdminRole = Role(
      id: UuidUtils.deterministic('roles', 'super_admin'),
      name: 'Super Admin',
      code: 'super_admin',
      isCustom: false,
      isInstituteWide: true,
    );
    await db.insert('roles', {
      'id': superAdminRole.id,
      'name': superAdminRole.name,
      'code': superAdminRole.code,
      'description': 'Top-level system authority',
      'is_custom': 0,
      'is_institute_wide': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
      'institute_id': AppConstants.defaultInstituteId,
    });
  });

  tearDown(() async {
    PermissionService.instance.reset();
    SyncService.instance.resetStatusForTesting();
    await connectivityController.close();
    await db.close();
  });

  group('Seeded role_permissions parity', () {
    test('admin excludes teacher-only classroom actions and retains policy grants', () async {
      final adminCodes = await roleRepo.getPermissionCodesForRole(adminRole.id);
      expect(adminCodes, hasLength(31));
      expect(adminCodes, isNot(contains(PermissionCodes.attendanceMark)));
      expect(adminCodes, isNot(contains(PermissionCodes.attendanceEdit)));
      expect(adminCodes, isNot(contains(PermissionCodes.attendanceDelete)));
      expect(adminCodes, isNot(contains(PermissionCodes.syllabusManage)));
      expect(adminCodes, isNot(contains(PermissionCodes.testManage)));
      expect(adminCodes, contains(PermissionCodes.attendanceCorrectAfterDeadline));
      expect(adminCodes, contains(PermissionCodes.leaveApprove));
      expect(adminCodes, contains(PermissionCodes.testView));
      expect(adminCodes, contains(PermissionCodes.dashboardView));
    });

    test('hod and teacher include dashboard.view; student excludes it', () async {
      final hodRole = (await roleRepo.getByCode('hod'))!;
      final studentRole = (await roleRepo.getByCode('student'))!;

      final hodCodes = await roleRepo.getPermissionCodesForRole(hodRole.id);
      final teacherCodes = await roleRepo.getPermissionCodesForRole(teacherRole.id);
      final studentCodes = await roleRepo.getPermissionCodesForRole(studentRole.id);

      expect(hodCodes, contains(PermissionCodes.dashboardView));
      expect(hodCodes, isNot(contains(PermissionCodes.userView)));
      expect(hodCodes, isNot(contains(PermissionCodes.labView)));
      expect(teacherCodes, contains(PermissionCodes.dashboardView));
      expect(studentCodes, isNot(contains(PermissionCodes.dashboardView)));
    });
  });

  group('super_admin protection at repository layer', () {
    test('non-super_admin cannot suspend, delete, or mutate super_admin user', () async {
      final saId = await seedUser(
        id: 'u_super',
        username: 'super',
        role: 'super_admin',
      );
      await seedUserRole(userId: saId, roleId: superAdminRole.id);

      final dualSaId = await seedUser(
        id: 'u_dual_super',
        username: 'dual_super',
        role: 'admin',
      );
      await seedUserRole(userId: dualSaId, roleId: superAdminRole.id);

      final normalId = await seedUser(
        id: 'u_normal',
        username: 'normal',
        role: 'teacher',
      );

      signInAs(
        userId: 'u_admin',
        role: adminRole,
        permissions: [
          PermissionCodes.userManageRoles,
          PermissionCodes.userEdit,
          PermissionCodes.userDelete,
        ],
      );

      for (final target in [saId, dualSaId]) {
        await expectLater(
          () => userRepo.softDelete(target),
          throwsA(isA<PermissionDeniedException>()),
        );
        await expectLater(
          () => userRepo.toggleSuspension(target, suspend: true),
          throwsA(isA<PermissionDeniedException>()),
        );
        await expectLater(
          () => userRepo.updateLegacyRoleColumn(target, UserRole.teacher),
          throwsA(isA<PermissionDeniedException>()),
        );
        await expectLater(
          () => userRepo.assignTeacherDetails(
            userId: target,
            departmentId: 'dept_cs',
          ),
          throwsA(isA<PermissionDeniedException>()),
        );
      }

      // Cannot escalate a normal user to super_admin either.
      await expectLater(
        () => userRepo.updateLegacyRoleColumn(normalId, UserRole.superAdmin),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('non-super_admin cannot assign, revoke, or alter super_admin role assignments', () async {
      final saId = await seedUser(
        id: 'u_super_2',
        username: 'super2',
        role: 'super_admin',
      );
      await seedUserRole(userId: saId, roleId: superAdminRole.id);
      await seedUserRole(userId: saId, roleId: teacherRole.id);

      final normalId = await seedUser(
        id: 'u_normal_2',
        username: 'normal2',
        role: 'teacher',
      );

      signInAs(
        userId: 'u_admin_2',
        role: adminRole,
        permissions: [PermissionCodes.userManageRoles],
      );

      await expectLater(
        () => userRoleRepo.assignRoleToUser(
          userId: normalId,
          roleId: superAdminRole.id,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => userRoleRepo.assignRoleToUser(
          userId: saId,
          roleId: adminRole.id,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => userRoleRepo.revokeRoleFromUser(saId, superAdminRole.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => userRoleRepo.revokeRoleFromUser(saId, teacherRole.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => userRoleRepo.revokeAllRolesForUser(saId),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('non-super_admin cannot modify super_admin role definition or grants', () async {
      signInAs(
        userId: 'u_admin_3',
        role: adminRole,
        permissions: [PermissionCodes.userManageRoles],
      );

      await expectLater(
        () => roleRepo.update(superAdminRole.copyWith(name: 'Hacked')),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => roleRepo.grantPermission(
          superAdminRole.id,
          PermissionCodes.studentView,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => roleRepo.revokePermission(
          superAdminRole.id,
          PermissionCodes.studentView,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => roleRepo.replaceRolePermissions(
          superAdminRole.id,
          [PermissionCodes.studentView],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('super_admin can manage super_admin accounts and role grants', () async {
      final saTargetId = await seedUser(
        id: 'u_super_target',
        username: 'super_target',
        role: 'super_admin',
      );
      await seedUserRole(userId: saTargetId, roleId: superAdminRole.id);

      signInAs(userId: 'u_super_caller', role: superAdminRole);

      await userRepo.toggleSuspension(saTargetId, suspend: true, reason: 'Audit');
      final suspended = await userRepo.getById(saTargetId);
      expect(suspended?.isSuspended, isTrue);

      await userRoleRepo.revokeRoleFromUser(saTargetId, superAdminRole.id);
      expect(await userRoleRepo.getAssignmentsForUser(saTargetId), isEmpty);

      await roleRepo.replaceRolePermissions(
        superAdminRole.id,
        [PermissionCodes.dashboardView],
      );
      expect(
        await roleRepo.getPermissionCodesForRole(superAdminRole.id),
        equals({PermissionCodes.dashboardView}),
      );
    });
  });

  group('Missing repository permission checks closed', () {
    test('department_repository.softDelete and restore reject unauthorized callers', () async {
      final dept = Department(id: 'dept_test', name: 'Test Dept', code: 'TST');
      await db.insert('departments', dept.toMap());

      // Unauthenticated
      PermissionService.instance.reset();
      await expectLater(
        () => deptRepo.softDelete(dept.id),
        throwsA(isA<PermissionDeniedException>().having(
          (e) => e.permissionCode,
          'permissionCode',
          equals(PermissionCodes.settingManage),
        )),
      );
      await expectLater(
        () => deptRepo.restore(dept.id),
        throwsA(isA<PermissionDeniedException>().having(
          (e) => e.permissionCode,
          'permissionCode',
          equals(PermissionCodes.settingManage),
        )),
      );

      // Authenticated without setting.manage
      signInAs(
        userId: 'u_no_settings',
        role: adminRole,
        permissions: [PermissionCodes.studentView],
      );
      await expectLater(
        () => deptRepo.softDelete(dept.id),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => deptRepo.restore(dept.id),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Authorized with setting.manage
      signInAs(
        userId: 'u_settings_admin',
        role: adminRole,
        permissions: [PermissionCodes.settingManage],
      );
      await deptRepo.softDelete(dept.id);
      expect(await deptRepo.getById(dept.id), isNull);
      await deptRepo.restore(dept.id);
      expect(await deptRepo.getById(dept.id), isNotNull);
    });

    test('user_repository.assignTeacherDetails rejects unauthorized callers', () async {
      final teacherUserId = await seedUser(
        id: 'u_teacher_target',
        username: 'teacher_target',
        role: 'teacher',
      );

      // Unauthenticated
      PermissionService.instance.reset();
      await expectLater(
        () => userRepo.assignTeacherDetails(
          userId: teacherUserId,
          departmentId: 'dept_cs',
        ),
        throwsA(isA<PermissionDeniedException>().having(
          (e) => e.permissionCode,
          'permissionCode',
          equals(PermissionCodes.userManageRoles),
        )),
      );

      // Authenticated without user.manage_roles
      signInAs(
        userId: 'u_teacher_caller',
        role: teacherRole,
        permissions: [PermissionCodes.studentView],
      );
      await expectLater(
        () => userRepo.assignTeacherDetails(
          userId: teacherUserId,
          departmentId: 'dept_cs',
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Authorized with user.manage_roles
      signInAs(
        userId: 'u_role_admin',
        role: adminRole,
        permissions: [PermissionCodes.userManageRoles],
      );
      await userRepo.assignTeacherDetails(
        userId: teacherUserId,
        departmentId: 'dept_cs',
      );
      final depts = await db.query(
        'user_departments',
        where: 'user_id = ?',
        whereArgs: [teacherUserId],
      );
      expect(depts.any((d) => d['department_id'] == 'dept_cs'), isTrue);
    });
  });
}
