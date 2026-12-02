import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/features/rbac/presentation/role_management_screen.dart';

class _FakeRoleRepository implements RoleRepository {
  _FakeRoleRepository({
    required List<Role> initialRoles,
    Map<String, Set<String>>? initialGrants,
    Map<String, int>? assignedUserCounts,
  })  : _roles = List<Role>.from(initialRoles),
        _grants = {
          for (final entry in (initialGrants ?? {}).entries)
            entry.key: Set<String>.from(entry.value),
        },
        _assignedUserCounts = Map<String, int>.from(assignedUserCounts ?? {});

  final List<Role> _roles;
  final Map<String, Set<String>> _grants;
  final Map<String, int> _assignedUserCounts;
  int deleteCalls = 0;

  @override
  Future<List<Role>> getAll({bool includeDeleted = false}) async {
    return List<Role>.from(_roles);
  }

  @override
  Future<Role?> getById(String id) async {
    for (final role in _roles) {
      if (role.id == id) return role;
    }
    return null;
  }

  @override
  Future<Role?> getByCode(String code) async {
    for (final role in _roles) {
      if (role.code == code) return role;
    }
    return null;
  }

  @override
  Future<Set<String>> getPermissionCodesForRole(String roleId) async {
    return Set<String>.from(_grants[roleId] ?? const <String>{});
  }

  @override
  Future<void> deleteRole(String id) async {
    deleteCalls++;
    final role = await getById(id);
    if (role == null) {
      throw StateError('Role not found: $id');
    }
    if (!role.isCustom || role.isPredefined) {
      throw ProtectedRoleException(role);
    }
    final count = _assignedUserCounts[id] ?? 0;
    if (count > 0) {
      throw RoleInUseException(role: role, assignedUserCount: count);
    }
    _roles.removeWhere((r) => r.id == id);
    _grants.remove(id);
  }

  @override
  Future<void> grantPermission(String roleId, String permissionCode) async {
    _grants.putIfAbsent(roleId, () => <String>{}).add(permissionCode);
  }

  @override
  Future<void> revokePermission(String roleId, String permissionCode) async {
    _grants[roleId]?.remove(permissionCode);
  }

  @override
  Future<String> insert({
    required String name,
    required String code,
    String description = '',
    bool isCustom = true,
    bool isInstituteWide = false,
    String instituteId = AppConstants.defaultInstituteId,
  }) async {
    final role = Role(
      id: code,
      name: name,
      code: code,
      description: description,
      isCustom: isCustom,
      isInstituteWide: isInstituteWide,
      instituteId: instituteId,
    );
    _roles.add(role);
    return role.id;
  }

  @override
  Future<void> replaceRolePermissions(
    String roleId,
    Iterable<String> permissionCodes,
  ) async {
    _grants[roleId] = permissionCodes.toSet();
  }

  @override
  Future<void> softDelete(String id) async => deleteRole(id);

  @override
  Future<void> update(Role role) async {}
}

void main() {
  late Role adminRole;
  late Role teacherRole;
  late Role customRole;

  setUp(() {
    PermissionService.instance.reset();
    adminRole = Role(
      id: 'role_admin',
      name: 'Admin',
      code: 'admin',
      isCustom: false,
      isInstituteWide: true,
    );
    teacherRole = Role(
      id: 'role_teacher',
      name: 'Teacher',
      code: 'teacher',
      isCustom: false,
      isInstituteWide: false,
    );
    customRole = Role(
      id: 'role_custom_1',
      name: 'Event Coordinator',
      code: 'event_coordinator',
      isCustom: true,
      isInstituteWide: false,
    );

    PermissionService.instance.loadRoles([adminRole, teacherRole, customRole]);
    PermissionService.instance.assignRoleToUser('u_admin', adminRole.id);
    PermissionService.instance.currentUserId = 'u_admin';
  });

  tearDown(() {
    PermissionService.instance.reset();
  });

  Widget buildSubject(_FakeRoleRepository repo) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>(create: (_) => AuthStore()),
        ChangeNotifierProvider<RBACStore>(create: (_) => RBACStore()),
      ],
      child: MaterialApp(
        home: RoleManagementScreen(roleRepository: repo),
      ),
    );
  }

  testWidgets('only shows Delete Role button for custom roles', (tester) async {
    final repo = _FakeRoleRepository(
      initialRoles: [adminRole, teacherRole, customRole],
    );

    await tester.pumpWidget(buildSubject(repo));
    await tester.pumpAndSettle();

    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Teacher'), findsOneWidget);
    expect(find.text('Event Coordinator'), findsOneWidget);
    expect(find.byTooltip('Delete Role'), findsOneWidget);
  });

  testWidgets('cancel closes confirmation dialog without deleting role',
      (tester) async {
    final repo = _FakeRoleRepository(
      initialRoles: [adminRole, customRole],
    );

    await tester.pumpWidget(buildSubject(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete Role'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.textContaining(
        'permanently remove the role and all of its permission grants',
      ),
      findsOneWidget,
    );
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Remove Role'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(repo.deleteCalls, 0);
    expect(find.text('Event Coordinator'), findsOneWidget);
  });

  testWidgets('displays exact repository error in SnackBar when role is in use',
      (tester) async {
    final repo = _FakeRoleRepository(
      initialRoles: [adminRole, customRole],
      assignedUserCounts: {customRole.id: 2},
    );

    await tester.pumpWidget(buildSubject(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete Role'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Remove Role'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text(
        'Cannot delete role "Event Coordinator" because 2 users are still '
        'assigned to it. Please reassign these users first.',
      ),
      findsOneWidget,
    );
    expect(find.text('Event Coordinator'), findsOneWidget);
  });

  testWidgets(
      'deletes custom role, shows confirmation SnackBar, and refreshes list',
      (tester) async {
    final repo = _FakeRoleRepository(
      initialRoles: [adminRole, customRole],
      initialGrants: {
        customRole.id: {'audit.view'},
      },
    );

    await tester.pumpWidget(buildSubject(repo));
    await tester.pumpAndSettle();

    expect(find.text('Event Coordinator'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Role'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Remove Role'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Role "Event Coordinator" removed.'), findsOneWidget);
    expect(find.text('Event Coordinator'), findsNothing);
  });
}
