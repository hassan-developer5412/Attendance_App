import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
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
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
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

  /// Supabase is not configured or not initialized (offline-only mode).
  offline,

  /// The last cycle failed; see [SyncService.lastError].
  error,
}

typedef _SyncRowConverter = FutureOr<Map<String, dynamic>> Function(
  Map<String, dynamic> row,
);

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
  Timer? _timer;
  bool _flushing = false;

  /// Lifecycle state of the sync engine, exposed reactively so the UI can
  /// render a live badge without polling the database.
  SyncState _state = SupabaseConfig.isReady
      ? SyncState.idle
      : SyncState.offline;

  /// Queue rows awaiting push (PENDING, including items in backoff).
  int _pendingCount = 0;

  /// Permanently failed (quarantined) queue rows.
  int _failedCount = 0;

  /// Timestamp of the most recent successful pull cycle, persisted locally
  /// so repeat logins can delta-pull only changed rows.
  DateTime? _lastSyncedAt;

  /// Safety overlap subtracted from the cursor to avoid clock-skew misses.
  /// A 5-second buffer ensures we don't miss rows that were updated between
  /// the Supabase server clock and the local device clock.
  static const Duration _safetyOverlap = Duration(seconds: 5);

  /// Single SharedPreferences key for the global [`_lastSyncedAt`] watermark.
  /// Persisted so repeat logins can delta-pull only changed rows instead of
  /// re-fetching entire tables.
  static const String _prefsLastSyncedKey = 'last_synced_at';

  /// Tables confirmed to have an `updated_at` column (mirrors Supabase schema).
  /// Tables not in this set (e.g. `institutes`, `profiles`,
  /// `role_permissions`, `scheduled_test_topics`, `user_departments`) always do
  /// a full pull because they lack an `updated_at` column.
  static const Set<String> _tablesWithUpdatedAt = <String>{
    'academic_sessions',
    'roles',
    'permissions',
    'departments',
    'users',
    'user_roles',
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

  /// Error captured during the last failed sync cycle, if any.
  Object? _lastError;

  /// Coalesces concurrent count-refresh passes.
  bool _countsRefreshing = false;

  /// In-flight pull cycle, if any. Concurrent callers of [pullAll] await the
  /// same cycle instead of firing duplicate HTTP requests (single-flight).
  Future<void>? _inFlightPull;

  /// Master gate: never touch `Supabase.instance` (it asserts) unless the
  /// app configured credentials AND `Supabase.initialize()` succeeded.
  bool get _enabled => SupabaseConfig.isReady;

  /// Public read-only view of whether Supabase is configured and initialized.
  bool get isEnabled => _enabled;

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

  /// Callback fired after [pullAll] writes remote changes into SQLite.
  /// Stores subscribe to this to reload their in-memory state from the local
  /// database so the UI reflects the canonical (Supabase-synced) data.
  Future<void> Function()? onPullCompleted;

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
        'parents': <String>['user_id', 'student_id'],
      };

  static const Map<String, String> _upsertConflictColumns = <String, String>{
    'role_permissions': 'role_id,permission_id',
    'user_roles': 'user_id,role_id',
    'user_departments': 'user_id,department_id',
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
    return <String, dynamic>{
      ...user.toSupabaseJson(),
      'roll_no': row['roll_no'],
      'photo_path': row['photo_path'],
      'institute_id': row['institute_id'],
      'is_deleted': _asBool(row['is_deleted']),
      'is_suspended': _asBool(row['is_suspended']),
    };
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
    payload['photo_path'] = row['photo_path'];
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

  /// Fire-and-forget push of the local row identified by
  /// ([idColumn], [idValue]) in [table].
  void schedulePush(
    String table, {
    required String idColumn,
    required Object? idValue,
  }) {
    if (!_enabled) {
      _log(
        'schedulePush SKIPPED ($table/$idValue): SupabaseConfig.isReady is FALSE',
      );
      return;
    }
    if (idValue == null) {
      _log('schedulePush SKIPPED ($table): idValue is null');
      return;
    }
    _log('schedulePush TRIGGERED for table "$table" ($idColumn =$idValue)');
    unawaited(_pushLocalRow(table, idColumn, idValue));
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
  /// If offline or upload fails, gracefully queues the upload into `sync_queue`
  /// and returns a queued placeholder URI.
  Future<String?> uploadAttachment({
    required String fileName,
    required List<int> bytes,
    String bucket = 'leave-attachments',
    String? contentType,
  }) async {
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
  Future<void> queueStorageUpload({
    required String bucket,
    required String fileName,
    required List<int> bytes,
    String? contentType,
  }) async {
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

  /// Starts the periodic background flush. Idempotent; no-op when not enabled.
  /// Each cycle pushes pending local rows to Supabase (`_drainQueue`) then pulls
  /// remote changes down into SQLite (`pullAll`), making Supabase the source of
  /// truth while SQLite remains the offline cache.
  Future<void> start() async {
    if (!_enabled) {
      _log('start() SKIPPED: SupabaseConfig.isReady is FALSE');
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
    _setState(SyncState.syncing);
    try {
      await _drainQueue();
      await pullAll();
      if (_state != SyncState.error) _setState(SyncState.idle);
      unawaited(_refreshCounts());
    } catch (e, s) {
      _logError('Initial sync cycle failed', e, s);
      _setError(e);
      _setState(SyncState.error);
    }
    _timer = Timer.periodic(flushInterval, (_) async {
      _setState(SyncState.syncing);
      try {
        await _drainQueue();
        await pullAll();
        if (_state != SyncState.error) _setState(SyncState.idle);
        unawaited(_refreshCounts());
      } catch (e, s) {
        _logError('Background sync cycle failed', e, s);
        _setError(e);
        _setState(SyncState.error);
      }
    });
  }

  /// Stops the periodic flush (used by tests / shutdown).
  void stop() {
    if (_timer != null) {
      _log('Stopping background sync timer');
      _timer?.cancel();
      _timer = null;
    }
  }

  void _setState(SyncState state) {
    if (_state == state) return;
    _state = state;
    notifyListeners();
  }

  void _setError(Object? error) {
    if (_lastError == error) return;
    _lastError = error;
    notifyListeners();
  }

  void _setLastSynced(DateTime? time) {
    if (_lastSyncedAt == time) return;
    _lastSyncedAt = time;
    notifyListeners();
  }

  /// Loads [_lastSyncedAt] from SharedPreferences on first use so it survives
  /// restarts and repeat logins. No-op once loaded.
  Future<void> _ensureLastSyncedLoaded() async {
    if (_lastSyncedAt != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final iso = prefs.getString(_prefsLastSyncedKey);
      if (iso != null && iso.isNotEmpty) {
        final parsed = DateTime.tryParse(iso);
        if (parsed != null) {
          _lastSyncedAt = parsed;
          _log('Loaded persisted lastSyncedAt: $_lastSyncedAt');
        }
      }
    } catch (e) {
      _log('Failed to load lastSyncedAt from SharedPreferences: $e');
    }
  }

  /// Refreshes [pendingCount] and [failedCount] from [SyncQueueRepository].
  /// Overlapping calls are coalesced so call sites can fire and forget.
  Future<void> _refreshCounts() async {
    if (_countsRefreshing) return;
    _countsRefreshing = true;
    try {
      final pending = await _queue.getPendingCount();
      final failed = await _queue.getQuarantinedCount();
      var changed = false;
      if (pending != _pendingCount) {
        _pendingCount = pending;
        changed = true;
      }
      if (failed != _failedCount) {
        _failedCount = failed;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (e) {
      _log('Refreshing sync counts failed: $e');
    } finally {
      _countsRefreshing = false;
    }
  }

  /// Manual push/pull triggered from the UI: top up `sync_queue` from unsynced
  /// local rows, drain it to Supabase, then pull remote changes into SQLite.
  Future<void> syncNow() async {
    if (!_enabled) {
      _log('syncNow SKIPPED: Supabase is not ready');
      _setState(SyncState.offline);
      return;
    }
    if (_flushing) {
      _log('syncNow SKIPPED: A flush cycle is already in progress');
      return;
    }
    _flushing = true;
    _cachedTenantContext = null;
    _setState(SyncState.syncing);
    _setError(null);
    try {
      await _enqueueUnsyncedRows();
      await _drainQueue();
      await pullAll();
    } catch (e, s) {
      _logError('syncNow failed', e, s);
      _setError(e);
      _setState(SyncState.error);
    } finally {
      _flushing = false;
      if (_state != SyncState.error) _setState(SyncState.idle);
      unawaited(_refreshCounts());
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
  /// then drain the queue. Safe to call at any time; no-op when not enabled.
  Future<void> flushSyncQueue() async {
    if (!_enabled) {
      _log('flushSyncQueue SKIPPED: SupabaseConfig.isReady is FALSE');
      return;
    }
    if (_flushing) {
      _log('flushSyncQueue SKIPPED: A flush cycle is already in progress');
      return;
    }
    _flushing = true;
    _cachedTenantContext =
        null; // re-resolve tenant from the authenticated profile each cycle
    _setState(SyncState.syncing);
    _setError(null);
    final stopwatch = Stopwatch()..start();
    _log('>>> FLUSH SYNC QUEUE CYCLE STARTED <<<');
    try {
      await _enqueueUnsyncedRows();
      await _drainQueue();
      _log(
        '<<< FLUSH SYNC QUEUE CYCLE COMPLETED in ${stopwatch.elapsedMilliseconds}ms >>>',
      );
    } catch (e, s) {
      _logError('Flush cycle encountered an unhandled error', e, s);
      _setError(e);
      _setState(SyncState.error);
    } finally {
      _flushing = false;
      if (_state != SyncState.error) _setState(SyncState.idle);
      unawaited(_refreshCounts());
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
    unawaited(_refreshCounts());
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
    unawaited(_refreshCounts());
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
    )? remoteFetcher,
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
          _log('_reconcileRejectedRow SKIPPED: SupabaseConfig.isReady is FALSE');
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
        await onPullCompleted!();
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

  /// Foreign-key dependency tiers for pulling tables from Supabase.
  ///
  /// Tables within a tier are pulled concurrently with `Future.wait`; tiers
  /// run sequentially so parent tables land before their children. Per-table
  /// errors are caught and logged so one failed table never aborts a tier.
  ///
  /// Tier 1 (independent): institutes, roles, permissions, academic_sessions
  /// Tier 2 (depends on Tier 1): departments, role_permissions, users,
  ///   profiles, user_roles, user_departments
  /// Tier 3 (remaining pulled tables): classes, subject_chapters,
  ///   scheduled_test_topics, test_results, student_test_topic_assessments,
  ///   attendance_records, leave_requests, lab_inventory, notices
  /// Tier 4 (Tier 3 tables that depend on another Tier 3 table): teachers,
  ///   students, subjects, subject_topics, scheduled_tests, attendance_sessions,
  ///   timetable_slots
  static final List<String> _pullTier1 = <String>[
    'institutes',
    'roles',
    'permissions',
    'academic_sessions',
  ];

  static final List<String> _pullTier2 = <String>[
    'departments',
    'role_permissions',
    'users',
    'profiles',
    'user_roles',
    'user_departments',
  ];

  static final List<String> _pullTier3 = <String>[
    'classes',
    'subject_chapters',
    'scheduled_test_topics',
    'test_results',
    'student_test_topic_assessments',
    'attendance_records',
    'leave_requests',
    'lab_inventory',
    'notices',
  ];

  static final List<String> _pullTier4 = <String>[
    'teachers',
    'students',
    'subjects',
    'subject_topics',
    'scheduled_tests',
    'attendance_sessions',
    'timetable_slots',
  ];

  static final List<String> _pullTier5 = <String>['parents'];

  /// Tables pulled during login bootstrap — only the data needed to verify a
  /// user and hydrate RBAC grants. Tier 1 (independent) then Tier 2 (depends
  /// on Tier 1), each tier pulled concurrently with `Future.wait`.
  static final List<String> _bootstrapTier1 = <String>[
    'institutes',
    'roles',
    'permissions',
  ];

  static final List<String> _bootstrapTier2 = <String>[
    'departments',
    'role_permissions',
    'users',
    'profiles',
    'user_roles',
    'user_departments',
  ];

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
  };

  /// Pulls incremental changes from Supabase into SQLite for every table in
  /// the dependency tiers. Per-table `last_synced_at` timestamps are tracked
  /// in SharedPreferences so only rows with `updated_at` newer than the last
  /// sync are fetched. Local rows whose `sync_status == 'PENDING'` are never
  /// overwritten — they are left alone until `drainQueue()` pushes them.
  /// Remote rows with `is_deleted == true` are removed from the local cache
  /// (soft-deletes are replicated as deletions) unless the matching local row
  /// has unsynced pending changes, in which case the local row wins.
  ///
  /// RBAC tables (`roles`, `permissions`, `role_permissions`, `user_roles`,
  /// `user_departments`) are pulled alongside the institute tables. Their
  /// local writes run inside [PermissionService.withSyncBypass] so remote
  /// admin changes can be persisted even when the logged-in device user is a
  /// teacher or student without admin write permissions. When the pull
  /// completes, [onPullCompleted] fires exactly once so stores (e.g.
  /// `RBACStore` via `rbacStore.refresh()` in `main.dart`) reload from SQLite
  /// and newly granted or revoked roles/permissions take effect immediately
  /// without a logout.
  /// Pulls incremental changes from Supabase into SQLite for every table in
  /// the dependency tiers. When [forceFull] is `true` (or no valid
  /// `lastSyncedAt` exists yet), every table is fully re-fetched. Otherwise
  /// tables with an `updated_at` column are delta-pulled using the persisted
  /// `lastSyncedAt` watermark minus a small safety overlap.
  Future<void> pullAll({bool forceFull = false}) {
    if (!_enabled) {
      _log('pullAll SKIPPED: SupabaseConfig.isReady is FALSE');
      return Future<void>.value();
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
    return _inFlightPull ??= _runPullAuthBootstrap().whenComplete(
      () => _inFlightPull = null,
    );
  }

  Future<void> _runPullAuthBootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    final totalSw = Stopwatch()..start();
    await _ensureLastSyncedLoaded();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc().toIso8601String();

    /// Pulls one table: watermark → fetch → apply each row → advance watermark.
    /// Pulls one table: watermark → fetch → apply rows in a single transaction.
    Future<void> pullTable(String table) async {
      final lastSynced = prefs.getString('last_synced_at_$table');
      final hasUpdatedAt = _tablesWithUpdatedAt.contains(table);
      var builder = Supabase.instance.client.from(table).select('*');
      if (lastSynced != null && lastSynced.isNotEmpty) {
        final watermarkColumn = table == 'scheduled_test_topics'
            ? 'created_at'
            : 'updated_at';
        builder = builder.gt(watermarkColumn, lastSynced);
      }
      if (hasUpdatedAt && _lastSyncedAt != null) {
        final cursorIso = (_lastSyncedAt!.subtract(_safetyOverlap))
            .toUtc()
            .toIso8601String();
        builder = builder.gte('updated_at', cursorIso);
      }

      final fetchSw = Stopwatch()..start();
      final rows = await builder;
      _log(
        'pullAuthBootstrap: fetched ${rows.length} row(s) from "$table" '
        '(last_synced_at=$lastSynced)',
      );
      fetchSw.stop();

      for (final remoteRow in rows) {
        await applyRemoteRow(db, table, Map<String, dynamic>.from(remoteRow));
      }
      final applySw = Stopwatch()..start();
      if (rows.isNotEmpty) {
        await db.transaction((txn) async {
          for (final remoteRow in rows) {
            await applyRemoteRow(
              txn,
              table,
              Map<String, dynamic>.from(remoteRow),
            );
          }
        });
      }
      applySw.stop();

      // Advance the watermark only after this table's rows are applied.
      await prefs.setString('last_synced_at_$table', now);
      _log(
        '[timing] $table: fetch=${fetchSw.elapsedMilliseconds}ms, '
        'apply=${applySw.elapsedMilliseconds}ms, rows=${rows.length}',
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
              await PermissionService.instance.withSyncBypass(
                () => pullTable(table),
              );
            } else {
              await pullTable(table);
            }
          } catch (e, s) {
            _logError('pullAuthBootstrap failed for table "$table"', e, s);
          }
        }),
      );
    }

    // Tier 1 (independent) — no FK dependency on other pulled tables.
    await pullTier(_bootstrapTier1);
    // Tier 2 — depends on Tier 1.
    await pullTier(_bootstrapTier2);

    _log('pullAuthBootstrap: bootstrap pull complete (watermark=$now)');
    totalSw.stop();
    _log(
      'pullAuthBootstrap: bootstrap pull complete in '
      '${totalSw.elapsedMilliseconds}ms (watermark=$_lastSyncedAt)',
    );
  }

  Future<void> _runPullAll({bool forceFull = false}) async {
    final totalSw = Stopwatch()..start();
    await _ensureLastSyncedLoaded();
    final prefs = await SharedPreferences.getInstance();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toUtc();

    /// Pulls one table: watermark → fetch → apply each row → advance watermark.
    /// Pulls one table: watermark → fetch → apply rows in a single transaction.
    /// When [forceFull] is true, the table has no `updated_at` column, or no
    /// valid `lastSyncedAt` exists yet, a full pull is performed for that table.
    /// Otherwise the query is filtered with `.gte('updated_at', cursorIso)` where
    /// `cursorIso` is `lastSyncedAt` minus the 5-second safety overlap.
    Future<void> pullTable(String table) async {
      final hasUpdatedAt = _tablesWithUpdatedAt.contains(table);
      var builder = Supabase.instance.client.from(table).select('*');

      if (!forceFull && hasUpdatedAt && _lastSyncedAt != null) {
        final cursorIso = (_lastSyncedAt!.subtract(_safetyOverlap))
            .toUtc()
            .toIso8601String();
        builder = builder.gte('updated_at', cursorIso);
      }

      final fetchSw = Stopwatch()..start();
      final rows = await builder;
      _log(
        'pullAll: fetched ${rows.length} row(s) from "$table" '
        '(forceFull=$forceFull, hasUpdatedAt=$hasUpdatedAt)',
      );
      fetchSw.stop();

      for (final remoteRow in rows) {
        await applyRemoteRow(db, table, Map<String, dynamic>.from(remoteRow));
      }
      final applySw = Stopwatch()..start();
      if (rows.isNotEmpty) {
        await db.transaction((txn) async {
          for (final remoteRow in rows) {
            await applyRemoteRow(
              txn,
              table,
              Map<String, dynamic>.from(remoteRow),
            );
          }
        });
      }
      applySw.stop();

      _log(
        '[timing] $table: fetch=${fetchSw.elapsedMilliseconds}ms, '
        'apply=${applySw.elapsedMilliseconds}ms, rows=${rows.length}',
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
            _logError('pullAll failed for table "$table"', e, s);
          }
        }),
      );
    }

    // Tier 1 (independent) — no FK dependency on other pulled tables.
    await pullTier(_pullTier1);
    // Tier 2 — depends on Tier 1.
    await pullTier(_pullTier2);
    // Tier 3 — remaining pulled tables.
    await pullTier(_pullTier3);
    // Tier 4 — Tier 3 tables that depend on another Tier 3 table.
    await pullTier(_pullTier4);
    // Tier 5 — parent links depend on both pulled users and students.
    await pullTier(_pullTier5);

    _log('pullAll: pull cycle complete (watermark=$now)');
    totalSw.stop();
    _log(
      'pullAll: pull cycle complete in ${totalSw.elapsedMilliseconds}ms '
      '(watermark=$now)',
    );

    // Only advance and persist lastSyncedAt if the pull cycle succeeds without
    // throwing. Individual table errors are caught inside pullTier, so reaching
    // this point means the cycle completed.
    _setLastSynced(now);
    await prefs.setString(_prefsLastSyncedKey, now.toIso8601String());

    // Notify stores so they can reload from SQLite now that Supabase data has
    // been written into the local cache. RBAC tables are included in the pull
    // tiers, so the store reload picks up newly granted or revoked
    // roles/permissions immediately.
    if (onPullCompleted != null) {
      try {
        await onPullCompleted!();
      } catch (e, s) {
        _logError('onPullCompleted callback threw', e, s);
      }
    }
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
  /// Public for testing.
  Future<void> applyRemoteRow(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> remoteRow,
  ) async {
    if (isRemoteRowDeleted(remoteRow)) {
      if (await localRowIsPending(db, table, remoteRow)) {
        final id = remoteRow['id']?.toString() ?? '<no-id>';
        _log('pullAll SKIP $table/$id: local sync_status is PENDING');
        return;
      }
      await _deleteLocalRow(db, table, remoteRow);
      return;
    }

    final normalized = await normalizeRemoteRowForSqlite(db, table, remoteRow);

    // normalizeRemoteRowForSqlite returns null when a required NOT NULL
    // column (e.g. role_permissions.permission_code) cannot be resolved.
    if (normalized == null) {
      final id = remoteRow['id']?.toString() ?? '<no-id>';
      _log(
        'pullAll SKIP $table/$id: normalized row is null (missing required column)',
      );
      return;
    }

    await _preserveLocalOnlyValues(db, table, remoteRow, normalized);

    // Never clobber a locally-modified row that is still pending push.
    if (await localRowIsPending(db, table, normalized)) {
      final id = normalized['id']?.toString() ?? '<no-id>';
      _log('pullAll SKIP $table/$id: local sync_status is PENDING');
      return;
    }

    if (table == 'parents') {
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
  }

  Future<void> _preserveLocalOnlyValues(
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
      if (keys.any((column) => remoteRow[column] == null)) return;
      if (table == 'role_permissions') {
        final permissionRows = await db.query(
          'permissions',
          columns: <String>['code'],
          where: 'id = ?',
          whereArgs: <Object?>[remoteRow['permission_id']],
          limit: 1,
        );
        if (permissionRows.isEmpty) return;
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
      return;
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

  /// Returns the set of column names for [table] in the local SQLite database.
  Future<Set<String>> _getLocalColumnNames(
    DatabaseExecutor db,
    String table,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    return info.map((row) => row['name'] as String).toSet();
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
