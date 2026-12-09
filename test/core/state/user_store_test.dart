import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/user_store.dart';

void main() {
  late DatabaseHelper dbHelper;
  late Database db;
  late UserRepository userRepo;
  late UserStore userStore;
  late RBACStore rbacStore;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    // Mirror production onCreate: add the RBAC catalogue tables
    // (roles, permissions, role_permissions, user_roles, user_departments)
    // and seed the built-in roles so UserRepository role lookups succeed
    // during createUser / updateUserRole.
    await SchemaMigrationV9.execute(db);
    dbHelper = DatabaseHelper.forTesting(db);
    userRepo = UserRepository(dbHelper: dbHelper);
    userStore = UserStore(userRepository: userRepo);
    PermissionService.instance.reset();

    // Seed an active Admin user and load RBAC grants for authenticated operations.
    const adminId = 'admin_test_id';
    final now = DateTime.now().toIso8601String();
    await db.insert('users', {
      'id': adminId,
      'username': 'admin_test',
      'email': 'admin_test@gilt.edu.pk',
      'display_name': 'Test Admin',
      'password_hash': 'hash',
      'role': 'admin',
      'is_suspended': 0,
      'is_deleted': 0,
      'sync_status': 'PENDING',
      'created_at': now,
      'updated_at': now,
    });

    // Grant the seeded built-in admin role so the user.create and
    // user.manage_roles permission guards pass for the authenticated admin.
    final adminRoleRow = await db.query(
      'roles',
      where: 'code = ? AND is_deleted = 0',
      whereArgs: ['admin'],
      limit: 1,
    );
    await db.insert('user_roles', {
      'id': 'ur_admin_test',
      'user_id': adminId,
      'role_id': adminRoleRow.first['id'],
      'institute_id': AppConstants.defaultInstituteId,
      'assigned_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    });

    rbacStore = RBACStore(
      roleRepository: RoleRepository(dbHelper: dbHelper),
      userRoleRepository: UserRoleRepository(dbHelper: dbHelper),
      permissionRepository: PermissionRepository(dbHelper: dbHelper),
      userRepository: userRepo,
    );
    await rbacStore.loadForUser(adminId);
  });

  tearDown(() async {
    // setUp may fail partway (e.g. a fixture constraint violation) before
    // rbacStore / db are assigned, so guard both against that.
    try {
      rbacStore.clear();
    } catch (_) {
      // rbacStore was never initialized in this setUp.
    }
    PermissionService.instance.reset();
    try {
      await db.close();
    } catch (_) {
      // db was never opened in this setUp.
    }
  });

  group('UserStore state operations', () {
    test('loadUsers fetches users and manages loading flags', () async {
      expect(userStore.isLoading, isFalse);
      expect(userStore.users, isEmpty);

      // Insert a user first to verify loading
      await userRepo.createUser(
        username: 'seed_user',
        displayName: 'Seed User',
        password: 'Pass123!',
        role: UserRole.admin,
      );

      await userStore.loadUsers();

      expect(userStore.isLoading, isFalse);
      expect(userStore.users.isNotEmpty, isTrue);
      expect(userStore.users.any((u) => u.username == 'seed_user'), isTrue);
    });

    test('createUser successfully adds user and updates list in state', () async {
      await userStore.loadUsers();
      final initialCount = userStore.users.length;

      final created = await userStore.createUser(
        username: 'prof_new',
        displayName: 'Professor New',
        password: 'Pass12345!',
        role: UserRole.teacher,
        employeeId: 'EMP-99',
      );

      expect(created, isNotNull);
      expect(created!.username, equals('prof_new'));
      expect(userStore.users.length, equals(initialCount + 1));
      expect(userStore.users.any((u) => u.username == 'prof_new'), isTrue);
    });

    test('updateUserRole updates user in database and state', () async {
      final created = await userStore.createUser(
        username: 'teacher_to_hod',
        displayName: 'Teacher To HOD',
        password: 'Pass12345!',
        role: UserRole.teacher,
      );

      await userStore.updateUserRole(
        created!.id,
        UserRole.hod,
      );

      final updated = userStore.users.firstWhere((u) => u.id == created.id);
      expect(updated.role, equals(UserRole.hod));
    });

    test('toggleSuspension updates user suspension state', () async {
      final created = await userStore.createUser(
        username: 'to_suspend',
        displayName: 'To Suspend',
        password: 'Pass12345!',
        role: UserRole.student,
      );

      expect(created!.isSuspended, isFalse);

      await userStore.toggleSuspension(
        created.id,
        suspend: true,
        reason: 'Misconduct',
      );

      final suspended = userStore.users.firstWhere((u) => u.id == created.id);
      expect(suspended.isSuspended, isTrue);
      expect(suspended.suspendedReason, equals('Misconduct'));
    });

    test('assignTeacher links department and class', () async {
      final teacher = await userStore.createUser(
        username: 'assigned_teacher',
        displayName: 'Assigned Teacher',
        password: 'Pass12345!',
        role: UserRole.teacher,
        employeeId: 'EMP-ASSIGN',
      );

      await userStore.assignTeacher(
        userId: teacher!.id,
        departmentId: 'dept_physics',
        classId: 'class_phys_1',
      );

      final depts = await db.query(
        'user_departments',
        where: 'user_id = ?',
        whereArgs: [teacher.id],
      );
      expect(depts.any((d) => d['department_id'] == 'dept_physics'), isTrue);
    });
  });
}
