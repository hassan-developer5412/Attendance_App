import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/services/user_provisioning_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late UserProvisioningService service;
  late List<RemoteAuthProvisionRequest> remoteRequests;
  int remoteIdCounter = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.forTesting(initialOnline: true),
    );
    dbHelper = DatabaseHelper.forTesting(db);
    remoteRequests = <RemoteAuthProvisionRequest>[];
    remoteIdCounter = 0;
    service = UserProvisioningService(
      dbHelper: dbHelper,
      remoteAuthUserProvisioner: (request) async {
        remoteRequests.add(request);
        remoteIdCounter++;
        return 'auth-user-uuid-$remoteIdCounter';
      },
    );

    final adminRole = Role(
      id: 'test_admin_role',
      name: 'Test Admin',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance
      ..reset()
      ..loadRoles([adminRole])
      ..grantPermissionToRole(adminRole.id, PermissionCodes.userCreate)
      ..grantPermissionToRole(adminRole.id, PermissionCodes.userManageRoles)
      ..grantPermissionToRole(adminRole.id, PermissionCodes.teacherCreate)
      ..grantPermissionToRole(adminRole.id, PermissionCodes.studentCreate)
      ..grantPermissionToRole(adminRole.id, PermissionCodes.studentEdit)
      ..grantPermissionToRole(adminRole.id, PermissionCodes.classManage)
      ..assignRoleToUser('test_admin', adminRole.id)
      ..currentUserId = 'test_admin';
  });

  tearDown(() async {
    PermissionService.instance.reset();
    SyncService.instance.resetStatusForTesting();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  Future<String> roleId(String code) async {
    final rows = await db.query(
      'roles',
      columns: ['id'],
      where: 'code = ?',
      whereArgs: [code],
      limit: 1,
    );
    if (rows.isEmpty && code == 'parent') {
      final now = DateTime.now().toUtc().toIso8601String();
      final id = 'role-custom-parent';
      await db.insert('roles', {
        'id': id,
        'name': 'Parent',
        'code': 'parent',
        'description': 'Custom parent role for legacy link test.',
        'is_custom': 1,
        'is_institute_wide': 0,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
        'institute_id': AppConstants.defaultInstituteId,
      });
      return id;
    }
    expect(rows, isNotEmpty);
    return rows.single['id']! as String;
  }

  Future<void> createClass(String id, {String departmentId = 'dept-1'}) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('classes', {
      'id': id,
      'name': 'Grade 10',
      'section': 'A',
      'room': 'R-10',
      'class_name': 'Grade 10',
      'current_year': '1st Year',
      'department_id': departmentId,
      'academic_session_id': 'session-1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    });
  }

  test(
    'rolls back user, roles, teacher and subject mutations atomically',
    () async {
      await createClass('class-1');

      await expectLater(
        service.provision(
          UnifiedUserRequest(
            createLoginAccount: true,
            displayName: 'Nadia Ali',
            username: 'nadia',
            password: 'Welcome@123',
            roleIds: [await roleId('teacher')],
            roleCodes: const ['teacher'],
            createTeacherProfile: true,
            primaryClassId: 'class-1',
            subjectIds: const ['missing-subject'],
          ),
        ),
        throwsArgumentError,
      );

      for (final table in ['users', 'user_roles', 'teachers', 'subjects']) {
        final rows = await db.rawQuery('SELECT COUNT(*) AS count FROM $table');
        expect(rows.single['count'], 0, reason: '$table should roll back');
      }
    },
  );

  test('creates a standalone student without creating a login user', () async {
    await createClass('class-student');

    final result = await service.provision(
      UnifiedUserRequest(
        createLoginAccount: false,
        displayName: 'Bilal Hussain',
        roleIds: [await roleId('student')],
        roleCodes: const ['student'],
        createStudentRecord: true,
        primaryClassId: 'class-student',
        rollNumber: '09A-99',
        fatherName: 'Hussain Ali',
        phone: '03001234567',
        whatsapp: '923001234567',
        parentPhone: '03007654321',
        parentWhatsapp: '923007654321',
      ),
    );

    expect(result.user, isNull);
    expect(result.studentId, isNotNull);
    expect(await db.query('users'), isEmpty);
    final student = (await db.query('students')).single;
    expect(student['roll_number'], '09A-99');
    expect(student['father_name'], 'Hussain Ali');
    expect(student['department_id'], 'dept-1');
    expect(student['academic_session_id'], 'session-1');
    expect(student['current_year'], '1st Year');
    expect(student['student_phone'], '03001234567');
    expect(student['student_whatsapp'], '923001234567');
    expect(student['parent_phone'], '03007654321');
    expect(student['parent_whatsapp'], '923007654321');
  });

  test('mirrors linked student contacts to user and profile rows', () async {
    await createClass('class-linked-student');

    final result = await service.provision(
      UnifiedUserRequest(
        createLoginAccount: true,
        displayName: 'Ayesha Noor',
        username: 'ayesha',
        password: 'Welcome@123',
        roleIds: [await roleId('student')],
        roleCodes: const ['student'],
        createStudentRecord: true,
        primaryClassId: 'class-linked-student',
        rollNumber: 'ST-10',
        phone: '03001234567',
        whatsapp: '923001234567',
        parentPhone: '03007654321',
        parentWhatsapp: '923007654321',
      ),
    );

    final user = (await db.query(
      'users',
      where: 'id = ?',
      whereArgs: [result.userId],
    )).single;
    final student = (await db.query(
      'students',
      where: 'id = ?',
      whereArgs: [result.studentId],
    )).single;

    expect(user['phone'], '03001234567');
    expect(user['whatsapp'], '923001234567');
    expect(student['student_phone'], user['phone']);
    expect(student['student_whatsapp'], user['whatsapp']);
    expect(student['parent_phone'], '03007654321');
    expect(student['parent_whatsapp'], '923007654321');
  });

  test(
    'creates a teacher account without copying its password to profile',
    () async {
      await createClass('class-teacher');
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('subjects', {
        'id': 'subject-1',
        'name': 'Mathematics',
        'code': 'MATH-10',
        'teacher_name': 'Unassigned',
        'class_id': 'class-teacher',
        'department_id': 'dept-1',
        'academic_session_id': 'session-1',
        'year': '1st Year',
        'subject_type': 'THEORY',
        'contact_hours': 3,
        'teacher_id': null,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });

      final result = await service.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Nadia Ali',
          username: 'nadia',
          password: 'Welcome@123',
          roleIds: [await roleId('teacher')],
          roleCodes: const ['teacher'],
          departmentIds: const ['dept-1'],
          createTeacherProfile: true,
          primaryClassId: 'class-teacher',
          subjectIds: const ['subject-1'],
          phone: '03001234567',
          whatsapp: '923001234567',
        ),
      );

      final user = (await db.query(
        'users',
        where: 'id = ?',
        whereArgs: [result.userId],
      )).single;
      final teacher = (await db.query(
        'teachers',
        where: 'id = ?',
        whereArgs: [result.teacherId],
      )).single;
      final subject = (await db.query(
        'subjects',
        where: 'id = ?',
        whereArgs: ['subject-1'],
      )).single;

      expect(user['email'], 'nadia@institute.edu');
      expect(teacher['user_id'], user['id']);
      expect(teacher['password'], '');
      expect(user['phone'], '03001234567');
      expect(user['whatsapp'], '923001234567');
      expect(teacher['phone'], user['phone']);
      expect(teacher['whatsapp'], user['whatsapp']);
      expect(subject['teacher_id'], teacher['id']);
      expect(subject['teacher_name'], 'Nadia Ali');
      expect(
        await db.query(
          'user_departments',
          where: 'user_id = ? AND department_id = ? AND is_deleted = 0',
          whereArgs: [user['id'], 'dept-1'],
        ),
        hasLength(1),
      );
    },
  );

  test('uses the primary class department for a teacher when no departments are selected', () async {
    await createClass('class-teacher-fallback');

    final result = await service.provision(
      UnifiedUserRequest(
        createLoginAccount: false,
        displayName: 'Amina Khan',
        roleIds: [await roleId('teacher')],
        createTeacherProfile: true,
        primaryClassId: 'class-teacher-fallback',
      ),
    );

    final teacher = (await db.query(
      'teachers',
      where: 'id = ?',
      whereArgs: [result.teacherId],
    )).single;
    expect(teacher['department_id'], 'dept-1');
  });

  test(
    'custom role does not create a teacher unless explicitly requested',
    () async {
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('roles', {
        'id': 'custom-role',
        'name': 'Custom Faculty',
        'code': 'custom_faculty',
        'description': '',
        'is_custom': 1,
        'is_institute_wide': 0,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
      });

      await service.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Morgan Lee',
          username: 'morgan',
          password: 'Welcome@123',
          roleIds: const ['custom-role'],
          roleCodes: const ['custom_faculty'],
        ),
      );

      expect(await db.query('teachers'), isEmpty);
    },
  );

  test(
    'multi-role provision keeps every role and derives the legacy role',
    () async {
      final teacherRole = await roleId('teacher');
      final hodRole = await roleId('hod');

      final result = await service.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Hassan Ali',
          username: 'hassan',
          password: 'Welcome@123',
          roleIds: [teacherRole, hodRole],
          createTeacherProfile: true,
        ),
      );

      final assignments = await db.query(
        'user_roles',
        where: 'user_id = ? AND is_deleted = 0',
        whereArgs: [result.userId],
      );
      final user = (await db.query(
        'users',
        where: 'id = ?',
        whereArgs: [result.userId],
      )).single;
      expect(assignments.map((row) => row['role_id']).toSet(), {
        teacherRole,
        hodRole,
      });
      expect(user['role'], 'hod');
    },
  );

  test(
    'links an existing unlinked student to the newly-created user',
    () async {
      await db.insert('students', {
        'id': 'existing-student',
        'name': 'Linked Student',
        'roll_number': 'LINK-1',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });

      final result = await service.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Student Login',
          username: 'student.login',
          password: 'Welcome@123',
          roleIds: [await roleId('student')],
          linkExistingStudentId: 'existing-student',
        ),
      );

      final row = (await db.query(
        'students',
        where: 'id = ?',
        whereArgs: ['existing-student'],
      )).single;
      expect(row['user_id'], result.userId);
      expect(result.studentId, 'existing-student');
      expect(await db.query('students'), hasLength(1));
    },
  );

  test('creates a parent with two children in the same transaction', () async {
    for (final id in ['child-1', 'child-2']) {
      await db.insert('students', {
        'id': id,
        'name': id,
        'roll_number': id,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
    }

    final result = await service.provision(
      UnifiedUserRequest(
        createLoginAccount: true,
        displayName: 'Parent Account',
        username: 'parent.account',
        password: 'Welcome@123',
        roleIds: [await roleId('parent')],
        parentChildLinks: const [
          (studentId: 'child-1', relationship: 'Father'),
          (studentId: 'child-2', relationship: 'Guardian'),
        ],
      ),
    );

    final links = await db.query(
      'parents',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [result.userId],
    );
    expect(links, hasLength(2));
    expect(
      links.map((row) => row['student_id']),
      containsAll(['child-1', 'child-2']),
    );
  });

  test(
    'rolls back user and role inserts when existing-student linking fails',
    () async {
      await db.insert('students', {
        'id': 'existing-student',
        'name': 'Existing Student',
        'roll_number': 'LINK-2',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
      final failingService = UserProvisioningService(
        dbHelper: dbHelper,
        studentRepository: _FailingStudentRepository(dbHelper),
        remoteAuthUserProvisioner: (_) async => 'auth-rollback-student',
      );

      await expectLater(
        failingService.provision(
          UnifiedUserRequest(
            createLoginAccount: true,
            displayName: 'Rollback Student',
            username: 'rollback.student',
            password: 'Welcome@123',
            roleIds: [await roleId('student')],
            linkExistingStudentId: 'existing-student',
          ),
        ),
        throwsA(
          isA<UserProvisioningException>()
              .having((e) => e.code, 'code', 'LOCAL_PERSISTENCE_FAILED')
              .having(
                (e) => e.authUserId,
                'authUserId',
                'auth-rollback-student',
              )
              .having((e) => e.cause, 'cause', isA<StateError>()),
        ),
      );

      expect(await db.query('users'), isEmpty);
      expect(await db.query('user_roles'), isEmpty);
      expect(
        (await db.query(
          'students',
          where: 'id = ?',
          whereArgs: ['existing-student'],
        )).single['user_id'],
        isNull,
      );
    },
  );

  test('rolls back provisioning when parent-link replacement fails', () async {
    final failingService = UserProvisioningService(
      dbHelper: dbHelper,
      parentLinkRepository: _FailingParentLinkRepository(dbHelper),
      remoteAuthUserProvisioner: (_) async => 'auth-rollback-parent',
    );

    await expectLater(
      failingService.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Rollback Parent',
          username: 'rollback.parent',
          password: 'Welcome@123',
          roleIds: [await roleId('parent')],
          parentChildLinks: const [
            (studentId: 'child-rollback', relationship: 'Guardian'),
          ],
        ),
      ),
      throwsA(
        isA<UserProvisioningException>()
            .having((e) => e.code, 'code', 'LOCAL_PERSISTENCE_FAILED')
            .having((e) => e.authUserId, 'authUserId', 'auth-rollback-parent')
            .having((e) => e.cause, 'cause', isA<StateError>()),
      ),
    );

    expect(await db.query('users'), isEmpty);
    expect(await db.query('user_roles'), isEmpty);
    expect(await db.query('parents'), isEmpty);
  });

  test('legacy role updates preserve all RBAC assignments', () async {
    final userId = 'multi-role-user';
    await db.insert('users', {
      'id': userId,
      'username': 'multi-role',
      'password_hash': 'hash',
      'display_name': 'Multi Role',
      'email': 'multi@institute.edu',
      'role': 'teacher',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'sync_status': 'PENDING',
      'is_deleted': 0,
    });
    final teacherRole = await roleId('teacher');
    final hodRole = await roleId('hod');
    final now = DateTime.now().toUtc().toIso8601String();
    for (final id in [teacherRole, hodRole]) {
      await db.insert('user_roles', {
        'id': 'assignment-$id',
        'user_id': userId,
        'role_id': id,
        'institute_id': AppConstants.defaultInstituteId,
        'assigned_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
      });
    }

    await UserRepository(dbHelper: dbHelper)
        .updateLegacyRoleColumn(userId, UserRole.hod);

    final assignments = await db.query(
      'user_roles',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );
    expect(assignments.map((row) => row['role_id']).toSet(), {
      teacherRole,
      hodRole,
    });
  });

  test(
    'uses canonical auth.users UUID from Edge Function across all local tables',
    () async {
      const canonicalAuthId = '11111111-2222-3333-4444-555555555555';
      await db.insert('students', {
        'id': 'child-canonical',
        'name': 'Child Canonical',
        'roll_number': 'CAN-1',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
      final canonicalService = UserProvisioningService(
        dbHelper: dbHelper,
        remoteAuthUserProvisioner: (request) async {
          remoteRequests.add(request);
          return canonicalAuthId;
        },
      );

      final result = await canonicalService.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Canonical Parent',
          username: 'canonical.parent',
          email: 'canonical@institute.edu',
          password: 'StrongPassword@1',
          roleIds: [await roleId('parent')],
          departmentIds: const ['dept-1'],
          parentChildLinks: const [
            (studentId: 'child-canonical', relationship: 'Mother'),
          ],
        ),
      );

      expect(remoteRequests, hasLength(1));
      expect(remoteRequests.single.email, 'canonical@institute.edu');
      expect(remoteRequests.single.username, 'canonical.parent');
      expect(result.userId, canonicalAuthId);
      expect(
        (await db.query(
          'users',
          where: 'id = ?',
          whereArgs: [canonicalAuthId],
        )),
        hasLength(1),
      );
      expect(
        (await db.query(
          'user_roles',
          where: 'user_id = ? AND is_deleted = 0',
          whereArgs: [canonicalAuthId],
        )),
        hasLength(1),
      );
      expect(
        (await db.query(
          'user_departments',
          where: 'user_id = ? AND is_deleted = 0',
          whereArgs: [canonicalAuthId],
        )),
        hasLength(1),
      );
      expect(
        (await db.query(
          'parents',
          where: 'user_id = ? AND is_deleted = 0',
          whereArgs: [canonicalAuthId],
        )),
        hasLength(1),
      );
    },
  );

  test('fails fast without writing orphan SQLite rows when offline or Edge Function fails', () async {
    await db.insert('students', {
      'id': 'child-offline',
      'name': 'Child Offline',
      'roll_number': 'OFF-1',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'sync_status': 'SYNCED',
    });
    final offlineService = UserProvisioningService(
      dbHelper: dbHelper,
      remoteAuthUserProvisioner: (_) async {
        throw const UserProvisioningException(
          'Cannot create a login account while offline.',
          code: 'OFFLINE',
        );
      },
    );

    await expectLater(
      offlineService.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Offline Parent',
          username: 'offline.parent',
          password: 'Welcome@123',
          roleIds: [await roleId('parent')],
          departmentIds: const ['dept-1'],
          parentChildLinks: const [
            (studentId: 'child-offline', relationship: 'Father'),
          ],
        ),
      ),
      throwsA(
        isA<UserProvisioningException>().having(
          (e) => e.code,
          'code',
          'OFFLINE',
        ),
      ),
    );

    for (final table in [
      'users',
      'user_roles',
      'user_departments',
      'parents',
      'teachers',
    ]) {
      expect(await db.query(table), isEmpty, reason: '$table must stay empty');
    }
  });

  test('fails fast when Edge Function returns an empty auth user id', () async {
    final badResponseService = UserProvisioningService(
      dbHelper: dbHelper,
      remoteAuthUserProvisioner: (_) async => '   ',
    );

    await expectLater(
      badResponseService.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Empty ID User',
          username: 'empty.id',
          password: 'Welcome@123',
          roleIds: [await roleId('teacher')],
        ),
      ),
      throwsA(
        isA<UserProvisioningException>().having(
          (e) => e.code,
          'code',
          'INVALID_RESPONSE',
        ),
      ),
    );

    expect(await db.query('users'), isEmpty);
    expect(await db.query('user_roles'), isEmpty);
  });

  test('does not invoke Edge Function when local validation fails', () async {
    await createClass('class-prevalidate');

    await expectLater(
      service.provision(
        UnifiedUserRequest(
          createLoginAccount: true,
          displayName: 'Invalid Subject Teacher',
          username: 'invalid.subject',
          password: 'Welcome@123',
          roleIds: [await roleId('teacher')],
          createTeacherProfile: true,
          primaryClassId: 'class-prevalidate',
          subjectIds: const ['nonexistent-subject'],
        ),
      ),
      throwsArgumentError,
    );

    expect(remoteRequests, isEmpty);
  });
}

class _FailingStudentRepository extends StudentRepository {
  _FailingStudentRepository(DatabaseHelper dbHelper)
    : super(dbHelper: dbHelper);

  @override
  Future<void> linkToUser({
    required String studentId,
    required String? userId,
    DatabaseExecutor? executor,
  }) async {
    await executor!.update(
      'students',
      {'user_id': userId},
      where: 'id = ?',
      whereArgs: [studentId],
    );
    throw StateError('Injected link failure');
  }
}

class _FailingParentLinkRepository extends ParentLinkRepository {
  _FailingParentLinkRepository(DatabaseHelper dbHelper)
    : super(dbHelper: dbHelper);

  @override
  Future<List<String>> replaceLinksForParent({
    required String userId,
    required List<({String studentId, String relationship})> desired,
    required String instituteId,
    DatabaseExecutor? executor,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await executor!.insert('parents', {
      'id': 'temporary-parent-link',
      'user_id': userId,
      'student_id': desired.first.studentId,
      'relationship': desired.first.relationship,
      'institute_id': instituteId,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
    });
    throw StateError('Injected parent-link failure');
  }
}
