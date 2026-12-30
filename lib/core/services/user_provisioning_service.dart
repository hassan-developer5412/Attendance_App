import 'dart:async';
import 'dart:io';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Payload sent to the Supabase `provision-user` Edge Function to create an
/// `auth.users` account before persisting local SQLite records.
class RemoteAuthProvisionRequest {
  const RemoteAuthProvisionRequest({
    required this.email,
    required this.username,
    required this.password,
    required this.displayName,
    required this.instituteId,
    this.roleIds = const [],
    this.roleCodes = const [],
    this.departmentIds = const [],
    this.isDefaultPassword = true,
  });

  final String email;
  final String username;
  final String password;
  final String displayName;
  final String instituteId;
  final List<String> roleIds;
  final List<String> roleCodes;
  final List<String> departmentIds;
  final bool isDefaultPassword;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'email': email,
    'username': username,
    'password': password,
    'display_name': displayName,
    'institute_id': instituteId,
    'role_ids': roleIds,
    'role_codes': roleCodes,
    'department_ids': departmentIds,
    'is_default_password': isDefaultPassword,
  };
}

/// Callback that provisions a Supabase Auth user via the `provision-user` Edge
/// Function and returns the canonical `auth.users.id` UUID.
typedef RemoteAuthUserProvisioner = Future<String> Function(
  RemoteAuthProvisionRequest request,
);

/// Thrown when remote or local user provisioning fails cleanly.
class UserProvisioningException implements Exception {
  const UserProvisioningException(
    this.message, {
    this.code,
    this.authUserId,
    this.cause,
  });

  /// User-facing explanation of the failure.
  final String message;

  /// Optional machine-readable error code (e.g. `OFFLINE`, `EDGE_FUNCTION_409`).
  final String? code;

  /// Set when Supabase Auth created the user before local SQLite failed.
  final String? authUserId;

  /// Original underlying exception, if any.
  final Object? cause;

  @override
  String toString() => message;
}

/// Input DTO for [UserProvisioningService.provision].
///
/// All profile-creation decisions are driven by explicit boolean flags rather
/// than by inferring intent from `UserRole.fromString(code)` (which defaults
/// unknown/custom codes to `teacher`).
class UnifiedUserRequest {
  const UnifiedUserRequest({
    required this.createLoginAccount,
    required this.displayName,
    this.email,
    this.username,
    this.password,
    this.isDefaultPassword = true,
    this.roleIds = const [],
    this.roleCodes = const [],
    this.departmentIds = const [],
    this.createTeacherProfile,
    this.linkedTeacherId,
    this.primaryClassId,
    this.subjectIds = const [],
    this.createStudentRecord = false,
    this.rollNumber,
    this.fatherName = '',
    this.phone,
    this.whatsapp,
    this.studentPhone,
    this.studentWhatsapp,
    this.parentPhone,
    this.parentWhatsapp,
    this.linkExistingStudentId,
    this.parentChildLinks = const [],
  });

  /// Whether to create a `users` login account.
  final bool createLoginAccount;

  /// Full name / display name.
  final String displayName;

  /// Email address. If blank and [createLoginAccount] is true, a synthetic
  /// `<username>@institute.edu` is generated.
  final String? email;

  /// Username for the login account.
  final String? username;

  /// Initial password.
  final String? password;

  /// Whether the account is flagged as default-password (must change on first
  /// login). Defaults to `true` when created by staff/admin.
  final bool isDefaultPassword;

  /// Role IDs assigned to the user (supports multi-role).
  final List<String> roleIds;

  /// Role codes assigned to the user (supports multi-role). Used to derive the
  /// legacy `users.role` column deterministically from the highest-priority
  /// role.
  final List<String> roleCodes;

  /// Department IDs (written to `user_departments` when login exists;
  /// `departmentIds.firstOrNull` mirrors to `teachers.department_id`).
  final List<String> departmentIds;

  /// Whether to create/link a `teachers` profile.
  final bool? createTeacherProfile;

  /// Existing teacher explicitly selected for linking, if any.
  final String? linkedTeacherId;

  /// Primary class ID for the teacher profile (optional) or student record
  /// (required when [createStudentRecord] is true).
  final String? primaryClassId;

  /// Subject IDs to assign to the created/linked teacher.
  final List<String> subjectIds;

  /// Whether to create a `students` record.
  final bool createStudentRecord;

  /// Roll number for the student record.
  final String? rollNumber;

  /// Optional father name for the student record.
  final String fatherName;
  final String? phone;
  final String? whatsapp;
  final String? studentPhone;
  final String? studentWhatsapp;
  final String? parentPhone;
  final String? parentWhatsapp;

  /// Existing unlinked student to attach to the newly-created login account.
  final String? linkExistingStudentId;

  /// Children connected to a parent login account.
  final List<({String studentId, String relationship})> parentChildLinks;

  /// Whether at least one institute-wide role is present (derived by callers).
  bool get isInstituteWide => roleCodes.any((c) => Role.isCodeInstituteWide(c));
}

/// Atomic user provisioning service.
///
/// When [UnifiedUserRequest.createLoginAccount] is `true`, this service first
/// invokes the Supabase `provision-user` Edge Function to create the canonical
/// `auth.users` row and obtain its UUID. All local SQLite writes then execute
/// inside a single `db.transaction(...)` using that exact UUID so downstream
/// `user_roles`, `user_departments`, and `parents` rows satisfy Supabase
/// foreign-key constraints. Sync pushes are scheduled only AFTER the
/// transaction commits, in parent-before-child order:
/// `users` → `user_roles` → `user_departments` → `teachers` → `students` →
/// `parents` → `subjects`. Stores are refreshed only after commit.
class UserProvisioningService {
  UserProvisioningService({
    UserRoleRepository? userRoleRepository,
    StudentRepository? studentRepository,
    ParentLinkRepository? parentLinkRepository,
    DatabaseHelper? dbHelper,
    RemoteAuthUserProvisioner? remoteAuthUserProvisioner,
  }) : _userRoleRepository = userRoleRepository ?? UserRoleRepository(),
       _studentRepository =
           studentRepository ?? StudentRepository(dbHelper: dbHelper),
       _parentLinkRepository =
           parentLinkRepository ?? ParentLinkRepository(dbHelper: dbHelper),
       _dbHelper = dbHelper ?? DatabaseHelper.instance,
       _remoteAuthUserProvisioner =
           remoteAuthUserProvisioner ?? _defaultProvisionRemoteAuthUser;

  /// Supabase Edge Function name used to create canonical `auth.users` rows.
  static const String provisionEdgeFunctionName = 'provision-user';

  /// Configured by the app composition root to refresh stores after commits.
  static Future<void> Function()? refreshStoresAfterProvisioning;

  final UserRoleRepository _userRoleRepository;
  final StudentRepository _studentRepository;
  final ParentLinkRepository _parentLinkRepository;
  final DatabaseHelper _dbHelper;
  final RemoteAuthUserProvisioner _remoteAuthUserProvisioner;

  /// Provisions a user account and/or related profiles atomically.
  Future<UnifiedUserResult> provision(UnifiedUserRequest request) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    if (request.displayName.trim().isEmpty) {
      throw ArgumentError('displayName is required.');
    }
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    if (request.createLoginAccount &&
        !PermissionService.instance.hasPermission(PermissionCodes.userCreate)) {
      throw const PermissionDeniedException(PermissionCodes.userCreate);
    }

    // ── Pre-validate local entities & permissions BEFORE remote auth call ─
    // Avoiding remote creation on invalid requests prevents orphaned
    // auth.users accounts in Supabase.
    final allRoles = <Role>[];
    if (request.roleIds.isNotEmpty) {
      for (final roleId in request.roleIds) {
        final rows = await db.query(
          'roles',
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [roleId],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw ArgumentError('Role not found: $roleId');
        }
        allRoles.add(Role.fromMap(rows.first));
      }
    } else {
      for (final roleCode in request.roleCodes) {
        final rows = await db.query(
          'roles',
          where: 'code = ? AND is_deleted = 0',
          whereArgs: [roleCode],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw ArgumentError('Role not found: $roleCode');
        }
        allRoles.add(Role.fromMap(rows.first));
      }
    }
    if (request.createLoginAccount && allRoles.isEmpty) {
      throw ArgumentError('At least one role is required for a user account.');
    }

    final resolvedRoleIds = allRoles.map((role) => role.id).toList();
    final resolvedRoleCodes = allRoles.map((role) => role.code).toList();
    final legacyRoleCode = _deriveLegacyRoleCode(allRoles, request.roleCodes);
    final createTeacherProfile =
        request.createTeacherProfile ??
        resolvedRoleCodes.contains(UserRole.teacher.code);
    String? resolvedPhone = request.phone;
    String? resolvedWhatsapp = request.whatsapp;
    String? resolvedParentPhone = request.parentPhone;
    String? resolvedParentWhatsapp = request.parentWhatsapp;

    String? teacherClassDepartmentId;
    if (createTeacherProfile && request.primaryClassId != null) {
      final classRows = await db.query(
        'classes',
        columns: ['department_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [request.primaryClassId],
        limit: 1,
      );
      if (classRows.isEmpty) {
        throw ArgumentError('Class not found: ${request.primaryClassId}');
      }
      teacherClassDepartmentId = classRows.single['department_id'] as String?;
      if (request.departmentIds.isNotEmpty &&
          teacherClassDepartmentId != null &&
          request.departmentIds.first != teacherClassDepartmentId) {
        throw ArgumentError(
          'The teacher department must match the selected class.',
        );
      }
    }
    final resolvedTeacherDepartmentId = request.departmentIds.isNotEmpty
        ? request.departmentIds.first
        : teacherClassDepartmentId;
    if (createTeacherProfile &&
        !PermissionService.instance.hasPermission(
          PermissionCodes.teacherCreate,
          departmentId: resolvedTeacherDepartmentId,
        )) {
      throw PermissionDeniedException(
        PermissionCodes.teacherCreate,
        departmentId: resolvedTeacherDepartmentId,
      );
    }

    if (createTeacherProfile && request.linkedTeacherId != null) {
      final existingTeacher = await db.query(
        'teachers',
        columns: ['id', 'phone', 'whatsapp'],
        where: 'id = ? AND user_id IS NULL AND is_deleted = 0',
        whereArgs: [request.linkedTeacherId],
        limit: 1,
      );
      if (existingTeacher.isEmpty) {
        throw ArgumentError(
          'Teacher cannot be linked: ${request.linkedTeacherId}',
        );
      }
      resolvedPhone ??= existingTeacher.single['phone'] as String?;
      resolvedWhatsapp ??= existingTeacher.single['whatsapp'] as String?;
    }

    if (!request.createStudentRecord && request.linkExistingStudentId != null) {
      final existingStudent = await db.query(
        'students',
        columns: [
          'student_phone',
          'student_whatsapp',
          'parent_phone',
          'parent_whatsapp',
        ],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [request.linkExistingStudentId],
        limit: 1,
      );
      if (existingStudent.isEmpty) {
        throw ArgumentError(
          'Student cannot be linked: ${request.linkExistingStudentId}',
        );
      }
      resolvedPhone ??= existingStudent.single['student_phone'] as String?;
      resolvedWhatsapp ??=
          existingStudent.single['student_whatsapp'] as String?;
      resolvedParentPhone ??= existingStudent.single['parent_phone'] as String?;
      resolvedParentWhatsapp ??=
          existingStudent.single['parent_whatsapp'] as String?;
    }

    if (createTeacherProfile) {
      for (final subjectId in request.subjectIds.toSet()) {
        final rows = await db.query(
          'subjects',
          columns: ['id', 'department_id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [subjectId],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw ArgumentError('Subject not found: $subjectId');
        }
        final subjectDepartmentId = rows.single['department_id'] as String?;
        if (!PermissionService.instance.hasPermission(
          PermissionCodes.classManage,
          departmentId: subjectDepartmentId,
        )) {
          throw PermissionDeniedException(
            PermissionCodes.classManage,
            departmentId: subjectDepartmentId,
          );
        }
      }
    }

    if (request.createStudentRecord) {
      final classId = request.primaryClassId;
      if (classId == null || classId.isEmpty) {
        throw ArgumentError(
          'primaryClassId is required when creating a student record.',
        );
      }
      final rollNumber = request.rollNumber?.trim();
      if (rollNumber == null || rollNumber.isEmpty) {
        throw ArgumentError(
          'rollNumber is required when creating a student record.',
        );
      }
      final clsRows = await db.query(
        'classes',
        columns: ['id', 'department_id'],
        where: 'id = ?',
        whereArgs: [classId],
        limit: 1,
      );
      if (clsRows.isEmpty) {
        throw ArgumentError('Class not found: $classId');
      }
      final departmentId = clsRows.first['department_id'] as String?;
      if (!PermissionService.instance.hasPermission(
        PermissionCodes.studentCreate,
        departmentId: departmentId,
      )) {
        throw PermissionDeniedException(
          PermissionCodes.studentCreate,
          departmentId: departmentId,
        );
      }
    }

    // ── Remote step: create canonical auth.users row via Edge Function ───
    String? createdUserId;
    String? resolvedUsername;
    String? resolvedEmail;
    String? passwordHash;
    if (request.createLoginAccount) {
      resolvedUsername = _resolveUsername(request);
      final password = request.password ?? 'Welcome@123';
      if (password.trim().isEmpty) {
        throw ArgumentError('password is required for a user account.');
      }
      resolvedEmail =
          (request.email != null && request.email!.trim().isNotEmpty)
          ? request.email!.trim()
          : '${resolvedUsername.toLowerCase()}@institute.edu';
      passwordHash = BCrypt.hashpw(password, BCrypt.gensalt());

      // Fails fast when offline or when the Edge Function rejects the request;
      // never falls back to a synthetic local UUID that violates auth.users FKs.
      final authUserId = (await _remoteAuthUserProvisioner(
        RemoteAuthProvisionRequest(
          email: resolvedEmail,
          username: resolvedUsername,
          password: password,
          displayName: request.displayName.trim(),
          instituteId: AppConstants.defaultInstituteId,
          roleIds: List<String>.from(resolvedRoleIds),
          roleCodes: List<String>.from(resolvedRoleCodes),
          departmentIds: List<String>.from(request.departmentIds),
          isDefaultPassword: request.isDefaultPassword,
        ),
      )).trim();
      if (authUserId.isEmpty) {
        throw const UserProvisioningException(
          'Server did not return a valid Supabase Auth user ID.',
          code: 'INVALID_RESPONSE',
        );
      }
      createdUserId = authUserId;
    }

    final List<String> createdRoleIds = <String>[];
    final List<String> createdDeptIds = <String>[];
    final List<String> scopedDepartmentIds = <String>[];
    String? createdTeacherId;
    String? createdStudentId;
    final List<String> parentLinkIds = <String>[];
    final updatedSubjectIds = <String>[];

    try {
      await db.transaction((txn) async {
        // ── Step 1: Insert `users` row (if login account requested) ───────
        if (request.createLoginAccount && createdUserId != null) {
          await txn.insert('users', {
            'id': createdUserId,
            'username': resolvedUsername!.trim(),
            'roll_no': request.rollNumber?.trim().isNotEmpty == true
                ? request.rollNumber!.trim()
                : null,
            'employee_id': null,
            'password_hash': passwordHash!,
            'display_name': request.displayName.trim(),
            'email': resolvedEmail!,
            'role': legacyRoleCode,
            'created_at': now,
            'updated_at': now,
            'sync_status': 'PENDING',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
            'is_synced': 0,
            'is_default_password': request.isDefaultPassword ? 1 : 0,
            'is_suspended': 0,
            'failed_login_attempts': 0,
            'phone': resolvedPhone,
            'whatsapp': resolvedWhatsapp,
          });
        }

        // ── Step 2: Upsert/activate each selected `user_roles` row ────────
        if (request.createLoginAccount && createdUserId != null) {
          final userId = createdUserId;
          for (final roleId in resolvedRoleIds) {
            final assignmentId = await _userRoleRepository.assignRoleToUser(
              userId: userId,
              roleId: roleId,
              instituteId: AppConstants.defaultInstituteId,
              executor: txn,
            );
            createdRoleIds.add(assignmentId);
          }
        }

        // ── Step 3: Upsert/activate `user_departments` rows ───────────────
        final hasDepartmentScopedRole = allRoles.any(
          (role) =>
              !role.isInstituteWide && !Role.isCodeInstituteWide(role.code),
        );
        if (request.createLoginAccount &&
            createdUserId != null &&
            request.departmentIds.isNotEmpty &&
            hasDepartmentScopedRole) {
          final userId = createdUserId;
          await _userRoleRepository.setUserDepartments(
            userId: userId,
            departmentIds: request.departmentIds,
            executor: txn,
          );
          createdDeptIds.add(userId);
          scopedDepartmentIds.addAll(request.departmentIds);
        }

        // ── Step 4: Link or create `teachers` profile ─────────────────────
        if (createTeacherProfile) {
          if (request.linkedTeacherId != null) {
            final existingTeacher = await txn.query(
              'teachers',
              where: 'id = ? AND user_id IS NULL AND is_deleted = 0',
              whereArgs: [request.linkedTeacherId],
              limit: 1,
            );
            if (existingTeacher.isEmpty) {
              throw ArgumentError(
                'Teacher cannot be linked: ${request.linkedTeacherId}',
              );
            }
            final teacherRow = existingTeacher.first;
            final teacherRowId = request.linkedTeacherId!;
            await txn.update(
              'teachers',
              {
                'user_id': createdUserId,
                if (createdUserId != null) 'password': '',
                'department_id':
                    resolvedTeacherDepartmentId ?? teacherRow['department_id'],
                'class_id': request.primaryClassId ?? teacherRow['class_id'],
                'phone': resolvedPhone,
                'whatsapp': resolvedWhatsapp,
                'updated_at': now,
                'sync_status': 'PENDING',
              },
              where: 'id = ?',
              whereArgs: [teacherRowId],
            );
            createdTeacherId = teacherRowId;
          } else {
            final teacherId = UuidUtils.generate();
            await txn.insert('teachers', {
              'id': teacherId,
              'user_id': createdUserId,
              'name': request.displayName.trim(),
              'subject': 'General',
              'email':
                  (request.email != null && request.email!.trim().isNotEmpty)
                  ? request.email!.trim()
                  : '',
              'username': resolvedUsername ?? _resolveUsername(request),
              'password': '',
              'class_id': request.primaryClassId,
              'department_id': resolvedTeacherDepartmentId,
              'is_active': 1,
              'employee_code': 'FAC-${teacherId.substring(0, 8)}',
              'designation': 'Instructor',
              'phone': resolvedPhone,
              'whatsapp': resolvedWhatsapp,
              'created_at': now,
              'updated_at': now,
              'sync_status': 'PENDING',
              'is_deleted': 0,
            });
            createdTeacherId = teacherId;
          }
        }

        // ── Step 5: Assign subjects to the teacher (diff-based) ───────────
        if (createTeacherProfile && createdTeacherId != null) {
          final teacherName = request.displayName.trim();
          for (final subjectId in request.subjectIds.toSet()) {
            await txn.update(
              'subjects',
              {
                'teacher_id': createdTeacherId,
                'teacher_name': teacherName,
                'updated_at': now,
                'sync_status': 'PENDING',
              },
              where: 'id = ?',
              whereArgs: [subjectId],
            );
            updatedSubjectIds.add(subjectId);
          }
        }

        // ── Step 6: Insert `students` record ──────────────────────────────
        if (request.createStudentRecord) {
          final classId = request.primaryClassId!;
          final rollNumber = request.rollNumber!.trim();
          final clsRows = await txn.query(
            'classes',
            columns: [
              'id',
              'department_id',
              'academic_session_id',
              'current_year',
            ],
            where: 'id = ?',
            whereArgs: [classId],
            limit: 1,
          );
          if (clsRows.isEmpty) {
            throw ArgumentError('Class not found: $classId');
          }
          final cls = clsRows.first;
          final departmentId = cls['department_id'] as String?;

          createdStudentId = UuidUtils.generate();
          await txn.insert('students', {
            'id': createdStudentId,
            'name': request.displayName.trim(),
            'roll_number': rollNumber,
            'roll_no': rollNumber,
            'full_name': request.displayName.trim(),
            'class_id': classId,
            'department_id': departmentId,
            'academic_session_id': cls['academic_session_id'],
            'current_year': (cls['current_year'] as String?)?.isNotEmpty == true
                ? cls['current_year']
                : AcademicYears.defaultValue,
            'registration_no': 'REG-$rollNumber',
            'father_name': request.fatherName.trim(),
            'student_phone': request.studentPhone ?? resolvedPhone,
            'student_whatsapp': request.studentWhatsapp ?? resolvedWhatsapp,
            'parent_phone': resolvedParentPhone,
            'parent_whatsapp': resolvedParentWhatsapp,
            'status': 'ACTIVE',
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
            'sync_status': 'PENDING',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
            'is_synced': 0,
            'user_id': createdUserId,
          });
        }

        if (!request.createStudentRecord &&
            request.linkExistingStudentId != null &&
            request.createLoginAccount &&
            createdUserId != null) {
          await txn.update(
            'students',
            {
              'student_phone': resolvedPhone,
              'student_whatsapp': resolvedWhatsapp,
              'parent_phone': resolvedParentPhone,
              'parent_whatsapp': resolvedParentWhatsapp,
              'updated_at': now,
              'sync_status': 'PENDING',
            },
            where: 'id = ?',
            whereArgs: [request.linkExistingStudentId],
          );
          await _studentRepository.linkToUser(
            studentId: request.linkExistingStudentId!,
            userId: createdUserId,
            executor: txn,
          );
          createdStudentId = request.linkExistingStudentId;
        }

        final hasParentRole = resolvedRoleCodes.contains('parent');
        if (request.createLoginAccount &&
            createdUserId != null &&
            (hasParentRole || request.parentChildLinks.isNotEmpty)) {
          parentLinkIds.addAll(
            await _parentLinkRepository.replaceLinksForParent(
              userId: createdUserId,
              desired: request.parentChildLinks,
              instituteId: AppConstants.defaultInstituteId,
              executor: txn,
            ),
          );
        }
      });
    } catch (e, s) {
      if (createdUserId != null) {
        // Log safely without credentials so ops/support can reconcile the
        // remote auth.users row if local SQLite persistence rolled back.
        debugPrint(
          '[UserProvisioningService] Local SQLite transaction failed after '
          'Supabase Auth user creation (auth_user_id=$createdUserId): $e',
        );
        debugPrintStack(stackTrace: s);
        throw UserProvisioningException(
          'The login account was created in Supabase Auth (id: $createdUserId), '
          'but saving local records failed. Please retry or sync to reconcile.',
          code: 'LOCAL_PERSISTENCE_FAILED',
          authUserId: createdUserId,
          cause: e,
        );
      }
      rethrow;
    }

    // ── Post-commit: sync scheduling (parent-before-child order) ──────────
    // Never fire schedulePush inside an uncommitted transaction.
    final userId = createdUserId;
    if (userId != null) {
      SyncService.instance.schedulePush(
        'users',
        idColumn: 'id',
        idValue: userId,
      );
      if (createdRoleIds.isNotEmpty) {
        SyncService.instance.schedulePush(
          'user_roles',
          idColumn: 'user_id',
          idValue: userId,
        );
      }
      if (createdDeptIds.isNotEmpty) {
        SyncService.instance.schedulePush(
          'user_departments',
          idColumn: 'user_id',
          idValue: userId,
        );
      }
      PermissionService.instance.setUserRoles(userId, resolvedRoleIds);
      PermissionService.instance.setUserDepartments(
        userId,
        scopedDepartmentIds,
      );
    }
    if (createdTeacherId != null) {
      SyncService.instance.schedulePush(
        'teachers',
        idColumn: 'id',
        idValue: createdTeacherId,
      );
    }
    if (createdStudentId != null) {
      SyncService.instance.schedulePush(
        'students',
        idColumn: 'id',
        idValue: createdStudentId,
      );
    }
    for (final id in parentLinkIds) {
      SyncService.instance.schedulePush('parents', idColumn: 'id', idValue: id);
    }
    for (final subjectId in updatedSubjectIds) {
      SyncService.instance.schedulePush(
        'subjects',
        idColumn: 'id',
        idValue: subjectId,
      );
    }
    await refreshStoresAfterProvisioning?.call();

    return UnifiedUserResult(
      userId: createdUserId ?? '',
      user: createdUserId != null
          ? User(
              id: createdUserId,
              username: _resolveUsername(request),
              displayName: request.displayName,
              email: (request.email != null && request.email!.trim().isNotEmpty)
                  ? request.email!.trim()
                  : '${_resolveUsername(request).toLowerCase()}@institute.edu',
              role: UserRole.fromString(legacyRoleCode),
              isDefaultPassword: request.isDefaultPassword,
            )
          : null,
      teacherId: createdTeacherId,
      studentId: createdStudentId,
      roleIds: List<String>.from(resolvedRoleIds),
      departmentIds: List<String>.from(request.departmentIds),
    );
  }

  // -----------------------------------------------------------------------
  // Private helpers
  // -----------------------------------------------------------------------

  static Future<String> _defaultProvisionRemoteAuthUser(
    RemoteAuthProvisionRequest request,
  ) async {
    if (!SupabaseConfig.isReady) {
      throw const UserProvisioningException(
        'Cannot create a login account while offline. '
        'Connect to Supabase and try again.',
        code: 'OFFLINE',
      );
    }

    final client = Supabase.instance.client;
    if (client.auth.currentSession == null || client.auth.currentUser == null) {
      throw const UserProvisioningException(
        'You must be signed in online to create a login account.',
        code: 'UNAUTHENTICATED',
      );
    }

    try {
      final response = await client.functions.invoke(
        provisionEdgeFunctionName,
        body: request.toJson(),
      );
      if (response.status < 200 || response.status >= 300) {
        final message = _extractEdgeFunctionErrorMessage(
          response.data,
          fallback:
              'Server rejected account creation (HTTP ${response.status}).',
        );
        throw UserProvisioningException(
          message,
          code: 'EDGE_FUNCTION_${response.status}',
        );
      }

      final authUserId = _extractAuthUserId(response.data);
      if (authUserId == null || authUserId.isEmpty) {
        throw const UserProvisioningException(
          'Server did not return a valid Supabase Auth user ID.',
          code: 'INVALID_RESPONSE',
        );
      }
      return authUserId;
    } on UserProvisioningException {
      rethrow;
    } on FunctionException catch (e) {
      final message = _extractEdgeFunctionErrorMessage(
        e.details,
        fallback: e.reasonPhrase ?? 'Failed to provision login account.',
      );
      throw UserProvisioningException(
        message,
        code: 'EDGE_FUNCTION_${e.status}',
        cause: e,
      );
    } on SocketException catch (e) {
      throw UserProvisioningException(
        'Unable to reach the server to create the login account. '
        'Check your internet connection and try again.',
        code: 'NETWORK_ERROR',
        cause: e,
      );
    } on TimeoutException catch (e) {
      throw UserProvisioningException(
        'The server timed out while creating the login account. '
        'Please try again when connectivity improves.',
        code: 'TIMEOUT',
        cause: e,
      );
    } catch (e) {
      throw UserProvisioningException(
        'Failed to create Supabase Auth login account: $e',
        code: 'PROVISION_FAILED',
        cause: e,
      );
    }
  }

  static String? _extractAuthUserId(Object? data) {
    if (data is Map) {
      final direct = data['user_id'] ?? data['id'];
      if (direct is String && direct.trim().isNotEmpty) {
        return direct.trim();
      }
      final nestedUser = data['user'];
      if (nestedUser is Map) {
        final nestedId = nestedUser['id'];
        if (nestedId is String && nestedId.trim().isNotEmpty) {
          return nestedId.trim();
        }
      }
    }
    return null;
  }

  static String _extractEdgeFunctionErrorMessage(
    Object? details, {
    required String fallback,
  }) {
    if (details is Map) {
      final candidate = details['error'] ?? details['message'];
      if (candidate is String && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    } else if (details is String && details.trim().isNotEmpty) {
      return details.trim();
    }
    return fallback;
  }

  String _resolveUsername(UnifiedUserRequest request) {
    return (request.username != null && request.username!.trim().isNotEmpty)
        ? request.username!.trim()
        : request.displayName.trim().toLowerCase().replaceAll(
            RegExp(r'\s+'),
            '.',
          );
  }

  /// Derives the legacy `users.role` column from the highest-priority role
  /// code. Priority order places institute-wide roles first, then predefined
  /// roles, then custom roles; falls back to `teacher`.
  String _deriveLegacyRoleCode(
    List<Role> roles,
    List<String> requestedRoleCodes,
  ) {
    final codes = roles.isNotEmpty
        ? roles.map((role) => role.code).toList()
        : requestedRoleCodes;
    if (codes.isEmpty) return UserRole.teacher.code;

    final ordered = <String>[
      UserRole.superAdmin.code,
      UserRole.admin.code,
      UserRole.hod.code,
      UserRole.teacher.code,
      UserRole.student.code,
    ];
    for (final priority in ordered) {
      if (codes.contains(priority)) return priority;
    }
    final customCodes = List<String>.from(codes)..sort();
    return customCodes.first;
  }
}

/// Result of [UserProvisioningService.provision].
class UnifiedUserResult {
  const UnifiedUserResult({
    required this.userId,
    this.user,
    this.teacherId,
    this.teacher,
    this.studentId,
    this.student,
    this.roleIds = const [],
    this.departmentIds = const [],
  });

  final String userId;
  final User? user;
  final String? teacherId;
  final Teacher? teacher;
  final String? studentId;
  final Student? student;
  final List<String> roleIds;
  final List<String> departmentIds;
}
