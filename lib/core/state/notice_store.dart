import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Manages the in-memory list of [Notice] rows backed by [NoticeRepository].
///
/// Follows the exact same `ChangeNotifier` pattern used by [LabInventoryStore]
/// and [LeaveStore]. Every mutation delegates persistence and sync scheduling
/// to the repository; this store only maintains the in-memory projection and
/// fires [notifyListeners] so the UI rebuilds.
class NoticeStore extends ChangeNotifier {
  NoticeStore({NoticeRepository? repository})
      : _repository = repository ?? NoticeRepository();

  final NoticeRepository _repository;

  final List<Notice> _notices = [];

  // ---------------------------------------------------------------------------
  // Public read-only projections
  // ---------------------------------------------------------------------------

  /// Whether the current user holds an active institute-wide role.
  bool get _isInstituteWide {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId) ??
          PermissionService.instance.roleByCode(roleId);
      return role != null &&
          !role.isDeleted &&
          (role.isInstituteWide || Role.isCodeInstituteWide(role.code));
    });
  }

  /// True when the signed-in user holds a non-institute-wide staff role
  /// (e.g. `hod`, `teacher`, or custom staff role — not solely `student` /
  /// `parent`). Such users only see institute-wide notices (`departmentId`
  /// null/empty) and notices for their assigned department(s).
  bool get _isScopedStaff {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return false;
    }
    if (_isInstituteWide) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId) ??
          PermissionService.instance.roleByCode(roleId);
      return role != null &&
          !role.isDeleted &&
          role.code != 'student' &&
          role.code != 'parent';
    });
  }

  /// Filters [items] to non-deleted notices visible to the current user.
  ///
  /// - Suspended users see no notices (fail-closed).
  /// - Non-institute-wide staff (HOD, teachers, custom roles) only see
  ///   institute-wide notices (`departmentId == null` or empty) plus notices
  ///   matching their assigned department(s).
  /// - Institute-wide users see all non-deleted notices.
  List<Notice> _scopeByDepartment(List<Notice> items) {
    final uid = PermissionService.instance.currentUserId;
    if (uid != null && PermissionService.instance.isUserSuspended(uid)) {
      return const <Notice>[];
    }
    final active = items.where((n) => !n.isDeleted);
    if (!_isScopedStaff) {
      return List.unmodifiable(active.toList());
    }
    final depts = PermissionService.instance.departmentIdsForUser(uid);
    return List.unmodifiable(
      active.where((n) {
        final dept = n.departmentId;
        if (dept == null || dept.isEmpty) return true;
        return depts.contains(dept);
      }).toList(),
    );
  }

  /// All non-deleted notices loaded from the local database, pinned-first
  /// then newest-first (mirrors the SQL order-by).
  ///
  /// Department-scoped for non-institute-wide staff so HODs and teachers do
  /// not see unrelated department notices.
  List<Notice> get notices => _scopeByDepartment(_notices);

  /// Only the pinned notices visible to the current user, in creation order
  /// descending.
  List<Notice> get pinnedNotices =>
      _scopeByDepartment(_notices).where((n) => n.isPinned).toList();

  /// Returns notices visible to [role] and / or [departmentId].
  ///
  /// A notice is included when:
  /// - It is visible under the current user's department scope.
  /// - Its `targetRole` is null, `'all'`, or matches [role] (when [role] is
  ///   provided).
  /// - Its `departmentId` is null or matches [departmentId] (when
  ///   [departmentId] is provided).
  ///
  /// Pass neither argument to receive every loaded (non-deleted) notice
  /// within the current user's scope.
  List<Notice> noticesForUser({String? role, String? departmentId}) {
    return _scopeByDepartment(_notices).where((n) {
      // Role filter: null / 'all' target_role is visible to everyone.
      if (role != null && role.isNotEmpty) {
        final target = n.targetRole;
        final visibleToRole =
            target == null || target == 'all' || target == role;
        if (!visibleToRole) return false;
      }

      // Department filter: null department_id means institute-wide.
      if (departmentId != null && departmentId.isNotEmpty) {
        final dept = n.departmentId;
        if (dept != null && dept != departmentId) return false;
      }

      return true;
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  bool _noticesEqual(List<Notice> a, List<Notice> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].toMap(), b[i].toMap())) return false;
    }
    return true;
  }

  /// Loads all non-deleted notices from SQLite into memory and notifies
  /// listeners. Called at startup and after Supabase pull cycles via
  /// [SyncService.onPullCompleted].
  ///
  /// When [silent] is `true`, only calls [notifyListeners] if the loaded
  /// notices actually changed.
  Future<void> init({bool silent = false}) async {
    final loaded = await _repository.getAll();
    final changed = !silent || !_noticesEqual(_notices, loaded);
    _notices
      ..clear()
      ..addAll(loaded);
    if (changed) {
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Mutations
  // ---------------------------------------------------------------------------

  /// Creates a new notice, persists it, and prepends it to the in-memory list.
  ///
  /// The repository queues a Supabase push so the notice is replicated to the
  /// cloud once the device is online.
  Future<void> addNotice({
    required String instituteId,
    required String title,
    required String body,
    required String publishedBy,
    String? publishedByName,
    String? targetRole,
    String? departmentId,
    String? attachmentUrl,
    bool isPinned = false,
  }) async {
    final notice = Notice(
      instituteId: instituteId,
      title: title.trim(),
      body: body.trim(),
      publishedBy: publishedBy,
      publishedByName: publishedByName,
      targetRole: targetRole,
      departmentId: departmentId,
      attachmentUrl: attachmentUrl,
      isPinned: isPinned,
    );
    await _repository.insert(notice);

    // Insert at position 0 so pinned + newest-first ordering is preserved for
    // the common case; a full reload on the next pull cycle corrects any edge
    // cases.
    _notices.insert(0, notice);
    notifyListeners();
  }

  /// Creates and persists an auto-generated notice for a test or exam event
  /// (scheduled, rescheduled, postponed, or cancelled).
  ///
  /// Uses [NoticeRepository.insertTestNotice] so teachers holding
  /// [PermissionCodes.testManage] can publish test notices without full
  /// [PermissionCodes.noticeManage] privileges.
  Future<Notice> addTestNotice({
    required String instituteId,
    required String title,
    required String body,
    required String publishedBy,
    String? publishedByName,
    String? targetRole = 'all',
    String? departmentId,
    bool isPinned = false,
  }) async {
    final notice = Notice(
      instituteId: instituteId,
      title: title.trim(),
      body: body.trim(),
      publishedBy: publishedBy,
      publishedByName: publishedByName,
      targetRole: targetRole,
      departmentId: departmentId,
      isPinned: isPinned,
    );
    await _repository.insertTestNotice(notice);
    _notices.insert(0, notice);
    notifyListeners();
    return notice;
  }

  /// Persists changes to [updated] and replaces the in-memory copy.
  Future<void> updateNotice(Notice updated) async {
    await _repository.update(updated);
    final idx = _notices.indexWhere((n) => n.id == updated.id);
    if (idx >= 0) {
      _notices[idx] = updated;
      notifyListeners();
    }
  }

  /// Soft-deletes the notice with [id] and removes it from the in-memory list.
  Future<void> deleteNotice(String id) async {
    await _repository.softDelete(id);
    _notices.removeWhere((n) => n.id == id);
    notifyListeners();
  }
}
