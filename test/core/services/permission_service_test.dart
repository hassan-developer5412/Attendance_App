import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Unit tests for [PermissionService.hasPermission].
///
/// Covers the core logic: institute-wide authority (Admin / Principal / VP),
/// department scoping for HOD, and permission absence when no user is logged in.
void main() {
  late PermissionService service;

  setUp(() {
    service = PermissionService.instance;
    // Reset state between tests.
    service.reset();
  });

  group('institute-wide authority', () {
    test('Admin honors explicit role_permissions grants and bypasses department scoping', () {
      // Arrange: assign admin role with explicit grants only.
      final adminRole = Role(
        id: 'r1',
        name: 'Administrator',
        code: 'admin',
        isInstituteWide: true,
      );
      service.loadRoles([adminRole]);
      service.loadPermissions(
        PermissionCodes.allCodes.map(
          (code) => Permission(
            id: 'p_$code',
            code: code,
            module: code.split('.').first,
            description: code,
          ),
        ),
      );
      service.grantPermissionToRole(adminRole.id, PermissionCodes.studentCreate);
      service.grantPermissionToRole(adminRole.id, PermissionCodes.feeManage);
      service.assignRoleToUser('u1', adminRole.id);

      // Granted permissions succeed regardless of department.
      expect(service.hasPermission(PermissionCodes.studentCreate, userId: 'u1'), isTrue);
      expect(
        service.hasPermission(PermissionCodes.studentCreate, userId: 'u1', departmentId: 'dept_any'),
        isTrue,
      );
      expect(service.hasPermission(PermissionCodes.feeManage, userId: 'u1'), isTrue);

      // Revoked / ungranted permissions must be denied for admin.
      expect(service.hasPermission(PermissionCodes.dashboardView, userId: 'u1'), isFalse);
      expect(service.hasPermission(PermissionCodes.attendanceMark, userId: 'u1'), isFalse);
      expect(service.hasPermission(PermissionCodes.attendanceEdit, userId: 'u1'), isFalse);
      expect(service.hasPermission(PermissionCodes.attendanceDelete, userId: 'u1'), isFalse);
      expect(service.hasPermission(PermissionCodes.syllabusManage, userId: 'u1'), isFalse);
      expect(service.hasPermission(PermissionCodes.testManage, userId: 'u1'), isFalse);

      expect(
        service.permissionsForUser('u1'),
        equals({PermissionCodes.studentCreate, PermissionCodes.feeManage}),
      );
    });

    test('Vice Principal honors explicit grants instead of bypassing checks', () {
      final vpRole = Role(
        id: 'r2',
        name: 'Vice Principal',
        code: 'vice_principal',
        isInstituteWide: true,
      );
      service.loadRoles([vpRole]);
      service.grantPermissionToRole(vpRole.id, PermissionCodes.teacherView);
      service.assignRoleToUser('u2', vpRole.id);

      expect(service.hasPermission(PermissionCodes.teacherView, userId: 'u2'), isTrue);
      expect(service.hasPermission(PermissionCodes.attendanceMark, userId: 'u2'), isFalse);
    });
  });

  group('department scoping for HOD', () {
    test('HOD only sees permissions when user is assigned to the department', () {
      final hodRole = Role(
        id: 'r3',
        name: 'Head of Department',
        code: 'hod',
        isInstituteWide: false,
      );
      service.loadRoles([hodRole]);
      service.grantPermissionToRole(hodRole.id, PermissionCodes.studentView);
      service.assignRoleToUser('u3', hodRole.id);
      // User is scoped to department 'd1'.
      service.setUserDepartments('u3', <String>{'d1'});

      // Without a department constraint the role holds the permission.
      expect(service.hasPermission(PermissionCodes.studentView, userId: 'u3'), isTrue);

      // With a matching department constraint it still holds.
      expect(service.hasPermission(PermissionCodes.studentView, userId: 'u3', departmentId: 'd1'), isTrue);

      // With a non-matching department constraint it does NOT hold.
      expect(service.hasPermission(PermissionCodes.studentView, userId: 'u3', departmentId: 'd2'), isFalse);
    });

    test('Teacher is not department-scoped (no departmentId needed)', () {
      final teacherRole = Role(
        id: 'r4',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      service.loadRoles([teacherRole]);
      service.grantPermissionToRole(teacherRole.id, PermissionCodes.attendanceMark);
      service.assignRoleToUser('u4', teacherRole.id);

      // Teachers are not department-scoped: the permission holds without a departmentId.
      expect(service.hasPermission(PermissionCodes.attendanceMark, userId: 'u4'), isTrue);
      // Passing a random departmentId should not break it.
      expect(service.hasPermission(PermissionCodes.attendanceMark, userId: 'u4', departmentId: 'unused'), isTrue);
    });
  });

  group('no current user', () {
    test('returns false when no user is logged in', () {
      expect(service.hasPermission(PermissionCodes.studentCreate), isFalse);
      expect(
        service.hasAllPermissions([PermissionCodes.studentCreate]),
        isFalse,
      );
      expect(
        service.hasAnyPermission([PermissionCodes.studentCreate]),
        isFalse,
      );
    });
  });

  group('suspended user fail-closed', () {
    test('suspended user immediately fails all permission checks', () {
      final adminRole = Role(
        id: 'r_adm',
        name: 'Admin',
        code: 'admin',
        isInstituteWide: true,
      );
      service.loadRoles([adminRole]);
      service.assignRoleToUser('u_susp', adminRole.id);
      service.currentUserId = 'u_susp';
      service.setUserSuspended('u_susp', true);

      expect(service.isUserSuspended('u_susp'), isTrue);
      expect(service.isUserSuspended(), isTrue);
      expect(service.hasPermission(PermissionCodes.studentCreate), isFalse);
      expect(
        service.hasAllPermissions([PermissionCodes.studentCreate]),
        isFalse,
      );
      expect(
        service.hasAnyPermission([PermissionCodes.studentCreate]),
        isFalse,
      );
      expect(service.canManageRoles(), isFalse);
      expect(service.permissionsForUser('u_susp'), isEmpty);
    });

    test('empty permissions list fail-closed returns false', () {
      service.currentUserId = 'u1';
      expect(service.hasAllPermissions([]), isFalse);
      expect(service.hasAnyPermission([]), isFalse);
    });
  });

  group('SyncService internal bypass (withSyncBypass)', () {
    test('bypass is active strictly within withSyncBypass scope and reverts to fail-closed afterwards', () async {
      final teacherRole = Role(
        id: 'r_teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      service.loadRoles([teacherRole]);
      service.assignRoleToUser('u_teacher', teacherRole.id);
      service.currentUserId = 'u_teacher';

      // Before bypass: non-admin user cannot manage roles.
      expect(service.isSyncBypassActive, isFalse);
      expect(service.canManageRoles(), isFalse);

      // Inside bypass: canManageRoles succeeds, while normal hasPermission stays fail-closed.
      final result = await service.withSyncBypass(() async {
        expect(service.isSyncBypassActive, isTrue);
        expect(service.canManageRoles(), isTrue);
        expect(service.hasPermission(PermissionCodes.studentCreate), isFalse);
        return 'synced';
      });

      expect(result, equals('synced'));

      // Immediately after bypass: reverts to fail-closed.
      expect(service.isSyncBypassActive, isFalse);
      expect(service.canManageRoles(), isFalse);
    });

    test('bypass reverts to fail-closed even when action throws', () async {
      final studentRole = Role(
        id: 'r_student',
        name: 'Student',
        code: 'student',
        isInstituteWide: false,
      );
      service.loadRoles([studentRole]);
      service.assignRoleToUser('u_student', studentRole.id);
      service.currentUserId = 'u_student';

      expect(service.canManageRoles(), isFalse);

      await expectLater(
        service.withSyncBypass(() async {
          expect(service.isSyncBypassActive, isTrue);
          expect(service.canManageRoles(), isTrue);
          throw StateError('simulated sync failure');
        }),
        throwsStateError,
      );

      // Immediately after exception: flag is reset and fail-closed is restored.
      expect(service.isSyncBypassActive, isFalse);
      expect(service.canManageRoles(), isFalse);
    });

    test('unauthenticated and suspended users still fail closed inside withSyncBypass', () async {
      // Unauthenticated (currentUserId == null)
      await service.withSyncBypass(() async {
        expect(service.isSyncBypassActive, isTrue);
        expect(service.canManageRoles(), isFalse);
      });
      expect(service.isSyncBypassActive, isFalse);

      // Suspended user
      final teacherRole = Role(
        id: 'r_teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      service.loadRoles([teacherRole]);
      service.assignRoleToUser('u_susp_teacher', teacherRole.id);
      service.currentUserId = 'u_susp_teacher';
      service.setUserSuspended('u_susp_teacher', true);

      await service.withSyncBypass(() async {
        expect(service.isSyncBypassActive, isTrue);
        expect(service.canManageRoles(), isFalse);
      });
      expect(service.isSyncBypassActive, isFalse);
    });

    test('concurrent withSyncBypass calls keep bypass active until the last caller exits', () async {
      final teacherRole = Role(
        id: 'r_teacher_concurrent',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );
      service.loadRoles([teacherRole]);
      service.assignRoleToUser('u_teacher_c', teacherRole.id);
      service.currentUserId = 'u_teacher_c';

      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      final thirdStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final releaseSecond = Completer<void>();
      final releaseThird = Completer<void>();

      final f1 = service.withSyncBypass(() async {
        firstStarted.complete();
        await releaseFirst.future;
      });
      final f2 = service.withSyncBypass(() async {
        secondStarted.complete();
        await releaseSecond.future;
        throw StateError('sibling pull failed');
      });
      final f3 = service.withSyncBypass(() async {
        thirdStarted.complete();
        await releaseThird.future;
      });

      await Future.wait([
        firstStarted.future,
        secondStarted.future,
        thirdStarted.future,
      ]);

      expect(service.isSyncBypassActive, isTrue);
      expect(service.canManageRoles(), isTrue);

      // First caller finishes: bypass must stay active for callers 2 and 3.
      releaseFirst.complete();
      await f1;
      expect(service.isSyncBypassActive, isTrue);
      expect(service.canManageRoles(), isTrue);

      // Second caller throws: bypass must STILL stay active for caller 3.
      releaseSecond.complete();
      await expectLater(f2, throwsStateError);
      expect(service.isSyncBypassActive, isTrue);
      expect(service.canManageRoles(), isTrue);

      // Third (last) caller finishes: bypass now turns off and reverts fail-closed.
      releaseThird.complete();
      await f3;
      expect(service.isSyncBypassActive, isFalse);
      expect(service.canManageRoles(), isFalse);
    });
  });

  group('Super Admin role', () {
    test('UserRole.fromString maps super_admin and superAdmin to superAdmin', () {
      expect(UserRole.fromString('super_admin'), equals(UserRole.superAdmin));
      expect(UserRole.fromString('superAdmin'), equals(UserRole.superAdmin));
      expect(UserRole.fromString('  super_admin  '), equals(UserRole.superAdmin));
      expect(UserRole.superAdmin.code, equals('super_admin'));
      expect(UserRole.superAdmin.value, equals('super_admin'));
    });

    test('super_admin is predefined and institute-wide', () {
      expect(Role.predefinedCodes, contains('super_admin'));
      expect(Role.instituteWideCodes, contains('super_admin'));
      expect(Role.isCodeInstituteWide('super_admin'), isTrue);
      expect(Role.isCodeInstituteWide('teacher'), isFalse);
    });

    test('super_admin role holds every permission and can manage roles', () {
      final superAdminRole = Role(
        id: 'r_super',
        name: 'Super Administrator',
        code: 'super_admin',
        isInstituteWide: true,
      );
      service.loadRoles([superAdminRole]);
      // Register every permission so the institute-wide union reflects all modules.
      service.loadPermissions(
        PermissionCodes.allCodes.map(
          (code) => Permission(
            id: 'p_$code',
            code: code,
            module: code.split('.').first,
            description: code,
          ),
        ),
      );
      service.assignRoleToUser('u_super', superAdminRole.id);
      service.currentUserId = 'u_super';

      // Institute-wide authority bypasses all permission checks.
      expect(service.hasPermission(PermissionCodes.studentCreate, userId: 'u_super'), isTrue);
      expect(service.hasPermission(PermissionCodes.settingManage, userId: 'u_super'), isTrue);
      expect(service.hasPermission(PermissionCodes.userManageRoles, userId: 'u_super'), isTrue);
      expect(service.hasPermission(PermissionCodes.attendanceMark, userId: 'u_super'), isTrue);
      expect(service.canManageRoles(userId: 'u_super'), isTrue);
      expect(
        service.permissionsForUser('u_super'),
        contains(PermissionCodes.dashboardView),
      );
    });
  });
}
