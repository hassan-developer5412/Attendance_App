import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/models/user_role.dart';
import 'package:attendance_app/core/models/user_permission_override.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/rbac_store.dart';

class _EmptyRoleRepository extends RoleRepository {
  @override
  Future<List<Role>> getAll({bool includeDeleted = false}) async => const [];

  @override
  Future<Set<String>> getPermissionCodesForRole(String roleId) async =>
      const <String>{};
}

class _EmptyPermissionRepository extends PermissionRepository {
  @override
  Future<List<Permission>> getAll({bool includeDeleted = false}) async =>
      const [];
}

class _EmptyUserRoleRepository extends UserRoleRepository {
  @override
  Future<List<UserRoleAssignment>> getAssignmentsForUser(String userId) async =>
      const [];

  @override
  Future<Set<String>> getDepartmentsForUser(String userId) async =>
      const <String>{};
}

class _FakeUserRepository extends UserRepository {
  @override
  Future<User?> getById(String id) async => null;
}

void main() {
  late RBACStore store;

  setUp(() {
    PermissionService.instance.reset();
    store = RBACStore();
  });

  group('RBACStore fail-closed checks', () {
    test('unauthenticated store (currentUserId == null) returns false for all permission checks', () {
      expect(store.currentUserId, isNull);
      expect(store.isAuthenticated, isFalse);
      expect(store.isLoaded, isFalse);

      expect(store.hasPermission(PermissionCodes.studentView), isFalse);
      expect(store.hasAnyPermission([PermissionCodes.studentView]), isFalse);
      expect(store.hasAllPermissions([PermissionCodes.studentView]), isFalse);
      expect(store.hasAllPermissions([]), isFalse);
      expect(store.hasAnyPermission([]), isFalse);
      expect(store.currentUserPermissions, isEmpty);
    });

    test('unloaded store returns false for all permission checks', () {
      final role = Role(
        id: 'r1',
        name: 'Admin',
        code: 'admin',
        isInstituteWide: true,
      );
      PermissionService.instance.loadRoles([role]);
      PermissionService.instance.assignRoleToUser('u1', role.id);
      PermissionService.instance.currentUserId = 'u1';

      // Explicitly set store as unloaded
      store.isLoaded = false;
      expect(store.isLoaded, isFalse);

      expect(store.hasPermission(PermissionCodes.studentView), isFalse);
      expect(store.hasAnyPermission([PermissionCodes.studentView]), isFalse);
      expect(store.hasAllPermissions([PermissionCodes.studentView]), isFalse);
    });

    test('suspended user returns false for all permission checks', () {
      final role = Role(
        id: 'r1',
        name: 'Admin',
        code: 'admin',
        isInstituteWide: true,
      );
      PermissionService.instance.loadRoles([role]);
      PermissionService.instance.grantPermissionToRole(
        role.id,
        PermissionCodes.studentView,
      );
      PermissionService.instance.assignRoleToUser('u1', role.id);
      PermissionService.instance.currentUserId = 'u1';

      expect(store.hasPermission(PermissionCodes.studentView), isTrue);

      // Suspend the user
      store.isSuspended = true;
      expect(store.isSuspended, isTrue);
      expect(store.isAuthenticated, isFalse);

      expect(store.hasPermission(PermissionCodes.studentView), isFalse);
      expect(store.hasAnyPermission([PermissionCodes.studentView]), isFalse);
      expect(store.hasAllPermissions([PermissionCodes.studentView]), isFalse);
      expect(store.currentUserPermissions, isEmpty);
    });

    test('grant and revoke overrides evaluate with revoke precedence', () {
      final teacherRole = Role(
        id: 'r_teacher',
        name: 'Teacher',
        code: 'teacher',
      );
      PermissionService.instance.loadRoles([teacherRole]);
      PermissionService.instance.loadPermissions([
        Permission(
          id: 'p_attendance',
          code: PermissionCodes.attendanceMark,
          module: 'attendance',
          description: 'Mark attendance',
        ),
      ]);
      PermissionService.instance.grantPermissionToRole(
        teacherRole.id,
        PermissionCodes.attendanceMark,
      );
      PermissionService.instance.assignRoleToUser('u_teacher', teacherRole.id);
      PermissionService.instance.setUserDepartments('u_teacher', {'dept_a'});
      PermissionService.instance.currentUserId = 'u_teacher';
      store.isLoaded = true;
      store.isSuspended = false;

      PermissionService.instance.setUserPermissionOverrides('u_teacher', [
        UserPermissionOverride(
          userId: 'u_teacher',
          permissionCode: PermissionCodes.attendanceMark,
          effect: OverrideEffect.revoke,
        ),
      ]);
      expect(
        store.hasPermission(
          PermissionCodes.attendanceMark,
          departmentId: 'dept_a',
        ),
        isFalse,
      );

      PermissionService.instance.setUserPermissionOverrides('u_teacher', [
        UserPermissionOverride(
          userId: 'u_teacher',
          permissionCode: 'test.manage',
          effect: OverrideEffect.grant,
        ),
      ]);
      expect(
        store.hasPermission('test.manage', departmentId: 'dept_a'),
        isTrue,
      );
      expect(
        store.hasPermission('test.manage', departmentId: 'dept_b'),
        isFalse,
      );
    });

    test('clear() resets store to unauthenticated and unloaded state', () {
      final role = Role(
        id: 'r1',
        name: 'Admin',
        code: 'admin',
        isInstituteWide: true,
      );
      PermissionService.instance.loadRoles([role]);
      PermissionService.instance.grantPermissionToRole(
        role.id,
        PermissionCodes.studentView,
      );
      PermissionService.instance.assignRoleToUser('u1', role.id);
      PermissionService.instance.currentUserId = 'u1';

      expect(store.hasPermission(PermissionCodes.studentView), isTrue);

      store.clear();

      expect(store.currentUserId, isNull);
      expect(store.isAuthenticated, isFalse);
      expect(store.isLoaded, isFalse);
      expect(store.hasPermission(PermissionCodes.studentView), isFalse);
      expect(store.hasAnyPermission([PermissionCodes.studentView]), isFalse);
      expect(store.hasAllPermissions([PermissionCodes.studentView]), isFalse);
    });

    test('missing RBAC rows fail closed with zero elevated grants even for super_admin/admin fallback', () async {
      final emptyStore = RBACStore(
        roleRepository: _EmptyRoleRepository(),
        userRoleRepository: _EmptyUserRoleRepository(),
        permissionRepository: _EmptyPermissionRepository(),
        userRepository: _FakeUserRepository(),
      );

      for (final fallbackRole in UserRole.values) {
        await emptyStore.loadForUser(
          'u_fallback_${fallbackRole.code}',
          fallbackRole: fallbackRole,
        );

        expect(emptyStore.isLoaded, isTrue);
        expect(emptyStore.currentUserRoles, isEmpty);
        expect(emptyStore.currentUserDepartmentIds, isEmpty);
        expect(emptyStore.currentUserPermissions, isEmpty);
        expect(PermissionService.instance.isSuperAdmin(), isFalse);
        expect(PermissionService.instance.canManageRoles(), isFalse);
        for (final code in PermissionCodes.allCodes) {
          expect(
            emptyStore.hasPermission(code),
            isFalse,
            reason: 'Fallback for ${fallbackRole.code} must not grant $code',
          );
        }
      }
    });
  });
}
