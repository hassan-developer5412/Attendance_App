import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
import 'package:attendance_app/core/models/attendance_session.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/models/sync_queue_item.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/models/user_permission_override.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Lifecycle state of the sync engine.
///
/// Distinct from `SyncStatus` in `app_constants.dart`, which describes the
/// lifecycle of a single queue row (`pending` / `synced` / `quarantined`).
enum SyncState {
  /// No cycle running and nothing outstanding.
  idle,

  /// A push/pull cycle is in progress.
  syncing,

  /// Supabase is not configured, not initialized, or no internet connection
  /// is available (offline-only mode).
  offline,

  /// The last cycle failed; see [SyncService.lastError].
  error,
}

typedef _SyncRowConverter = FutureOr<Map<String, dynamic>> Function(
  Map<String, dynamic> row,
);

/// Server-driven delta-pull cursor for a single `(institute_id, table_name)`.
///
/// Always stores the exact server-assigned `updated_at` string and matching
/// tie-breaker key (`id`, or `:`-joined composite PK) from the last row
/// committed to SQLite — never the local device clock.
class SyncCursor {
  const SyncCursor({this.lastServerUpdatedAt, this.lastId});

  final String? lastServerUpdatedAt;
  final String? lastId;

  bool get isEmpty =>
      lastServerUpdatedAt == null || lastServerUpdatedAt!.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncCursor &&
          other.lastServerUpdatedAt == lastServerUpdatedAt &&
          other.lastId == lastId;

  @override
  int get hashCode => Object.hash(lastServerUpdatedAt, lastId);

  @override
  String toString() =>
      'SyncCursor(lastServerUpdatedAt: $lastServerUpdatedAt, lastId: $lastId)';
}

/// Fetches a single deterministic page of remote rows for [table].
///
/// When [hasUpdatedAt] is `true` and [cursor] is non-empty, returns only rows
/// strictly after `(cursor.lastServerUpdatedAt, cursor.lastId)`, ordered by
/// `updated_at ASC, <orderColumns> ASC`, sliced to `[offset, offset + pageSize - 1]`.
typedef SyncPageFetcher = Future<List<Map<String, dynamic>>> Function({
  required String table,
  required bool hasUpdatedAt,
  required SyncCursor? cursor,
  required int offset,
  required int pageSize,
  required List<String> orderColumns,
});

/// Pushes local SQLite writes to Supabase and pulls remote changes down.
/// Supabase is the source of truth; SQLite is the offline cache.
/// Every call here is best-effort and must never break the offline app.
class SyncService with ChangeNotifier {
  SyncService._();

  static final SyncService instance = SyncService._();

  /// Cadence of the background queue flush.
  static const Duration flushInterval = Duration(seconds: 60);

  /// Max rows scanned per table per flush cycle when topping up the queue.
  static const int _scanBatchPerTable = 100;

  /// Max queue items pushed per flush cycle.
  static const int _drainBatch = 100;

  /// Upper bound when checking the queue for duplicate entities.
  static const int _queueLookupsLimit = 1000;

  final SyncQueueRepository _queue = SyncQueueRepository();
  ConnectivityService _connectivity = ConnectivityService.instance;
  bool _connectivityListening = false;
  bool _started = false;
  bool _wasOnline =
      SupabaseConfig.isReady && ConnectivityService.instance.isOnline;
  bool _bypassEnabledForTesting = false;
  Future<void> Function()? _onReconnectForTesting;
  Timer? _timer;
  bool _flushing = false;

  /// Lifecycle state of the sync engine, exposed reactively so the UI can
  /// render a live badge without polling the database.
  SyncState _state =
      (SupabaseConfig.isReady && ConnectivityService.instance.isOnline)
      ? SyncState.idle
      : SyncState.offline;

  /// Queue rows awaiting push (PENDING, including items in backoff).
  int _pendingCount = 0;

  /// Permanently failed (quarantined) queue rows.
  int _failedCount = 0;

  /// Most recent server `updated_at` timestamp observed across committed
  /// per-table cursors (exposed for [SyncStatusPill]). Never set from
  /// `DateTime.now()`.
  DateTime? _lastSyncedAt;

  /// Number of rows requested per page during paginated delta pulls.
  /// Kept below PostgREST's default 1,000-row cap so large tables never
  /// silently truncate.
  static const int pullPageSize = 500;

  /// In-memory cache of `sync_cursors` rows for the active
  /// `(_cursorCacheInstituteId, _cursorCacheUserId)` scope.
  final Map<String, SyncCursor> _cursorCache = <String, SyncCursor>{};

  /// Institute scope currently loaded into [_cursorCache].
  String? _cursorCacheInstituteId;

  /// Authenticated user id currently associated with [_cursorCache].
  String? _cursorCacheUserId;

  /// Weak reference to the [Database] backing [_cursorCache].
  WeakReference<Database>? _cursorCacheDb;

  /// Whether [_cursorCache] has been hydrated from SQLite for the active scope.
  bool _cursorCacheLoaded = false;

  /// Tables confirmed to have a server-maintained `updated_at` column
  /// (mirrors Supabase schema + `20261230000000_server_updated_at_cursors.sql`).
  ///
  /// All 27 pulled tables are included — including the 5 previously excluded
  /// tables (`institutes`, `profiles`, `role_permissions`,
  /// `scheduled_test_topics`, `user_departments`).
  static const Set<String> _tablesWithUpdatedAt = <String>{
    'institutes',
    'profiles',
    'role_permissions',
    'scheduled_test_topics',
    'user_departments',
    'academic_sessions',
    'roles',
    'permissions',
    'departments',
    'users',
    'user_roles',
    'user_permission_overrides',
    'classes',
    'teachers',
    'students',
    'parents',
    'subjects',
    'attendance_sessions',
    'attendance_records',
    'leave_requests',
    'lab_inventory',
    'notices',
    'timetable_slots',
    'subject_chapters',
    'subject_topics',
    'scheduled_tests',
    'test_results',
    'student_test_topic_assessments',
  };

  /// Deterministic tie-breaker columns for Supabase tables that have a
  /// composite primary key and no `id` column. All other tables tie-break on
  /// `id`.
  static const Map<String, List<String>> _pullTieBreakerColumns =
      <String, List<String>>{
        'role_permissions': <String>['role_id', 'permission_id'],
        'user_roles': <String>['user_id', 'role_id'],
        'user_departments': <String>['user_id', 'department_id'],
        'user_permission_overrides': <String>['user_id', 'permission_code'],
      };

  static List<String> _orderColumnsFor(String table) =>
      _pullTieBreakerColumns[table] ?? const <String>['id'];

  /// Error captured during the last failed sync cycle, if any.
  Object? _lastError;

  /// Coalesces concurrent count-refresh passes.
  bool _countsRefreshing = false;

  /// Depth counter for batching status notifications within a sync cycle.
  int _notifyBatchDepth = 0;

  /// Whether any reactive status field changed while batching notifications.
  bool _notifyPending = false;

  /// Cached column name sets per SQLite table to avoid running
  /// `PRAGMA table_info($table)` on every row.
  final Map<String, Set<String>> _localColumnCache = <String, Set<String>>{};

  /// Weak reference to the [Database] instance associated with
  /// [_localColumnCache] so switching/reopening DBs invalidates stale schemas.
  WeakReference<Database>? _localColumnCacheDb;

  /// In-flight pull cycle, if any. Concurrent callers of [pullAll] await the
  /// same cycle instead of firing duplicate HTTP requests (single-flight).
  Future<Set<String>>? _inFlightPull;

  /// In-flight auth-bootstrap pull cycle, if any.
  Future<void>? _inFlightBootstrap;

  /// Master gate: never touch `Supabase.instance` (it asserts) unless the
  /// app configured credentials AND `Supabase.initialize()` succeeded.
  bool get _enabled => SupabaseConfig.isReady;

  /// Public read-only view of whether Supabase is configured and initialized.
  bool get isEnabled => _enabled;

  /// `true` when Supabase is ready AND the device has verified internet
  /// connectivity (combining `connectivity_plus` and a debounced Supabase
  /// reachability probe).
  bool get isOnline =>
      (_enabled || _bypassEnabledForTesting) && _connectivity.isOnline;

  /// Whether the periodic background pull timer is currently active.
  bool get isTimerActive => _timer != null;

  /// Pushes are only allowed when an authenticated Supabase session exists so
  /// every cloud request carries the signed-in user's JWT (auth.uid()).
  /// We never push anonymously under the anon key.
  bool get _authenticated =>
      _enabled && Supabase.instance.client.auth.currentUser != null;

  /// Public read-only view of whether an authenticated Supabase session exists.
  bool get isAuthenticated => _authenticated;

  /// Current engine lifecycle state: `idle`, `syncing`, `offline`, `error`.
  SyncState get syncState => _state;

  /// Convenience: `true` while a push/pull cycle is running.
  bool get isSyncing => _state == SyncState.syncing;

  /// Number of queue items awaiting push (PENDING).
  int get pendingCount => _pendingCount;

  /// Number of permanently failed (quarantined) queue items.
  int get failedCount => _failedCount;

  /// Timestamp of the most recent successful pull cycle.
  DateTime? get lastSyncedAt => _lastSyncedAt;

  /// Error captured during the last failed sync cycle, if any.
  Object? get lastError => _lastError;

  /// Cached tenant context for the current flush cycle; reset each cycle so a
  /// profile change is picked up on the next drain.
  _TenantContext? _cachedTenantContext;

  /// Callback fired after [pullAll] actually inserts, updates, or deletes at
  /// least one row in SQLite. Receives the set of table names that changed so
  /// stores can selectively reload only the affected datasets.
  Future<void> Function(Set<String> changedTables)? onPullCompleted;

  /// Local primary-key column used to compare-and-set a row as synced.
  static const Map<String, String> _idColumns = <String, String>{
    'departments': 'id',
    'academic_sessions': 'id',
    'roles': 'id',
    'permissions': 'id',
    'users': 'id',
    'classes': 'id',
    'teachers': 'id',
    'students': 'id',
    'parents': 'id',
    'subjects': 'id',
    'attendance_sessions': 'id',
    'attendance_records': 'id',
    'leave_requests': 'id',
    'lab_inventory': 'id',
    'notices': 'id',
    'timetable_slots': 'id',
    'subject_chapters': 'id',
    'subject_topics': 'id',
    'scheduled_tests': 'id',
    'scheduled_test_topics': 'id',
    'test_results': 'id',
    'student_test_topic_assessments': 'id',
  };

  static const Map<String, List<String>> _compositeKeyColumns =
      <String, List<String>>{
        'role_permissions': <String>['role_id', 'permission_id'],
        'user_roles': <String>['user_id', 'role_id'],
        'user_departments': <String>['user_id', 'department_id'],
        'user_permission_overrides': <String>['user_id', 'permission_code'],
        'parents': <String>['user_id', 'student_id'],
      };

  static const Map<String, String> _upsertConflictColumns = <String, String>{
    'role_permissions': 'role_id,permission_id',
    'user_roles': 'user_id,role_id',
    'user_departments': 'user_id,department_id',
    'user_permission_overrides': 'user_id,permission_code',
    'parents': 'user_id,student_id',
  };

  /// Row → Supabase payload converters. Keys double as the list of tables
  /// scanned for unsynced rows (keep in sync with SchemaMigrationV5).
  static final Map<String, _SyncRowConverter> _converters =
      <String, _SyncRowConverter>{
        'departments': (row) => Department.fromMap(row).toSupabaseJson(),
        'academic_sessions': (row) =>
            AcademicSession.fromMap(row).toSupabaseJson(),
        'roles': _rolePayload,
        'permissions': _permissionPayload,
        'role_permissions': _rolePermissionPayload,
        'users': _userPayload,
        'user_roles': _userRolePayload,
        'user_departments': _userDepartmentPayload,
        'user_permission_overrides': (row) =>
            UserPermissionOverride.fromMap(row).toSupabaseJson(),
        'classes': _classPayload,
        'teachers': _teacherPayload,
        'students': _studentPayload,
        'parents': _parentPayload,
        'subjects': (row) => Subject.fromMap(row).toSupabaseJson(),
        'attendance_sessions': (row) =>
            AttendanceSession.fromMap(row).toSupabaseJson(),
        'attendance_records': (row) =>
            AttendanceRecord.fromMap(row).toSupabaseJson(),
        'leave_requests': (row) => LeaveRequest.fromMap(row).toSupabaseJson(),
        'lab_inventory': (row) => LabInventory.fromMap(row).toSupabaseJson(),
        'notices': (row) => Notice.fromMap(row).toSupabaseJson(),
        'timetable_slots': (row) => TimetableSlot.fromMap(row).toSupabaseJson(),
        'subject_chapters': (row) =>
            SubjectChapter.fromMap(row).toSupabaseJson(),
        'subject_topics': (row) => SubjectTopic.fromMap(row).toSupabaseJson(),
        'scheduled_tests': (row) => ScheduledTest.fromMap(row).toSupabaseJson(),
        'scheduled_test_topics': (row) => {
          'id': row['id'],
          'scheduled_test_id': row['scheduled_test_id'],
          'topic_id': row['topic_id'],
          'created_at': row['created_at'],
        },
        'test_results': (row) => TestResult.fromMap(row).toSupabaseJson(),
        'student_test_topic_assessments': (row) =>
            StudentTopicAssessment.fromMap(row).toSupabaseJson(),
      };

  static bool _asBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value == '1' || value.toLowerCase() == 'true';
    return false;
  }

  static Map<String, dynamic> _userPayload(Map<String, dynamic> row) {
    final user = User.fromMap(row);
    final payload = <String, dynamic>{
      ...user.toSupabaseJson(),
      'roll_no': row['roll_no'],
      'institute_id': row['institute_id'],
      'is_deleted': _asBool(row['is_deleted']),
      'is_suspended': _asBool(row['is_suspended']),
    };
    if (row['photo_path'] == null) {
      payload.remove('photo_path');
    } else {
      payload['photo_path'] = row['photo_path'];
    }
    return payload;
  }

  static Map<String, dynamic> _rolePayload(Map<String, dynamic> row) =>
      <String, dynamic>{
        'id': row['id'],
        'name': row['name'],
        'description': row['description'],
        'is_custom': _asBool(row['is_custom']),
        'is_institute_wide': _asBool(row['is_institute_wide']),
        'code': row['code'],
        'institute_id': row['institute_id'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'],
        'is_deleted': _asBool(row['is_deleted']),
      };

  static Map<String, dynamic> _permissionPayload(Map<String, dynamic> row) =>
      <String, dynamic>{
        'id': row['id'],
        'code': row['code'],
        'description': row['description'],
        'module': row['module'],
        'institute_id': row['institute_id'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'],
        'is_deleted': _asBool(row['is_deleted']),
      };

  static Future<Map<String, dynamic>> _rolePermissionPayload(
    Map<String, dynamic> row,
  ) async {
    var permissionId = row['permission_id'];
    if (permissionId == null) {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'permissions',
        columns: <String>['id'],
        where: 'code = ?',
        whereArgs: <Object?>[row['permission_code']],
        limit: 1,
      );
      permissionId = rows.isEmpty ? null : rows.first['id'];
    }
    if (permissionId == null) {
      throw StateError(
        'Cannot sync role_permissions row: no permission id for '
        '${row['permission_code']}.',
      );
    }
    final createdAt = row['created_at'];
    return <String, dynamic>{
      'role_id': row['role_id'],
      'permission_id': permissionId,
      'institute_id': row['institute_id'] ?? AppConstants.defaultInstituteId,
      'created_at': createdAt,
      'updated_at': row['updated_at'] ?? createdAt,
      'is_deleted': _asBool(row['is_deleted']),
    };
  }

  static Map<String, dynamic> _userRolePayload(Map<String, dynamic> row) {
    final updatedAt = row['updated_at'] ?? row['assigned_at'];
    return <String, dynamic>{
      'user_id': row['user_id'],
      'role_id': row['role_id'],
      'institute_id': row['institute_id'] ?? AppConstants.defaultInstituteId,
      'is_deleted': _asBool(row['is_deleted']),
      'updated_at': updatedAt ?? DateTime.now().toUtc().toIso8601String(),
    };
  }

  static Map<String, dynamic> _userDepartmentPayload(Map<String, dynamic> row) {
    final updatedAt = row['updated_at'] ?? row['created_at'];
    return <String, dynamic>{
      'user_id': row['user_id'],
      'department_id': row['department_id'],
      'institute_id': row['institute_id'] ?? AppConstants.defaultInstituteId,
      'is_deleted': _asBool(row['is_deleted']),
      'updated_at': updatedAt ?? DateTime.now().toUtc().toIso8601String(),
    };
  }

  static Map<String, dynamic> _teacherPayload(Map<String, dynamic> row) {
    final payload = Teacher.fromMap(row).toSupabaseJson();
    payload['employee_code'] = row['employee_code'] ?? '';
    payload['designation'] = row['designation'] ?? 'Instructor';
    payload['is_active'] = _asBool(row['is_active']);
    payload['is_deleted'] = _asBool(row['is_deleted']);
    return payload;
  }

  static Map<String, dynamic> _parentPayload(Map<String, dynamic> row) =>
      <String, dynamic>{
        'id': row['id'],
        'user_id': row['user_id'],
        'student_id': row['student_id'],
        'relationship': row['relationship'] ?? 'Guardian',
        'institute_id': row['institute_id'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'],
        'is_deleted': _asBool(row['is_deleted']),
      };

  static Map<String, dynamic> _studentPayload(Map<String, dynamic> row) {
    final payload = Student.fromMap(row).toSupabaseJson();
    payload['name'] = row['name'] ?? row['full_name'] ?? '';
    payload['roll_number'] = row['roll_number'] ?? row['roll_no'] ?? '';
    payload['class_id'] = row['class_id'] ?? '';
    payload['registration_no'] = row['registration_no'] ?? '';
    payload['father_name'] = row['father_name'] ?? '';
    payload['student_phone'] = row['student_phone'];
    payload['student_whatsapp'] = row['student_whatsapp'];
    payload['parent_phone'] = row['parent_phone'];
    payload['parent_whatsapp'] = row['parent_whatsapp'];
    if (row['photo_path'] == null) {
      payload.remove('photo_path');
    } else {
      payload['photo_path'] = row['photo_path'];
    }
    payload['is_active'] = _asBool(row['is_active']);
    payload['is_deleted'] = _asBool(row['is_deleted']);
    return payload;
  }

  static Map<String, dynamic> _classPayload(Map<String, dynamic> row) {
    final payload = SchoolClass.fromMap(row).toSupabaseJson();
    payload['section'] = row['section'] ?? '';
    payload['room'] = row['room'] ?? '';
    payload['class_name'] = row['class_name'] ?? '';
    payload['current_year'] = row['current_year'] ?? '';
    payload['is_deleted'] = _asBool(row['is_deleted']);
    return payload;
  }

  /// Max retry attempts for Postgres `23503` foreign-key mismatches before
  /// quarantining the queue item so transient out-of-order races recover while
  /// missing `auth.users` rows never retry indefinitely.
  static const int maxForeignKeyRetries =
      SyncQueueRepository.maxTransientRetries;

  /// Canonical parent-before-child table order for pushing rows to Supabase.
  static final List<String> _pushTableOrder = _converters.keys.toList(
    growable: false,
  );

  @visibleForTesting
  static List<String> get pushTableOrderForTesting =>
      List<String>.unmodifiable(_pushTableOrder);

  @visibleForTesting
  static String? idColumnForTesting(String table) => _idColumns[table];

  @visibleForTesting
  static String? conflictColumnsForTesting(String table) =>
      _upsertConflictColumns[table];

  @visibleForTesting
  static Future<Map<String, dynamic>> convertRowForTesting(
    String table,
    Map<String, dynamic> row,
  ) async {
    final converter = _converters[table];
    if (converter == null) throw ArgumentError.value(table, 'table');
    return await converter(row);
  }

  // ===========================================================================
  // VERBOSE LOGGING HELPERS
  // ===========================================================================

  void _log(String message) {
    debugPrint('[SyncService] $message');
  }

  void _logError(String message, [Object? error, StackTrace? stackTrace]) {
    debugPrint('================ [SyncService ERROR] ================');
    debugPrint(message);
    if (error != null) {
      if (error is PostgrestException) {
        debugPrint('  Type: PostgrestException');
        debugPrint('  Code: ${error.code}');
        debugPrint('  Message: ${error.message}');
        debugPrint('  Details: ${error.details}');
        debugPrint('  Hint: ${error.hint}');
      } else {
        debugPrint('  Error: $error');
      }
    }
    if (stackTrace != null) {
      debugPrintStack(stackTrace: stackTrace);
    }
    debugPrint('=====================================================');
  }

  // ===========================================================================
  // PUBLIC API
  // ===========================================================================

  /// Tables that are allowed to persist and enqueue writes while offline.
  static const Set<String> _offlineWritableTables = <String>{
    'attendance_sessions',
    'attendance_records',
  };

  /// Fire-and-forget push of the local row identified by
  /// ([idColumn], [idValue]) in [table].
  ///
  /// When offline (`!isOnline`), attendance tables (`attendance_sessions`,
  /// `attendance_records`) are immediately enqueued into `sync_queue` so they
  /// push parent-first on reconnect. Non-attendance tables are never enqueued
  /// offline (defense-in-depth alongside repository `OfflineWriteException`
  /// guards).
  void schedulePush(
    String table, {
    required String idColumn,
    required Object? idValue,
  }) {
    if (idValue == null) {
      _log('schedulePush SKIPPED ($table): idValue is null');
      return;
    }
    if (!isOnline) {
      if (_offlineWritableTables.contains(table)) {
        _log('schedulePush OFFLINE ENQUEUE for "$table" ($idColumn=$idValue)');
        unawaited(_enqueueLocalRowQuietly(table, idColumn, idValue));
      } else {
        _log(
          'schedulePush BLOCKED OFFLINE for non-attendance table "$table" ($idColumn=$idValue)',
        );
      }
      return;
    }
    if (!_enabled) {
      _log(
        'schedulePush SKIPPED ($table/$idValue): SupabaseConfig.isReady is FALSE',
      );
      return;
    }
    _log('schedulePush TRIGGERED for table "$table" ($idColumn =$idValue)');
    unawaited(_pushLocalRow(table, idColumn, idValue));
  }

  /// Reads a local SQLite row by ([idColumn], [idValue]) and enqueues it into
  /// `sync_queue` without attempting any network call. Used for offline-first
  /// attendance writes so they are queued immediately and pushed parent-first
  /// on reconnect.
  Future<void> _enqueueLocalRowQuietly(
    String table,
    String idColumn,
    Object idValue,
  ) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        table,
        where: '$idColumn = ?',
        whereArgs: [idValue],
      );
      if (rows.isEmpty) {
        _log('_enqueueLocalRowQuietly ($table/$idValue): Row not found');
        return;
      }
      final converter = _converters[table];
      if (converter == null) return;
      for (final row in rows) {
        final payload = await converter(Map<String, dynamic>.from(row));
        await _enqueueQuietly(table, payload);
      }
      if (_notifyBatchDepth == 0) {
        unawaited(_refreshCounts());
      }
    } catch (e, s) {
      _logError('Failed to enqueue local row for $table/$idValue', e, s);
    }
  }

  /// Best-effort deletion of remote rows matching [column] == [value] in [table].
  /// Used for join tables without soft-delete flags (e.g. `scheduled_test_topics`).
  Future<void> deleteRemoteByColumn(
    String table, {
    required String column,
    required Object value,
  }) async {
    if (!_authenticated) return;
    try {
      await Supabase.instance.client.from(table).delete().eq(column, value);
    } catch (e, s) {
      _logError('Remote delete failed for $table ($column=$value)', e, s);
    }
  }

  /// Uploads an attachment to Supabase Storage.
  /// Throws [OfflineWriteException] when offline (`!isOnline`) so no
  /// non-attendance rows enter `sync_queue`.
  Future<String?> uploadAttachment({
    required String fileName,
    required List<int> bytes,
    String bucket = 'leave-attachments',
    String? contentType,
  }) async {
    if (!isOnline) {
      throw const OfflineWriteException();
    }
    final sanitizedName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath =
        'leaves/${DateTime.now().millisecondsSinceEpoch}_$sanitizedName';

    if (_authenticated) {
      try {
        final client = Supabase.instance.client;
        _log('Uploading attachment to Supabase Storage: $bucket/$storagePath');
        await client.storage
            .from(bucket)
            .uploadBinary(
              storagePath,
              Uint8List.fromList(bytes),
              fileOptions: FileOptions(
                contentType: contentType ?? 'application/octet-stream',
                upsert: true,
              ),
            );
        final publicUrl = client.storage.from(bucket).getPublicUrl(storagePath);
        _log('Attachment uploaded successfully: $publicUrl');
        return publicUrl;
      } catch (e, s) {
        _logError(
          'Supabase Storage upload failed, queuing for offline retry',
          e,
          s,
        );
      }
    } else {
      _log(
        'No authenticated Supabase session. Queuing storage upload offline.',
      );
    }

    // Offline or upload failed: queue in sync_queue
    await queueStorageUpload(
      bucket: bucket,
      fileName: fileName,
      bytes: bytes,
      contentType: contentType,
    );

    return 'offline_queued://$storagePath';
  }

  /// Enqueues a binary attachment for background upload when connectivity returns.
  /// Throws [OfflineWriteException] when offline (`!isOnline`).
  Future<void> queueStorageUpload({
    required String bucket,
    required String fileName,
    required List<int> bytes,
    String? contentType,
  }) async {
    if (!isOnline) {
      throw const OfflineWriteException();
    }
    try {
      await _queue.enqueue(
        entityType: 'storage:$bucket',
        entityId: UuidUtils.generate(),
        operation: SyncOperation.create,
        payload: {
          'bucket': bucket,
          'fileName': fileName,
          'base64Data': base64Encode(bytes),
          'contentType': contentType ?? 'application/octet-stream',
          'queued_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
      _log('Attachment successfully queued for offline sync: $fileName');
    } catch (e, s) {
      _logError('Failed to enqueue attachment for offline sync', e, s);
    }
  }

  /// Starts the periodic background flush. Idempotent; no-op when offline.
  /// Each cycle pushes pending local rows to Supabase (`_drainQueue`) then pulls
  /// remote changes down into SQLite (`pullAll`), making Supabase the source of
  /// truth while SQLite remains the offline cache.
  Future<void> start() async {
    _started = true;
    _attachConnectivityListener();
    await _connectivity.start();
    _wasOnline = isOnline;

    if (!_enabled && !_bypassEnabledForTesting) {
      _log('start() SKIPPED: SupabaseConfig.isReady is FALSE');
      _pauseTimer();
      _setState(SyncState.offline);
      return;
    }
    if (!isOnline) {
      _log('start() DEFERRED: No internet connectivity');
      _pauseTimer();
      _setState(SyncState.offline);
      return;
    }
    if (_timer != null) {
      _log('start() SKIPPED: Periodic timer is already running');
      return;
    }
    _log(
      'Starting periodic background sync timer (Interval: ${flushInterval.inSeconds}s)',
    );
    await _runInitialSync();
    if (_started && isOnline) {
      _ensureTimerRunning();
    }
  }

  void _attachConnectivityListener() {
    if (_connectivityListening) return;
    _connectivity.addListener(_handleConnectivityChanged);
    _connectivityListening = true;
  }

  void _detachConnectivityListener() {
    if (!_connectivityListening) return;
    _connectivity.removeListener(_handleConnectivityChanged);
    _connectivityListening = false;
  }

  void _pauseTimer() {
    if (_timer != null) {
      _log('Pausing background sync timer');
      _timer?.cancel();
      _timer = null;
    }
  }

  void _ensureTimerRunning() {
    if (_timer != null) return;
    _log(
      'Resuming periodic background sync timer (Interval: ${flushInterval.inSeconds}s)',
    );
    _timer = Timer.periodic(flushInterval, (_) {
      unawaited(_runPeriodicTick());
    });
  }

  void _handleConnectivityChanged() {
    final online = isOnline;
    final wasOnline = _wasOnline;
    _wasOnline = online;

    if (!online) {
      _log('Connectivity lost -> pausing background sync timer');
      _pauseTimer();
      _emitStatusUpdate(state: SyncState.offline);
      return;
    }

    if (!wasOnline && online) {
      _log(
        'Connectivity restored -> resuming timer and flushing offline queue',
      );
      if (_started) {
        _ensureTimerRunning();
      }
      if (_state == SyncState.offline) {
        _emitStatusUpdate(
          state: SyncState.idle,
          updateError: true,
          error: null,
        );
      }
      unawaited(_flushAfterReconnect());
    }
  }

  Future<void> _flushAfterReconnect() async {
    final testHook = _onReconnectForTesting;
    if (testHook != null) {
      await testHook();
      return;
    }
    if (!_authenticated) {
      _log('Reconnect flush SKIPPED: no authenticated session');
      return;
    }
    await syncNow();
  }

  /// Runs the initial sync cycle when [start] is invoked.
  Future<void> _runInitialSync() async {
    if (_flushing || _inFlightPull != null || _inFlightBootstrap != null) {
      _log('Initial sync cycle SKIPPED: cycle already in progress');
      return;
    }
    if (!_authenticated) {
      _log('Initial sync cycle SKIPPED: no authenticated session');
      return;
    }
    _flushing = true;
    _cachedTenantContext = null;
    _emitStatusUpdate(state: SyncState.syncing, updateError: true, error: null);
    _notifyBatchDepth++;
    Object? cycleError;
    try {
      await _drainQueue();
      await pullAll();
    } catch (e, s) {
      cycleError = e;
      _logError('Initial sync cycle failed', e, s);
    } finally {
      _flushing = false;
      await _refreshCounts();
      if (cycleError != null) {
        _emitStatusUpdate(
          state: SyncState.error,
          updateError: true,
          error: cycleError,
        );
      } else if (_state != SyncState.error) {
        _emitStatusUpdate(state: SyncState.idle);
      }
      _notifyBatchDepth--;
      _flushPendingNotify();
    }
  }

  /// Executes a single periodic background sync tick.
  ///
  /// Returns early without modifying state if a flush or pull is already
  /// running so it cannot race with [syncNow] or [pullAll]. Runs silently
  /// without setting [SyncState.syncing] so 0-row background polls do not
  /// flash the Sync Pill between green and blue, and offline ticks do not
  /// bounce between syncing (blue) and error (red).
  Future<void> _runPeriodicTick({
    Future<void> Function()? drainFn,
    Future<void> Function()? pullFn,
  }) async {
    if (_flushing || _inFlightPull != null || _inFlightBootstrap != null) {
      _log('Periodic sync tick SKIPPED: cycle already in progress');
      return;
    }
    if (drainFn == null && pullFn == null) {
      if (!isOnline) {
        _pauseTimer();
        _setState(SyncState.offline);
        return;
      }
      if (!_authenticated) {
        _log('Periodic sync tick SKIPPED: no authenticated session');
        return;
      }
    }
    _flushing = true;
    _cachedTenantContext = null;
    _notifyBatchDepth++;
    Object? cycleError;
    try {
      await (drainFn ?? _drainQueue)();
      await (pullFn ?? pullAll)();
    } catch (e, s) {
      cycleError = e;
      _logError('Background sync cycle failed', e, s);
    } finally {
      _flushing = false;
      await _refreshCounts();
      if (cycleError != null) {
        final sameError =
            _state == SyncState.error &&
            _lastError?.toString() == cycleError.toString();
        if (!sameError) {
          _emitStatusUpdate(
            state: SyncState.error,
            updateError: true,
            error: cycleError,
          );
        }
      } else {
        _emitStatusUpdate(
          state: SyncState.idle,
          updateError: true,
          error: null,
        );
      }
      _notifyBatchDepth--;
      _flushPendingNotify();
    }
  }

  @visibleForTesting
  Future<void> runPeriodicTickForTesting({
    Future<void> Function()? drainFn,
    Future<void> Function()? pullFn,
  }) => _runPeriodicTick(drainFn: drainFn, pullFn: pullFn);

  @visibleForTesting
  void setFlushingForTesting(bool value) {
    _flushing = value;
  }

  @visibleForTesting
  void setInFlightPullForTesting(Future<Set<String>>? future) {
    _inFlightPull = future;
  }

  @visibleForTesting
  void setConnectivityServiceForTesting(
    ConnectivityService service, {
    bool bypassEnabledCheck = true,
    Future<void> Function()? onReconnect,
  }) {
    _detachConnectivityListener();
    _connectivity = service;
    _bypassEnabledForTesting = bypassEnabledCheck;
    _onReconnectForTesting = onReconnect;
    _wasOnline = isOnline;
    _state = isOnline ? SyncState.idle : SyncState.offline;
    _attachConnectivityListener();
  }

  @visibleForTesting
  void resetStatusForTesting({
    SyncState state = SyncState.idle,
    Object? lastError,
    DateTime? lastSyncedAt,
    int pendingCount = 0,
    int failedCount = 0,
  }) {
    _detachConnectivityListener();
    _connectivity = ConnectivityService.instance;
    _bypassEnabledForTesting = false;
    _onReconnectForTesting = null;
    _started = false;
    _wasOnline = state != SyncState.offline;
    _state = state;
    _lastError = lastError;
    _lastSyncedAt = lastSyncedAt;
    _pendingCount = pendingCount;
    _failedCount = failedCount;
    _flushing = false;
    _inFlightPull = null;
    _inFlightBootstrap = null;
    _notifyBatchDepth = 0;
    _notifyPending = false;
    _cursorCache.clear();
    _cursorCacheInstituteId = null;
    _cursorCacheUserId = null;
    _cursorCacheDb = null;
    _cursorCacheLoaded = false;
  }

  /// Clears the in-memory per-table cursor cache and cached [lastSyncedAt].
  ///
  /// Call on logout or when `institute_id` / `user_id` changes so a second
  /// user logging in on the same device never reuses stale cursors or skips
  /// older rows.
  void resetCursorCache() {
    _cursorCache.clear();
    _cursorCacheInstituteId = null;
    _cursorCacheUserId = null;
    _cursorCacheDb = null;
    _cursorCacheLoaded = false;
    _setLastSynced(null);
  }

  @visibleForTesting
  static Set<String> get tablesWithUpdatedAtForTesting =>
      Set<String>.unmodifiable(_tablesWithUpdatedAt);

  @visibleForTesting
  static String? buildKeysetOrFilterForTesting({
    required String table,
    required String timestamp,
    required String? lastId,
  }) => _buildKeysetOrFilter(
    table: table,
    timestamp: timestamp,
    lastId: lastId,
    orderColumns: _orderColumnsFor(table),
  );

  @visibleForTesting
  Future<SyncCursor?> getCursorForTesting(
    String table, {
    String? instituteId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final resolvedInstitute = _resolveInstituteId(instituteId);
    final rows = await db.query(
      'sync_cursors',
      columns: const <String>['last_server_updated_at', 'last_id'],
      where: 'institute_id = ? AND table_name = ?',
      whereArgs: <Object?>[resolvedInstitute, table],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SyncCursor(
      lastServerUpdatedAt: rows.first['last_server_updated_at'] as String?,
      lastId: rows.first['last_id'] as String?,
    );
  }

  /// Stops the periodic flush (used by tests / shutdown).
  void stop() {
    _started = false;
    _pauseTimer();
    _detachConnectivityListener();
    _connectivity.stop();
  }

  /// Atomically updates reactive engine status fields and fires
  /// [notifyListeners] at most once per cycle transition when batched.
  void _emitStatusUpdate({
    SyncState? state,
    bool updateError = false,
    Object? error,
    DateTime? lastSyncedAt,
    int? pendingCount,
    int? failedCount,
  }) {
    var changed = false;
    if (state != null && _state != state) {
      _state = state;
      changed = true;
    }
    if (updateError && _lastError != error) {
      _lastError = error;
      changed = true;
    }
    if (lastSyncedAt != null && _lastSyncedAt != lastSyncedAt) {
      _lastSyncedAt = lastSyncedAt;
      changed = true;
    }
    if (pendingCount != null && _pendingCount != pendingCount) {
      _pendingCount = pendingCount;
      changed = true;
    }
    if (failedCount != null && _failedCount != failedCount) {
      _failedCount = failedCount;
      changed = true;
    }
    if (!changed) return;
    if (_notifyBatchDepth > 0) {
      _notifyPending = true;
    } else {
      notifyListeners();
    }
  }

  void _flushPendingNotify() {
    if (_notifyBatchDepth == 0 && _notifyPending) {
      _notifyPending = false;
      notifyListeners();
    }
  }

  void _setState(SyncState state) => _emitStatusUpdate(state: state);

  void _setLastSynced(DateTime? time) {
    if (time == null) {
      if (_lastSyncedAt == null) return;
      _lastSyncedAt = null;
      if (_notifyBatchDepth > 0) {
        _notifyPending = true;
      } else {
        notifyListeners();
      }
      return;
    }
    _emitStatusUpdate(lastSyncedAt: time);
  }

  String _resolveInstituteId([String? override]) {
    final raw = (override ?? SupabaseConfig.instituteId).trim();
    return raw.isNotEmpty ? raw : AppConstants.defaultInstituteId;
  }

  String? _resolveUserId([String? override]) {
    if (override != null) return override;
    if (!_enabled) return null;
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  /// Ensures [_cursorCache] matches `(db, instituteId, userId)` and is loaded
  /// from SQLite `sync_cursors`. Switching DB, institute, or user clears the
  /// in-memory cache immediately before reloading.
  Future<void> _prepareCursorCache(
    Database db, {
    required String instituteId,
    required String? userId,
  }) async {
    final scopeChanged =
        !identical(_cursorCacheDb?.target, db) ||
        _cursorCacheInstituteId != instituteId ||
        _cursorCacheUserId != userId;
    if (scopeChanged) {
      _cursorCache.clear();
      _cursorCacheDb = WeakReference<Database>(db);
      _cursorCacheInstituteId = instituteId;
      _cursorCacheUserId = userId;
      _cursorCacheLoaded = false;
      _lastSyncedAt = null;
    }
    if (_cursorCacheLoaded) return;

    try {
      final rows = await db.query(
        'sync_cursors',
        columns: const <String>[
          'table_name',
          'last_server_updated_at',
          'last_id',
        ],
        where: 'institute_id = ?',
        whereArgs: <Object?>[instituteId],
      );
      for (final row in rows) {
        final tableName = row['table_name'] as String?;
        if (tableName == null || tableName.isEmpty) continue;
        _cursorCache[tableName] = SyncCursor(
          lastServerUpdatedAt: row['last_server_updated_at'] as String?,
          lastId: row['last_id'] as String?,
        );
      }
      _cursorCacheLoaded = true;
      _refreshLastSyncedFromCursorCache();
      _log(
        'Loaded ${_cursorCache.length} sync cursor(s) for institute "$instituteId"',
      );
    } catch (e) {
      _log('Failed to load sync_cursors from SQLite: $e');
    }
  }

  Future<void> _saveCursor(
    DatabaseExecutor db, {
    required String instituteId,
    required String table,
    required SyncCursor cursor,
  }) async {
    await db.insert('sync_cursors', <String, Object?>{
      'institute_id': instituteId,
      'table_name': table,
      'last_server_updated_at': cursor.lastServerUpdatedAt,
      'last_id': cursor.lastId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _cursorCache[table] = cursor;
  }

  void _refreshLastSyncedFromCursorCache() {
    DateTime? latest;
    for (final cursor in _cursorCache.values) {
      final iso = cursor.lastServerUpdatedAt;
      if (iso == null || iso.isEmpty) continue;
      final parsed = DateTime.tryParse(iso)?.toUtc();
      if (parsed == null) continue;
      if (latest == null || parsed.isAfter(latest)) {
        latest = parsed;
      }
    }
    _setLastSynced(latest);
  }

  /// Refreshes [pendingCount] and [failedCount] from [SyncQueueRepository].
  /// Overlapping calls are coalesced so call sites can fire and forget.
  Future<void> _refreshCounts() async {
    if (_countsRefreshing) return;
    _countsRefreshing = true;
    try {
      final pending = await _queue.getPendingCount();
      final failed = await _queue.getQuarantinedCount();
      _emitStatusUpdate(pendingCount: pending, failedCount: failed);
    } catch (e) {
      _log('Refreshing sync counts failed: $e');
    } finally {
      _countsRefreshing = false;
    }
  }

  /// Manual push/pull triggered from the UI: top up `sync_queue` from unsynced
  /// local rows, drain it to Supabase, then pull remote changes into SQLite.
  Future<void> syncNow() async {
    if (!isOnline) {
      _log('syncNow SKIPPED: offline / no internet');
      _pauseTimer();
      _setState(SyncState.offline);
      return;
    }
    if (_flushing) {
      _log('syncNow SKIPPED: A flush cycle is already in progress');
      return;
    }
    _flushing = true;
    _cachedTenantContext = null;
    _emitStatusUpdate(state: SyncState.syncing, updateError: true, error: null);
    _notifyBatchDepth++;
    Object? cycleError;
    try {
      await _enqueueUnsyncedRows();
      await _drainQueue();
      await pullAll();
    } catch (e, s) {
      cycleError = e;
      _logError('syncNow failed', e, s);
    } finally {
      _flushing = false;
      await _refreshCounts();
      if (cycleError != null) {
        _emitStatusUpdate(
          state: SyncState.error,
          updateError: true,
          error: cycleError,
        );
      } else if (_state != SyncState.error) {
        _emitStatusUpdate(state: SyncState.idle);
      }
      _notifyBatchDepth--;
      _flushPendingNotify();
    }
  }

  /// Re-queues a quarantined (permanently failed) queue item so the next
  /// drain cycle retries it. Returns `false` when [id] is unknown or is not
  /// currently quarantined.
  Future<bool> retryItem(String id) async {
    final ok = await _queue.retryItem(id);
    if (ok) {
      _log('Re-queued quarantined item $id for retry');
      unawaited(_refreshCounts());
    }
    return ok;
  }

  /// One synchronous pass: top up `sync_queue` from unsynced local rows,
  /// then drain the queue. Safe to call at any time; no-op when offline.
  Future<void> flushSyncQueue() async {
    if (!isOnline) {
      _log('flushSyncQueue SKIPPED: offline / no internet');
      _pauseTimer();
      _setState(SyncState.offline);
      return;
    }
    if (_flushing) {
      _log('flushSyncQueue SKIPPED: A flush cycle is already in progress');
      return;
    }
    _flushing = true;
    _cachedTenantContext =
        null; // re-resolve tenant from the authenticated profile each cycle
    _emitStatusUpdate(state: SyncState.syncing, updateError: true, error: null);
    _notifyBatchDepth++;
    Object? cycleError;
    final stopwatch = Stopwatch()..start();
    _log('>>> FLUSH SYNC QUEUE CYCLE STARTED <<<');
    try {
      await _enqueueUnsyncedRows();
      await _drainQueue();
      _log(
        '<<< FLUSH SYNC QUEUE CYCLE COMPLETED in ${stopwatch.elapsedMilliseconds}ms >>>',
      );
    } catch (e, s) {
      cycleError = e;
      _logError('Flush cycle encountered an unhandled error', e, s);
    } finally {
      _flushing = false;
      await _refreshCounts();
      if (cycleError != null) {
        _emitStatusUpdate(
          state: SyncState.error,
          updateError: true,
          error: cycleError,
        );
      } else if (_state != SyncState.error) {
        _emitStatusUpdate(state: SyncState.idle);
      }
      _notifyBatchDepth--;
      _flushPendingNotify();
    }
  }

  // ===========================================================================
  // INTERNAL IMPLEMENTATION
  // ===========================================================================

  Future<void> _pushLocalRow(
    String table,
    String idColumn,
    Object idValue,
  ) async {
    if (!_authenticated) {
      _log(
        '_pushLocalRow ($table/$idValue) SKIPPED: no authenticated Supabase session',
      );
      return;
    }
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        table,
        where: '$idColumn = ?',
        whereArgs: [idValue],
      );
      if (rows.isEmpty) {
        _log('_pushLocalRow ($table/$idValue): Local SQLite row not found');
        return;
      }
      final converter = _converters[table];
      if (converter == null) {
        _log(
          '_pushLocalRow ($table/$idValue): No converter found for table$table',
        );
        return;
      }
      final context = await _tenantContext();
      for (final row in rows) {
        Map<String, dynamic>? payload;
        try {
          payload = await converter(Map<String, dynamic>.from(row));
          _log(
            '_pushLocalRow ($table/${_queueEntityId(table, payload)}): '
            'Payload generated with ${payload.length} keys',
          );
          await _upsert(table, payload, context);
          await _markSynced(table, payload);
          _log(
            '_pushLocalRow SUCCESS ($table/${_queueEntityId(table, payload)})',
          );
        } catch (e, s) {
          _logPushError(table, e, s);
          if (payload != null) {
            await _enqueueQuietly(table, payload);
          }
        }
      }
    } catch (e, s) {
      _logError(
        'Direct push failed for $table/$idValue (queuing for background retry)',
        e,
        s,
      );
      unawaited(_refreshCounts());
    }
  }

  String _logPushError(
    String table,
    Object error,
    StackTrace stackTrace, {
    int? nextAttempt,
    int maxRetries = maxForeignKeyRetries,
  }) {
    String? diagnosticMessage;
    if (error is PostgrestException && error.code == '23503') {
      final quarantined = nextAttempt != null && nextAttempt >= maxRetries;
      final attemptLabel = nextAttempt != null
          ? ' (attempt $nextAttempt/$maxRetries)'
          : '';
      if (quarantined) {
        final missingRef = table == 'parents'
            ? 'a missing user or student'
            : 'a user missing from auth.users';
        diagnosticMessage =
            '[QUARANTINED 23503 FK mismatch$attemptLabel] $table push '
            'references $missingRef. Ensure the Supabase Auth user/parent row '
            'exists before retrying. Original error: $error';
        _log('ERROR: $diagnosticMessage');
      } else if (table == 'parents') {
        diagnosticMessage =
            'parents push references a missing user or student '
            '(Postgres 23503 FK mismatch$attemptLabel). Retrying with backoff '
            'after its dependencies sync. Original error: $error';
        _log('WARNING: $diagnosticMessage');
      } else {
        diagnosticMessage =
            '$table push references a user missing from auth.users '
            '(Postgres 23503 FK mismatch$attemptLabel). Retrying with backoff '
            'in case the parent row is in flight. Original error: $error';
        _log('WARNING: $diagnosticMessage');
      }
    } else if (table == 'roles' &&
        error is PostgrestException &&
        error.code == '23505') {
      _log(
        'WARNING: roles push conflicts with an existing unique role name/code '
        '(Postgres 23505). Resolve the duplicate role name or code before retrying.',
      );
    }
    _logError('Push failed for $table', error, stackTrace);
    return diagnosticMessage ?? error.toString();
  }

  /// Resolves (and caches per cycle) the tenant context for the authenticated
  /// Supabase user. `institute_id`/`role` come from `public.profiles`, which is
  /// bound to `auth.users.id` — never from a client-supplied value.
  Future<_TenantContext> _tenantContext() async {
    if (_cachedTenantContext != null) return _cachedTenantContext!;
    if (!_authenticated) {
      throw StateError(
        'No authenticated Supabase session; refusing to push anonymously.',
      );
    }
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser!.id;
    final profile = await client
        .from('profiles')
        .select('institute_id, role')
        .eq('id', userId)
        .single();
    final instituteId = (profile['institute_id'] as dynamic)?.toString();
    if (instituteId == null || instituteId.isEmpty) {
      throw StateError(
        'Authenticated user profile is missing institute_id; cannot determine tenant.',
      );
    }
    return _cachedTenantContext = _TenantContext(
      userId: userId,
      instituteId: instituteId,
      role: (profile['role'] as dynamic)?.toString() ?? '',
    );
  }

  /// Join tables whose remote schema has no `institute_id` column.
  static const Set<String> _tablesWithoutInstituteId = <String>{
    'scheduled_test_topics',
  };

  Future<void> _upsert(
    String table,
    Map<String, dynamic> payload,
    _TenantContext context,
  ) async {
    final client = Supabase.instance.client;
    final finalPayload = <String, dynamic>{
      ...payload,
      if (!_tablesWithoutInstituteId.contains(table))
        'institute_id': context.instituteId,
    };
    _log(
      'Sending Supabase UPSERT to table "$table" '
      '(Key: ${_queueEntityId(table, finalPayload)}, '
      'Tenant:${context.instituteId}, User:${context.userId})',
    );
    await client
        .from(table)
        .upsert(finalPayload, onConflict: _upsertConflictColumns[table]);
  }

  Future<void> _markSynced(String table, Map<String, dynamic> payload) async {
    final keyColumns =
        _compositeKeyColumns[table] ?? <String>[_idColumns[table] ?? ''];
    if (keyColumns.any((column) => column.isEmpty)) {
      _log('_markSynced WARNING: No key columns configured for table "$table"');
      return;
    }
    final db = await DatabaseHelper.instance.database;
    final localColumns = await _getLocalColumnNames(db, table);
    final whereParts = <String>[];
    final whereArgs = <Object?>[];
    for (final column in keyColumns) {
      if (table == 'role_permissions' && column == 'permission_id') {
        final permissionRows = await db.query(
          'permissions',
          columns: <String>['code'],
          where: 'id = ?',
          whereArgs: <Object?>[payload[column]],
          limit: 1,
        );
        if (permissionRows.isEmpty) {
          _log(
            '_markSynced WARNING: permission ${payload[column]} not found locally',
          );
          return;
        }
        whereParts.add('permission_code = ?');
        whereArgs.add(permissionRows.first['code']);
      } else {
        whereParts.add('$column = ?');
        whereArgs.add(payload[column]);
      }
    }
    if (!localColumns.contains('sync_status')) {
      return;
    }
    final hasUpdatedAt = localColumns.contains('updated_at');
    if (hasUpdatedAt && payload['updated_at'] != null) {
      whereParts.add('updated_at = ?');
      whereArgs.add(payload['updated_at']);
    }
    final syncUpdate = <String, Object?>{'sync_status': 'SYNCED'};
    if (localColumns.contains('is_synced')) {
      syncUpdate['is_synced'] = 1;
    }
    final rowsUpdated = await db.update(
      table,
      syncUpdate,
      where: whereParts.join(' AND '),
      whereArgs: whereArgs,
    );
    if (rowsUpdated > 0) {
      _log(
        'Marked local row as SYNCED in "$table" (key: ${_queueEntityId(table, payload)})',
      );
    } else {
      _log(
        '_markSynced CAS MISMATCH in "$table" (key: ${_queueEntityId(table, payload)}): Row was modified locally during push attempt',
      );
    }
  }

  @visibleForTesting
  Future<void> markSyncedForTesting(
    String table,
    Map<String, dynamic> payload,
  ) => _markSynced(table, payload);

  /// Exposes [_enqueueUnsyncedRows] for unit testing.
  @visibleForTesting
  Future<void> enqueueUnsyncedRows() => _enqueueUnsyncedRows();

  Future<void> _enqueueUnsyncedRows() async {
    final db = await DatabaseHelper.instance.database;
    final alreadyQueued = <String>{};
    final pending = await _queue.getPendingItems(limit: _queueLookupsLimit);
    for (final item in pending) {
      alreadyQueued.add('${item.entityType}:${item.entityId}');
    }
    // Never re-enqueue items that have already been quarantined (e.g. after
    // hitting the 23503 FK retry cap), otherwise they would loop indefinitely.
    final quarantined = await _queue.getQuarantinedItems(
      limit: _queueLookupsLimit,
    );
    for (final item in quarantined) {
      alreadyQueued.add('${item.entityType}:${item.entityId}');
    }

    _log(
      'Scanning local tables for unsynced rows (${alreadyQueued.length} items currently in retry queue)...',
    );
    int newlyEnqueued = 0;

    for (final table in _converters.keys) {
      final localColumns = await _getLocalColumnNames(db, table);
      if (!localColumns.contains('sync_status')) {
        continue;
      }
      final pendingWhere = localColumns.contains('is_synced')
          ? "is_synced = 0 OR sync_status = 'PENDING'"
          : "sync_status = 'PENDING'";
      final rows = await db.query(
        table,
        where: pendingWhere,
        limit: _scanBatchPerTable,
      );
      if (rows.isNotEmpty) {
        _log('Found ${rows.length} unsynced rows in "$table"');
      }
      for (final row in rows) {
        final payload = await _converters[table]!(row);
        final entityId = _queueEntityId(table, payload);
        if (entityId.isEmpty) {
          _log(
            'WARNING: Row in "$table" missing primary-key values. Skipping.',
          );
          continue;
        }
        final key = '$table:$entityId';
        if (alreadyQueued.contains(key)) continue;
        alreadyQueued.add(key);
        await _enqueueQuietly(table, payload, knownAbsent: true);
        newlyEnqueued++;
      }
    }
    if (newlyEnqueued > 0) {
      _log('Enqueued $newlyEnqueued new unsynced rows into sync_queue');
    }
    if (_notifyBatchDepth == 0) {
      unawaited(_refreshCounts());
    }
  }

  void _sortItemsByPushOrder(List<SyncQueueItem> items) {
    items.sort((a, b) {
      final aIndex = _pushTableOrder.indexOf(a.entityType);
      final bIndex = _pushTableOrder.indexOf(b.entityType);
      final normalizedA = aIndex < 0 ? _pushTableOrder.length : aIndex;
      final normalizedB = bIndex < 0 ? _pushTableOrder.length : bIndex;
      return normalizedA.compareTo(normalizedB);
    });
  }

  Future<void> _drainQueue() async {
    // Resolve the authenticated tenant once per cycle. Throws when there is no
    // Supabase session (or no profile), so no item is ever pushed anonymously.
    final context = await _tenantContext();
    final items = await _queue.getPendingItems(limit: _drainBatch);
    if (items.isEmpty) {
      _log('Queue is empty. Nothing to drain.');
      return;
    }
    _sortItemsByPushOrder(items);
    _log('Draining queue: Processing ${items.length} pending items...');
    await _drainItems(items, (item) async {
      if (item.entityType.startsWith('storage:')) {
        await _uploadQueuedStorageItem(item);
      } else {
        await _upsert(item.entityType, item.payload, context);
      }
    });
  }

  @visibleForTesting
  Future<void> drainQueueForTesting(
    Future<void> Function(SyncQueueItem item) send,
  ) async {
    final items = await _queue.getPendingItems(limit: _drainBatch);
    _sortItemsByPushOrder(items);
    await _drainItems(items, send);
  }

  Future<void> _drainItems(
    List<SyncQueueItem> items,
    Future<void> Function(SyncQueueItem item) send,
  ) async {
    int successCount = 0;
    int failCount = 0;

    for (final item in items) {
      try {
        _log(
          'Processing queued item ${item.entityType}/${item.entityId} (Attempt:${item.retryCount})',
        );
        await send(item);
        await _queue.delete(item.id);
        if (!item.entityType.startsWith('storage:')) {
          await _markSynced(item.entityType, item.payload);
        }
        _log('Queue push SUCCESS for ${item.entityType}/${item.entityId}');
        successCount++;
      } catch (e, s) {
        failCount++;
        final nextAttempt = item.retryCount + 1;
        final isForeignKeyError = e is PostgrestException && e.code == '23503';
        final diagnosticError = _logPushError(
          item.entityType,
          e,
          s,
          nextAttempt: nextAttempt,
          maxRetries: maxForeignKeyRetries,
        );
        try {
          // Permanent auth/RLS/payload failures (401/403/400, RLS denial,
          // missing columns, unique/not-null violations) are quarantined
          // immediately. Postgres 23503 FK mismatches retry briefly with
          // backoff for out-of-order parent races, then quarantine cleanly at
          // maxForeignKeyRetries with a diagnostic message instead of looping
          // indefinitely.
          final fkQuarantined =
              isForeignKeyError && nextAttempt >= maxForeignKeyRetries;
          final permanent =
              (!isForeignKeyError && SyncQueueRepository.isPermanentError(e)) ||
              fkQuarantined;
          await _queue.markFailed(
            item.id,
            diagnosticError,
            permanent: permanent,
          );
          // On a permanent rejection (4xx / RLS / payload error), the local
          // row can never win against Supabase. Re-fetch the canonical row
          // from Supabase so SQLite reflects the source of truth, then notify
          // stores via onPullCompleted so they reload from the local DB.
          // Skip reconciliation for 23503 FK mismatches since the missing
          // parent/auth.users row cannot exist remotely yet.
          if (permanent &&
              !isForeignKeyError &&
              !item.entityType.startsWith('storage:')) {
            await _reconcileRejectedRow(item.entityType, item.payload);
          }
        } catch (markError) {
          _logError(
            'Failed to record failure state in sync_queue DB',
            markError,
          );
        }
      }
    }
    _log('Queue drain finished: $successCount succeeded,$failCount failed.');
    if (_notifyBatchDepth == 0) {
      unawaited(_refreshCounts());
    }
  }

  /// When a push is permanently rejected by Supabase (4xx / RLS / payload
  /// error), re-fetches the canonical row from Supabase and overwrites the
  /// rejected local row so SQLite reflects the source of truth. Then fires
  /// [onPullCompleted] so stores reload from the local database.
  Future<void> _reconcileRejectedRow(
    String table,
    Map<String, dynamic> payload,
  ) async {
    if (!_enabled) {
      _log('_reconcileRejectedRow SKIPPED: SupabaseConfig.isReady is FALSE');
      return;
    }
    await reconcileRejectedRow(table, payload);
  }

  /// Resolves single- or composite-key match columns for [table], fetches the
  /// canonical row from Supabase (or [remoteFetcher] in tests), normalizes it,
  /// and writes it into local SQLite using matching `where` / `whereArgs`.
  @visibleForTesting
  Future<void> reconcileRejectedRow(
    String table,
    Map<String, dynamic> payload, {
    Future<Map<String, dynamic>?> Function(
      String table,
      Map<String, Object?> matchKeys,
    )?
    remoteFetcher,
    DatabaseExecutor? dbExecutor,
  }) async {
    try {
      final matchKeys = _buildReconcileMatchKeys(table, payload);
      if (matchKeys == null) {
        _log('_reconcileRejectedRow SKIPPED: missing key columns for $table');
        return;
      }

      final Map<String, dynamic>? remoteRow;
      if (remoteFetcher != null) {
        remoteRow = await remoteFetcher(table, matchKeys);
      } else {
        if (!_enabled) {
          _log(
            '_reconcileRejectedRow SKIPPED: SupabaseConfig.isReady is FALSE',
          );
          return;
        }
        final client = Supabase.instance.client;
        var query = client.from(table).select('*');
        for (final entry in matchKeys.entries) {
          query = query.eq(entry.key, entry.value!);
        }
        remoteRow = Map<String, dynamic>.from(await query.single());
      }
      if (remoteRow == null) return;

      final db = dbExecutor ?? await DatabaseHelper.instance.database;
      final normalized = await normalizeRemoteRowForSqlite(
        db,
        table,
        Map<String, dynamic>.from(remoteRow),
      );
      if (normalized == null) return;

      final keyLabel = matchKeys.entries
          .map((e) => '${e.key}=${e.value}')
          .join(',');

      if (table == 'role_permissions') {
        final existing = await db.query(
          table,
          where: 'role_id = ? AND permission_code = ?',
          whereArgs: [normalized['role_id'], normalized['permission_code']],
          limit: 1,
        );
        if (existing.isEmpty) {
          await db.insert(table, normalized);
        } else {
          await db.update(
            table,
            normalized,
            where: 'role_id = ? AND permission_code = ?',
            whereArgs: [normalized['role_id'], normalized['permission_code']],
          );
        }
      } else if (table == 'user_roles') {
        final existing = await db.query(
          table,
          where: 'user_id = ? AND role_id = ?',
          whereArgs: [normalized['user_id'], normalized['role_id']],
          limit: 1,
        );
        if (existing.isEmpty) {
          await db.insert(table, normalized);
        } else {
          if (existing.single.containsKey('id') &&
              existing.single['id'] != null) {
            normalized['id'] = existing.single['id'];
          }
          await db.update(
            table,
            normalized,
            where: 'user_id = ? AND role_id = ?',
            whereArgs: [normalized['user_id'], normalized['role_id']],
          );
        }
      } else if (table == 'user_departments') {
        final existing = await db.query(
          table,
          where: 'user_id = ? AND department_id = ?',
          whereArgs: [normalized['user_id'], normalized['department_id']],
          limit: 1,
        );
        if (existing.isEmpty) {
          await db.insert(table, normalized);
        } else {
          normalized['id'] = existing.single['id'];
          await db.update(
            table,
            normalized,
            where: 'user_id = ? AND department_id = ?',
            whereArgs: [normalized['user_id'], normalized['department_id']],
          );
        }
      } else if (table == 'parents') {
        final existing = await db.query(
          table,
          columns: ['id'],
          where: 'user_id = ? AND student_id = ?',
          whereArgs: [normalized['user_id'], normalized['student_id']],
          limit: 1,
        );
        if (existing.isEmpty) {
          await db.insert(table, normalized);
        } else {
          normalized['id'] = existing.single['id'];
          await db.update(
            table,
            normalized,
            where: 'user_id = ? AND student_id = ?',
            whereArgs: [normalized['user_id'], normalized['student_id']],
          );
        }
      } else {
        await db.insert(
          table,
          normalized,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      _log(
        'Reconciled rejected row $table($keyLabel) from Supabase into SQLite',
      );

      // Notify stores so they reload from SQLite now that the canonical row
      // has been written into the local cache.
      if (onPullCompleted != null) {
        await onPullCompleted!(<String>{table});
      }
    } catch (e, s) {
      _logError('Failed to reconcile rejected row $table', e, s);
    }
  }

  Map<String, Object?>? _buildReconcileMatchKeys(
    String table,
    Map<String, dynamic> payload,
  ) {
    final compositeCols = _compositeKeyColumns[table];
    if (compositeCols != null) {
      final matchKeys = <String, Object?>{};
      for (final col in compositeCols) {
        final val = payload[col];
        if (val == null) return null;
        matchKeys[col] = val;
      }
      return matchKeys;
    }
    final id = payload['id'];
    if (id == null) return null;
    return <String, Object?>{'id': id};
  }

  Future<void> _uploadQueuedStorageItem(SyncQueueItem item) async {
    final client = Supabase.instance.client;
    final payload = item.payload;
    final bucket = (payload['bucket'] as String?) ?? 'leave-attachments';
    final fileName = (payload['fileName'] as String?) ?? 'file';
    final base64Data = (payload['base64Data'] as String?) ?? '';
    final contentType = payload['contentType'] as String?;
    final bytes = base64Decode(base64Data);
    final sanitizedName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath =
        'leaves/${DateTime.now().millisecondsSinceEpoch}_$sanitizedName';
    await client.storage
        .from(bucket)
        .uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType ?? 'application/octet-stream',
            upsert: true,
          ),
        );
  }

  Future<void> _enqueueQuietly(
    String table,
    Map<String, dynamic> payload, {
    bool knownAbsent = false,
  }) async {
    try {
      final entityId = _queueEntityId(table, payload);
      if (entityId.isEmpty) return;
      if (!knownAbsent) {
        final pending = await _queue.getPendingItems(limit: _queueLookupsLimit);
        final exists = pending.any(
          (item) => item.entityType == table && item.entityId == entityId,
        );
        if (exists) {
          _log('_enqueueQuietly SKIPPED ($table/$entityId): Already in queue');
          return;
        }
      }
      await _queue.enqueue(
        entityType: table,
        entityId: entityId,
        operation: payload['is_deleted'] == true
            ? SyncOperation.delete
            : SyncOperation.update,
        payload: payload,
      );
      _log('Enqueued item into retry queue: $table/$entityId');
    } catch (e, s) {
      _logError('Failed to enqueue sync item for table $table', e, s);
    }
  }

  String _queueEntityId(String table, Map<String, dynamic> payload) {
    final keyColumns = _compositeKeyColumns[table];
    if (keyColumns != null) {
      final keyValues = keyColumns.map((column) => payload[column]);
      if (keyValues.any((value) => value == null)) return '';
      return keyValues.join(':');
    }
    return payload['id']?.toString() ?? '';
  }

  // ===========================================================================
  // PULL: Supabase -> SQLite (Supabase is the source of truth)
  // ===========================================================================

  /// Pull order for the default full sync. Each table has its own tier so
  /// parent rows are committed before any child pull starts.
  static final List<List<String>> _pullAllTiers = <String>[
    'institutes',
    'departments',
    'academic_sessions',
    'classes',
    'users',
    'roles',
    'permissions',
    'role_permissions',
    'user_roles',
    'user_departments',
    'user_permission_overrides',
    'profiles',
    'teachers',
    'students',
    'parents',
    'subjects',
    'timetable_slots',
    'attendance_sessions',
    'attendance_records',
    'subject_chapters',
    'subject_topics',
    'scheduled_tests',
    'scheduled_test_topics',
    'test_results',
    'student_test_topic_assessments',
    'leave_requests',
    'lab_inventory',
    'notices',
  ].map((table) => <String>[table]).toList(growable: false);

  /// Login bootstrap uses the same dependency ordering, restricted to the
  /// profile and RBAC rows needed to hydrate the authenticated user.
  static final List<List<String>> _bootstrapTiers = <String>[
    'institutes',
    'departments',
    'users',
    'roles',
    'permissions',
    'role_permissions',
    'user_roles',
    'user_departments',
    'user_permission_overrides',
    'profiles',
  ].map((table) => <String>[table]).toList(growable: false);

  /// RBAC tables replicated from Supabase, pulled alongside the institute
  /// tables. Their local upserts/deletes run inside
  /// [PermissionService.withSyncBypass] so the sync writer is not blocked by
  /// the logged-in device user's (lack of) admin write grants — Supabase is
  /// the source of truth for RBAC data.
  static final Set<String> _rbacTables = <String>{
    'roles',
    'permissions',
    'role_permissions',
    'user_roles',
    'user_departments',
    'user_permission_overrides',
  };

  /// Pulls incremental changes from Supabase into SQLite for every table in
  /// the dependency tiers using per-table server-driven cursors stored in
  /// SQLite `sync_cursors` and deterministic paginated delta pulls.
  ///
  /// When [forceFull] is `true` (or a table has no cursor yet), that table is
  /// fully re-fetched in pages of [pullPageSize] rows ordered by
  /// `updated_at ASC, <tie-breaker> ASC`. A table's cursor only advances after
  /// every page pulls, parses, and commits with zero errors — never to the
  /// device clock.
  ///
  /// Local rows whose `sync_status == 'PENDING'` are never overwritten — they
  /// are left alone until `drainQueue()` pushes them. Remote rows with
  /// `is_deleted == true` are removed from the local cache unless the matching
  /// local row has unsynced pending changes.
  ///
  /// RBAC tables (`roles`, `permissions`, `role_permissions`, `user_roles`,
  /// `user_departments`) run inside [PermissionService.withSyncBypass] so
  /// remote admin changes persist regardless of the local user's write grants.
  /// When the pull completes, [onPullCompleted] fires exactly once with the
  /// set of tables that had at least 1 row inserted, updated, or deleted.
  /// When no rows changed, [onPullCompleted] is NOT invoked.
  Future<Set<String>> pullAll({bool forceFull = false}) {
    if (!_enabled) {
      _log('pullAll SKIPPED: SupabaseConfig.isReady is FALSE');
      return Future<Set<String>>.value(const <String>{});
    }
    // Single-flight guard: concurrent callers (e.g. login + dashboard refresh)
    // await the same pull cycle instead of firing duplicate HTTP requests.
    return _inFlightPull ??= _runPullAll(forceFull: forceFull)
        .whenComplete(() => _inFlightPull = null);
  }

  /// Pulls only the auth-bootstrap tables needed to verify a user on login:
  /// institutes, roles, permissions (tier 1), then departments,
  /// role_permissions, users, profiles, user_roles, user_departments (tier 2).
  /// Runs tiers sequentially with `Future.wait` within each tier so parent
  /// tables land before children. Does not fire [onPullCompleted] — the full
  /// [pullAll()] cycle handles that once inside the dashboard.
  Future<void> pullAuthBootstrap() {
    if (!_enabled) {
      _log('pullAuthBootstrap SKIPPED: SupabaseConfig.isReady is FALSE');
      return Future<void>.value();
    }
    // Single-flight guard: concurrent callers await the same bootstrap cycle.
    return _inFlightBootstrap ??= _runPullAuthBootstrap().whenComplete(
      () => _inFlightBootstrap = null,
    );
  }

  @visibleForTesting
  Future<Set<String>> pullAllForTesting({
    required SyncPageFetcher pageFetcher,
    bool forceFull = false,
    int pageSize = pullPageSize,
    List<List<String>>? tiers,
    String? instituteId,
    String? userId,
  }) => _runPullAll(
    forceFull: forceFull,
    pageFetcher: pageFetcher,
    pageSize: pageSize,
    tiers: tiers,
    instituteId: instituteId,
    userId: userId,
  );

  @visibleForTesting
  Future<void> pullAuthBootstrapForTesting({
    required SyncPageFetcher pageFetcher,
    int pageSize = pullPageSize,
    List<List<String>>? tiers,
    String? instituteId,
    String? userId,
  }) => _runPullAuthBootstrap(
    pageFetcher: pageFetcher,
    pageSize: pageSize,
    tiers: tiers,
    instituteId: instituteId,
    userId: userId,
  );

  static String _quotePostgrestValue(String value) {
    final escaped = value.replaceAll('\\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }

  /// Builds a strict keyset PostgREST `.or(...)` filter matching rows
  /// strictly after `(timestamp, lastId)` in `(updated_at ASC, orderColumns ASC)`
  /// order. Returns `null` when [lastId] is absent or malformed so the caller
  /// falls back to `.gt('updated_at', timestamp)`.
  static String? _buildKeysetOrFilter({
    required String table,
    required String timestamp,
    required String? lastId,
    required List<String> orderColumns,
  }) {
    if (lastId == null || lastId.isEmpty || orderColumns.isEmpty) {
      return null;
    }
    final quotedTs = _quotePostgrestValue(timestamp);
    if (orderColumns.length == 1) {
      final col = orderColumns.first;
      final quotedId = _quotePostgrestValue(lastId);
      return 'updated_at.gt.$quotedTs,'
          'and(updated_at.eq.$quotedTs,$col.gt.$quotedId)';
    }
    final parts = lastId.split(':');
    if (parts.length != orderColumns.length ||
        parts.any((part) => part.isEmpty)) {
      return null;
    }
    final clauses = <String>['updated_at.gt.$quotedTs'];
    for (var i = 0; i < orderColumns.length; i++) {
      final conditions = <String>['updated_at.eq.$quotedTs'];
      for (var j = 0; j < i; j++) {
        conditions.add(
          '${orderColumns[j]}.eq.${_quotePostgrestValue(parts[j])}',
        );
      }
      conditions.add('${orderColumns[i]}.gt.${_quotePostgrestValue(parts[i])}');
      clauses.add('and(${conditions.join(',')})');
    }
    return clauses.join(',');
  }

  static SyncCursor? _extractCursorForRow(
    String table,
    Map<String, dynamic> row,
  ) {
    final rawUpdatedAt = row['updated_at']?.toString().trim();
    if (rawUpdatedAt == null || rawUpdatedAt.isEmpty) return null;

    final orderColumns = _orderColumnsFor(table);
    final keyParts = <String>[];
    for (final column in orderColumns) {
      final raw = row[column]?.toString().trim();
      if (raw == null || raw.isEmpty) {
        return SyncCursor(lastServerUpdatedAt: rawUpdatedAt);
      }
      keyParts.add(raw);
    }
    return SyncCursor(
      lastServerUpdatedAt: rawUpdatedAt,
      lastId: keyParts.join(':'),
    );
  }

  static String _pullRowKey(String table, Map<String, dynamic> row) {
    final columns =
        _compositeKeyColumns[table] ??
        _pullTieBreakerColumns[table] ??
        <String>[_idColumns[table] ?? 'id'];
    return columns
        .map((column) => '$column=${row[column] ?? '<missing>'}')
        .join(', ');
  }

  static bool _isRecoverableRowApplyError(Object error) {
    if (error is! DatabaseException) return false;
    final message = error.toString().toLowerCase();
    return message.contains('constraint failed') ||
        message.contains('sqlite_constraint') ||
        message.contains('datatype mismatch') ||
        message.contains('type mismatch') ||
        message.contains('syntax error') ||
        message.contains('incomplete input') ||
        message.contains('unrecognized token');
  }

  static int _compareCursors(SyncCursor a, SyncCursor b) {
    final tsA = a.lastServerUpdatedAt ?? '';
    final tsB = b.lastServerUpdatedAt ?? '';
    final parsedA = DateTime.tryParse(tsA)?.toUtc();
    final parsedB = DateTime.tryParse(tsB)?.toUtc();
    final int tsCmp;
    if (parsedA != null && parsedB != null) {
      tsCmp = parsedA.compareTo(parsedB);
    } else {
      tsCmp = tsA.compareTo(tsB);
    }
    if (tsCmp != 0) return tsCmp;

    final idA = a.lastId ?? '';
    final idB = b.lastId ?? '';
    final partsA = idA.split(':');
    final partsB = idB.split(':');
    if (partsA.length == partsB.length) {
      for (var i = 0; i < partsA.length; i++) {
        final cmp = partsA[i].compareTo(partsB[i]);
        if (cmp != 0) return cmp;
      }
      return 0;
    }
    return idA.compareTo(idB);
  }

  Future<List<Map<String, dynamic>>> _fetchPageFromSupabase({
    required String table,
    required bool hasUpdatedAt,
    required SyncCursor? cursor,
    required int offset,
    required int pageSize,
    required List<String> orderColumns,
  }) async {
    dynamic query = Supabase.instance.client.from(table).select('*');

    if (hasUpdatedAt && cursor != null && !cursor.isEmpty) {
      final ts = cursor.lastServerUpdatedAt!;
      final orFilter = _buildKeysetOrFilter(
        table: table,
        timestamp: ts,
        lastId: cursor.lastId,
        orderColumns: orderColumns,
      );
      if (orFilter != null) {
        query = query.or(orFilter);
      } else {
        query = query.gt('updated_at', ts);
      }
    }

    if (hasUpdatedAt) {
      query = query.order('updated_at', ascending: true);
    }
    for (final column in orderColumns) {
      query = query.order(column, ascending: true);
    }

    final rows = await query.range(offset, offset + pageSize - 1);
    return (rows as List<dynamic>)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Set<String>> _pullTablesWithCursors({
    required List<List<String>> tiers,
    required bool forceFull,
    required SyncPageFetcher pageFetcher,
    required int pageSize,
    required String logPrefix,
    String? instituteId,
    String? userId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final resolvedInstituteId = _resolveInstituteId(instituteId);
    final resolvedUserId = _resolveUserId(userId);
    await _prepareCursorCache(
      db,
      instituteId: resolvedInstituteId,
      userId: resolvedUserId,
    );
    final changedTables = <String>{};

    /// Pulls every page for one table and commits its cursor after all pages
    /// are fetched. A row-level SQLite constraint/parse error is isolated and
    /// skipped; unexpected row failures keep the cursor at its old position.
    Future<void> pullTable(String table) async {
      final hasUpdatedAt = _tablesWithUpdatedAt.contains(table);
      final orderColumns = _orderColumnsFor(table);
      final startCursor = (!forceFull && hasUpdatedAt)
          ? _cursorCache[table]
          : null;

      var offset = 0;
      var totalRows = 0;
      var tableChanged = false;
      var cursorSafe = true;
      SyncCursor? maxCursor;
      final fetchSw = Stopwatch();
      final applySw = Stopwatch();

      while (true) {
        fetchSw.start();
        final rows = await pageFetcher(
          table: table,
          hasUpdatedAt: hasUpdatedAt,
          cursor: startCursor,
          offset: offset,
          pageSize: pageSize,
          orderColumns: orderColumns,
        );
        fetchSw.stop();

        if (rows.isEmpty) break;

        applySw.start();
        final remoteRows = rows
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false);
        SyncCursor? batchMaxCursor;
        if (hasUpdatedAt) {
          for (final remoteRow in remoteRows) {
            final candidate = _extractCursorForRow(table, remoteRow);
            if (candidate != null &&
                (batchMaxCursor == null ||
                    _compareCursors(candidate, batchMaxCursor) > 0)) {
              batchMaxCursor = candidate;
            }
          }
        }

        try {
          var batchChanged = false;
          await db.transaction((txn) async {
            for (final remoteRow in remoteRows) {
              if (await applyRemoteRow(txn, table, remoteRow)) {
                batchChanged = true;
              }
            }
          });
          if (batchChanged) {
            tableChanged = true;
            changedTables.add(table);
          }
        } catch (batchError, batchStack) {
          if (!_isRecoverableRowApplyError(batchError)) {
            Error.throwWithStackTrace(batchError, batchStack);
          }

          _log(
            'WARNING: batched apply for "$table" rolled back with SQLite error '
            '($batchError); retrying rows in isolated transactions',
          );
          for (final remoteRow in remoteRows) {
            try {
              final changed = await db.transaction<bool>(
                (txn) => applyRemoteRow(txn, table, remoteRow),
              );
              if (changed) {
                tableChanged = true;
                changedTables.add(table);
              }
            } catch (rowError, rowStack) {
              final key = _pullRowKey(table, remoteRow);
              _log(
                'WARNING: skipped "$table" row ($key); SQLite/apply error: '
                '$rowError',
              );
              if (!_isRecoverableRowApplyError(rowError)) {
                cursorSafe = false;
                _logError(
                  '$logPrefix unexpected row failure for "$table" ($key); '
                  'cursor will not advance',
                  rowError,
                  rowStack,
                );
              }
            }
          }
        }
        applySw.stop();

        totalRows += rows.length;
        if (cursorSafe &&
            batchMaxCursor != null &&
            (maxCursor == null ||
                _compareCursors(batchMaxCursor, maxCursor) > 0)) {
          maxCursor = batchMaxCursor;
        }

        // Stop paging once a batch returns fewer than pageSize rows.
        if (rows.length < pageSize) break;
        offset += rows.length;
      }

      if (tableChanged) {
        changedTables.add(table);
      }

      // Known poison rows are intentionally passed by the cursor after they
      // are individually isolated and logged. Unexpected apply errors keep
      // the previous cursor so they can be retried; fetch failures still leave
      // the cursor untouched. Never use DateTime.now().
      if (hasUpdatedAt && cursorSafe && maxCursor != null) {
        final previous = _cursorCache[table];
        if (previous == null || _compareCursors(maxCursor, previous) > 0) {
          await _saveCursor(
            db,
            instituteId: resolvedInstituteId,
            table: table,
            cursor: maxCursor,
          );
        }
      }

      _log(
        '$logPrefix: pulled $totalRows row(s) from "$table" '
        '(changed=$tableChanged, forceFull=$forceFull, '
        'hasUpdatedAt=$hasUpdatedAt, cursor=${_cursorCache[table]})',
      );
      _log(
        '[timing] $table: fetch=${fetchSw.elapsedMilliseconds}ms, '
        'apply=${applySw.elapsedMilliseconds}ms, rows=$totalRows',
      );
    }

    /// Runs [pullTable] for every table in [tier] concurrently, awaiting the
    /// whole tier before returning so the next (dependent) tier starts after
    /// all parents in this tier are applied.
    Future<void> pullTier(List<String> tier) async {
      await Future.wait(
        tier.map((table) async {
          try {
            if (_rbacTables.contains(table)) {
              // RBAC data is written with the sync bypass held: Supabase is the
              // source of truth, so remotely-pulled role/permission/assignment
              // rows are persisted even when the logged-in device user is a
              // teacher or student without admin write permissions. The bypass
              // flag is always reset in a `finally` block, so normal app writes
              // remain strictly fail-closed.
              await PermissionService.instance.withSyncBypass(
                () => pullTable(table),
              );
            } else {
              await pullTable(table);
            }
          } catch (e, s) {
            // Cursor is intentionally NOT advanced on failure so this table
            // retries from its previous committed cursor on the next sync.
            _logError('$logPrefix failed for table "$table"', e, s);
          }
        }),
      );
    }

    for (final tier in tiers) {
      await pullTier(tier);
    }

    _refreshLastSyncedFromCursorCache();
    return changedTables;
  }

  Future<void> _runPullAuthBootstrap({
    SyncPageFetcher? pageFetcher,
    int pageSize = pullPageSize,
    List<List<String>>? tiers,
    String? instituteId,
    String? userId,
  }) async {
    final totalSw = Stopwatch()..start();
    await _pullTablesWithCursors(
      tiers: tiers ?? _bootstrapTiers,
      forceFull: false,
      pageFetcher: pageFetcher ?? _fetchPageFromSupabase,
      pageSize: pageSize,
      logPrefix: 'pullAuthBootstrap',
      instituteId: instituteId,
      userId: userId,
    );
    totalSw.stop();
    _log(
      'pullAuthBootstrap: bootstrap pull complete in '
      '${totalSw.elapsedMilliseconds}ms (latestServerAt=$_lastSyncedAt)',
    );
  }

  Future<Set<String>> _runPullAll({
    bool forceFull = false,
    SyncPageFetcher? pageFetcher,
    int pageSize = pullPageSize,
    List<List<String>>? tiers,
    String? instituteId,
    String? userId,
  }) async {
    final totalSw = Stopwatch()..start();
    final changedTables = await _pullTablesWithCursors(
      tiers: tiers ?? _pullAllTiers,
      forceFull: forceFull,
      pageFetcher: pageFetcher ?? _fetchPageFromSupabase,
      pageSize: pageSize,
      logPrefix: 'pullAll',
      instituteId: instituteId,
      userId: userId,
    );
    totalSw.stop();
    _log(
      'pullAll: pull cycle complete in ${totalSw.elapsedMilliseconds}ms '
      '(changedTables=${changedTables.length}, latestServerAt=$_lastSyncedAt)',
    );

    // Notify stores ONLY when at least one row was actually inserted, updated,
    // or deleted in SQLite. When changedTables is empty, skip onPullCompleted
    // completely so zero SQLite reloads and zero UI rebuilds occur.
    if (changedTables.isNotEmpty && onPullCompleted != null) {
      try {
        await onPullCompleted!(Set<String>.unmodifiable(changedTables));
      } catch (e, s) {
        _logError('onPullCompleted callback threw', e, s);
      }
    }
    return changedTables;
  }

  /// Returns `true` when [incoming] differs from [existing] on any column it
  /// writes, or when [existing] is `null` (new row insert).
  bool _rowsDiffer(
    Map<String, dynamic>? existing,
    Map<String, dynamic> incoming,
  ) {
    if (existing == null) return true;
    for (final entry in incoming.entries) {
      final oldVal = existing[entry.key];
      final newVal = entry.value;
      if (oldVal == newVal) continue;
      if (oldVal is num && newVal is num && oldVal == newVal) continue;
      return true;
    }
    return false;
  }

  /// Returns `true` when [row] represents a remote soft-delete (`is_deleted`
  /// is `true` or `1`).
  bool isRemoteRowDeleted(Map<String, dynamic> row) {
    final raw = row['is_deleted'];
    return raw == true || raw == 1;
  }

  /// Applies a single remote row from Supabase into the local SQLite [db].
  ///
  /// Remote soft-deletes (`is_deleted == true`) delete the matching local row
  /// unless it has `sync_status == 'PENDING'`. Normal upserts are normalized
  /// and written with [ConflictAlgorithm.replace], again preserving any local
  /// row whose `sync_status == 'PENDING'`.
  ///
  /// Returns `true` when a row was actually inserted, updated, or deleted;
  /// returns `false` when the row was skipped or already identical locally.
  /// Public for testing.
  Future<bool> applyRemoteRow(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> remoteRow,
  ) async {
    if (isRemoteRowDeleted(remoteRow)) {
      if (await localRowIsPending(db, table, remoteRow)) {
        final id = remoteRow['id']?.toString() ?? '<no-id>';
        _log('pullAll SKIP $table/$id: local sync_status is PENDING');
        return false;
      }
      final deleted = await _deleteLocalRow(db, table, remoteRow);
      return deleted > 0;
    }

    final normalized = await normalizeRemoteRowForSqlite(db, table, remoteRow);

    // normalizeRemoteRowForSqlite returns null when a required NOT NULL
    // column (e.g. role_permissions.permission_code) cannot be resolved.
    if (normalized == null) {
      final id = remoteRow['id']?.toString() ?? '<no-id>';
      _log(
        'pullAll SKIP $table/$id: normalized row is null (missing required column)',
      );
      return false;
    }

    final existing = await _preserveLocalOnlyValues(
      db,
      table,
      remoteRow,
      normalized,
    );

    // Never clobber a locally-modified row that is still pending push.
    if (existing != null && existing['sync_status'] == 'PENDING') {
      final id = normalized['id']?.toString() ?? '<no-id>';
      _log('pullAll SKIP $table/$id: local sync_status is PENDING');
      return false;
    }
    if (existing == null && await localRowIsPending(db, table, normalized)) {
      final id = normalized['id']?.toString() ?? '<no-id>';
      _log('pullAll SKIP $table/$id: local sync_status is PENDING');
      return false;
    }

    if (!_rowsDiffer(existing, normalized)) {
      return false;
    }

    if (table == 'parents') {
      if (existing == null) {
        await db.insert(table, normalized);
      } else {
        normalized['id'] = existing['id'];
        await db.update(
          table,
          normalized,
          where: 'user_id = ? AND student_id = ?',
          whereArgs: [normalized['user_id'], normalized['student_id']],
        );
      }
    } else {
      await db.insert(
        table,
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    return true;
  }

  Future<Map<String, dynamic>?> _preserveLocalOnlyValues(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> remoteRow,
    Map<String, dynamic> normalized,
  ) async {
    final localColumns = await _getLocalColumnNames(db, table);
    String where;
    List<Object?> whereArgs;
    if (_compositeKeyColumns.containsKey(table)) {
      final keys = _compositeKeyColumns[table]!;
      if (keys.any((column) => remoteRow[column] == null)) return null;
      if (table == 'role_permissions') {
        final permissionRows = await db.query(
          'permissions',
          columns: <String>['code'],
          where: 'id = ?',
          whereArgs: <Object?>[remoteRow['permission_id']],
          limit: 1,
        );
        if (permissionRows.isEmpty) return null;
        where = 'role_id = ? AND permission_code = ?';
        whereArgs = <Object?>[
          remoteRow['role_id'],
          permissionRows.first['code'],
        ];
      } else {
        where = keys.map((column) => '$column = ?').join(' AND ');
        whereArgs = keys.map((column) => remoteRow[column]).toList();
      }
    } else if (remoteRow['id'] != null) {
      where = 'id = ?';
      whereArgs = <Object?>[remoteRow['id']];
    } else {
      return null;
    }

    final existingRows = await db.query(
      table,
      where: where,
      whereArgs: whereArgs,
      limit: 1,
    );
    final existing = existingRows.isEmpty ? null : existingRows.first;

    if (table == 'users') {
      normalized['password_hash'] = existing?['password_hash'] ?? '';
      normalized['is_default_password'] = existing?['is_default_password'] ?? 0;
    } else if (table == 'user_roles' && existing != null) {
      for (final column in <String>['assigned_at', 'assigned_by']) {
        if (localColumns.contains(column) &&
            !remoteRow.containsKey(column) &&
            existing[column] != null) {
          normalized[column] = existing[column];
        }
      }
    } else if (table == 'user_departments' &&
        localColumns.contains('created_at') &&
        existing != null &&
        existing['created_at'] != null) {
      normalized['created_at'] = existing['created_at'];
    } else if (table == 'parents' && existing != null) {
      normalized['id'] = existing['id'];
    }
    return existing;
  }

  /// Boolean flag columns that map to SQLite `INTEGER NOT NULL DEFAULT 0`.
  static const Set<String> boolDefaultZeroColumns = <String>{
    'is_deleted',
    'is_custom',
    'is_pinned',
    'is_lab',
    'is_covered',
    'is_current',
    'is_suspended',
    'is_default_password',
    'is_institute_wide',
  };

  /// Boolean flag columns that map to SQLite `INTEGER NOT NULL DEFAULT 1`.
  static const Set<String> boolDefaultOneColumns = <String>{'is_active'};

  /// Per-table fallback defaults for local `NOT NULL` columns when a remote
  /// payload omits them or supplies `null` (e.g. `attendance_sessions`
  /// nullable FKs in Supabase vs `NOT NULL DEFAULT ''` in SQLite).
  static const Map<String, Map<String, Object>> tableDefaults =
      <String, Map<String, Object>>{
        'notices': <String, Object>{
          'title': '',
          'body': '',
          'published_by': '',
        },
        'timetable_slots': <String, Object>{
          'room_name': '',
          'start_time': '',
          'end_time': '',
        },
        'subject_chapters': <String, Object>{'title': '', 'chapter_number': 0},
        'subject_topics': <String, Object>{'title': '', 'topic_order': 0},
        'scheduled_tests': <String, Object>{
          'title': '',
          'test_type': 'class_test',
          'test_date': '',
          'status': 'scheduled',
        },
        'test_results': <String, Object>{'is_absent': 0},
        'student_test_topic_assessments': <String, Object>{
          'readiness_level': 'needs_attention',
        },
        'attendance_sessions': <String, Object>{
          'subject_code': '',
          'department_id': '',
          'faculty_id': '',
          'academic_session_id': '',
          'year': '',
          'remarks': '',
        },
        'leave_requests': <String, Object>{
          'requester_name': '',
          'leave_type': '',
          'reason': '',
          'status': 'pending',
        },
        'lab_inventory': <String, Object>{
          'item_name': '',
          'department_id': '',
          'category': 'HARDWARE_EQUIPMENT',
          'current_stock': 0.0,
          'unit': 'pcs',
          'reorder_level': 0.0,
        },
      };

  /// Strips Supabase-only columns, coerces PostgreSQL bools to SQLite ints,
  /// applies safe defaults for missing/null NOT NULL columns, injects sync
  /// bookkeeping, and derives deterministic IDs for composite-key join tables.
  /// Only columns that exist locally are kept.
  /// Returns `null` for `role_permissions` rows whose `permission_code` cannot
  /// be resolved (e.g. missing `permission_id` or unknown permission), so the
  /// caller can skip the upsert and avoid a NOT NULL constraint error.
  /// Public for testing.
  Future<Map<String, dynamic>?> normalizeRemoteRowForSqlite(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> remoteRow,
  ) async {
    final localColumns = await _getLocalColumnNames(db, table);
    final normalized = <String, dynamic>{};

    // Map Supabase role_permissions.permission_id -> local permission_code.
    if (table == 'role_permissions') {
      final permissionId = remoteRow['permission_id'];
      if (permissionId != null) {
        final perms = await db.query(
          'permissions',
          columns: ['code'],
          where: 'id = ?',
          whereArgs: [permissionId],
          limit: 1,
        );
        if (perms.isNotEmpty) {
          normalized['permission_code'] = perms.first['code'] as String?;
        }
      }
      // If permission_code could not be resolved, skip this row entirely —
      // the local column is NOT NULL and we cannot insert without it.
      final permissionCode = normalized['permission_code'];
      if (permissionCode == null || permissionCode.toString().isEmpty) {
        return null;
      }
    }

    for (final entry in remoteRow.entries) {
      final col = entry.key;
      if (!localColumns.contains(col)) {
        // Drop Supabase-only columns (e.g. local_id) not present in SQLite.
        continue;
      }
      var value = entry.value;
      // Coerce PostgreSQL bool (true/false) to SQLite int (1/0).
      if (value is bool) {
        value = value ? 1 : 0;
      } else if (value is DateTime) {
        value = value.toUtc().toIso8601String();
      }
      normalized[col] = value;
    }

    // Ensure boolean flag columns present in SQLite never remain null.
    for (final col in boolDefaultZeroColumns) {
      if (localColumns.contains(col) && normalized[col] == null) {
        normalized[col] = 0;
      }
    }
    for (final col in boolDefaultOneColumns) {
      if (localColumns.contains(col) && normalized[col] == null) {
        normalized[col] = 1;
      }
    }

    // Ensure required timestamps are populated when omitted or null remotely.
    final nowIso = DateTime.now().toUtc().toIso8601String();
    if (localColumns.contains('created_at') &&
        normalized['created_at'] == null) {
      normalized['created_at'] = normalized['updated_at'] ?? nowIso;
    }
    if (localColumns.contains('updated_at') &&
        normalized['updated_at'] == null) {
      normalized['updated_at'] = normalized['created_at'] ?? nowIso;
    }

    // Ensure institute_id has a valid fallback when omitted or null.
    if (localColumns.contains('institute_id') &&
        (normalized['institute_id'] == null ||
            normalized['institute_id'].toString().isEmpty)) {
      normalized['institute_id'] = AppConstants.defaultInstituteId;
    }

    // Apply per-table defaults for NOT NULL columns when missing or null.
    final defaults = tableDefaults[table];
    if (defaults != null) {
      for (final entry in defaults.entries) {
        if (localColumns.contains(entry.key) && normalized[entry.key] == null) {
          normalized[entry.key] = entry.value;
        }
      }
    }

    // Deterministic IDs for composite-key join tables so the same assignment
    // resolves to the same ID on every device.
    if (table == 'user_roles' && localColumns.contains('id')) {
      final userId = remoteRow['user_id'];
      final roleId = remoteRow['role_id'];
      if (userId != null && roleId != null) {
        normalized['id'] = UuidUtils.deterministic(
          'user_roles',
          '${userId}_$roleId',
        );
      }
    } else if (table == 'user_departments' && localColumns.contains('id')) {
      final userId = remoteRow['user_id'];
      final departmentId = remoteRow['department_id'];
      if (userId != null && departmentId != null) {
        normalized['id'] = UuidUtils.deterministic(
          'user_departments',
          '${userId}_$departmentId',
        );
      }
    }

    // Inject sync bookkeeping columns when they exist locally.
    if (localColumns.contains('sync_status')) {
      normalized['sync_status'] = 'SYNCED';
    }
    if (localColumns.contains('is_synced')) {
      normalized['is_synced'] = 1;
    }

    return normalized;
  }

  /// Clears cached `PRAGMA table_info` column metadata (for tests / DB reopen).
  @visibleForTesting
  void clearLocalColumnCacheForTesting() {
    _localColumnCache.clear();
    _localColumnCacheDb = null;
  }

  /// Exposes [_getLocalColumnNames] for unit testing.
  @visibleForTesting
  Future<Set<String>> getLocalColumnNamesForTesting(
    DatabaseExecutor db,
    String table,
  ) => _getLocalColumnNames(db, table);

  /// Returns the set of column names for [table] in the local SQLite database.
  /// Results are cached in memory keyed by table name so `PRAGMA table_info`
  /// executes at most once per table per database instance.
  Future<Set<String>> _getLocalColumnNames(
    DatabaseExecutor db,
    String table,
  ) async {
    if (db is Database && !identical(_localColumnCacheDb?.target, db)) {
      _localColumnCache.clear();
      _localColumnCacheDb = WeakReference<Database>(db);
    }
    final cached = _localColumnCache[table];
    if (cached != null) return cached;
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final columns = info.map((row) => row['name'] as String).toSet();
    _localColumnCache[table] = columns;
    return columns;
  }

  /// Returns true when an existing local row identified by [row] has
  /// `sync_status == 'PENDING'`, meaning it has local changes that have not
  /// yet been pushed to Supabase and must not be overwritten by a pull.
  /// Public for testing.
  Future<bool> localRowIsPending(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> row,
  ) async {
    String where;
    List<Object?> whereArgs;
    if (table == 'role_permissions') {
      where = 'role_id = ? AND permission_code = ?';
      whereArgs = <Object?>[row['role_id'], row['permission_code']];
    } else if (table == 'user_roles') {
      where = 'user_id = ? AND role_id = ?';
      whereArgs = <Object?>[row['user_id'], row['role_id']];
    } else if (table == 'user_departments') {
      where = 'user_id = ? AND department_id = ?';
      whereArgs = <Object?>[row['user_id'], row['department_id']];
    } else if (row.containsKey('id') && row['id'] != null) {
      where = 'id = ?';
      whereArgs = <Object?>[row['id']];
    } else {
      return false; // Cannot identify the local row; safe to overwrite.
    }

    final existing = await db.query(
      table,
      where: where,
      whereArgs: whereArgs,
      limit: 1,
    );
    if (existing.isEmpty) return false;
    return existing.first['sync_status'] == 'PENDING';
  }

  /// Deletes the local row(s) matching [remoteRow] for [table] when Supabase
  /// soft-deletes the row (`is_deleted == true`). Composite-key join tables
  /// are matched on their natural keys; all other tables on `id`. Returns the
  /// number of rows deleted.
  Future<int> _deleteLocalRow(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> remoteRow,
  ) async {
    int deleted;
    if (table == 'role_permissions') {
      final roleId = remoteRow['role_id'];
      final permissionId = remoteRow['permission_id'];
      if (roleId == null || permissionId == null) {
        _log(
          'pullAll DELETE $table: cannot identify row (missing role_id/permission_id)',
        );
        return 0;
      }
      deleted = await db.delete(
        table,
        where: 'role_id = ? AND permission_code IN (SELECT code FROM permissions WHERE id = ?)',
        whereArgs: <Object?>[roleId, permissionId],
      );
    } else if (table == 'user_roles') {
      final userId = remoteRow['user_id'];
      final roleId = remoteRow['role_id'];
      if (userId == null || roleId == null) {
        _log(
          'pullAll DELETE $table: cannot identify row (missing user_id/role_id)',
        );
        return 0;
      }
      deleted = await db.delete(
        table,
        where: 'user_id = ? AND role_id = ?',
        whereArgs: <Object?>[userId, roleId],
      );
    } else if (table == 'user_departments') {
      final userId = remoteRow['user_id'];
      final departmentId = remoteRow['department_id'];
      if (userId == null || departmentId == null) {
        _log(
          'pullAll DELETE $table: cannot identify row (missing user_id/department_id)',
        );
        return 0;
      }
      deleted = await db.delete(
        table,
        where: 'user_id = ? AND department_id = ?',
        whereArgs: <Object?>[userId, departmentId],
      );
    } else if (table == 'parents') {
      final userId = remoteRow['user_id'];
      final studentId = remoteRow['student_id'];
      if (userId == null || studentId == null) {
        _log(
          'pullAll DELETE $table: cannot identify row (missing user_id/student_id)',
        );
        return 0;
      }
      deleted = await db.delete(
        table,
        where: 'user_id = ? AND student_id = ?',
        whereArgs: <Object?>[userId, studentId],
      );
    } else {
      final id = remoteRow['id'];
      if (id == null) {
        _log('pullAll DELETE $table: cannot identify row (missing id)');
        return 0;
      }
      deleted = await db.delete(
        table,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    }
    if (deleted > 0) {
      _log(
        'pullAll: replicated soft-delete locally for $table ($deleted row(s) removed)',
      );
    }
    return deleted;
  }
}

/// Resolved tenant + identity context for the current Supabase session.
/// `institute_id` is read from `public.profiles` (bound to auth.users.id) so
/// a client can never forge a tenant id.
class _TenantContext {
  const _TenantContext({
    required this.userId,
    required this.instituteId,
    required this.role,
  });

  final String userId;
  final String instituteId;
  final String role;
}
