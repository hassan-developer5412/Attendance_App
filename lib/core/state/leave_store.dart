import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Manages leave requests backed by [LeaveRepository].
///
/// RBAC enforcement lives in [LeaveRepository]; this store catches
/// [PermissionDeniedException]s from the repository, records a user-facing
/// message in [errorMessage], and never leaves local state half-applied: on
/// failure the previously loaded [_requests] are kept intact and only the
/// error message is exposed.
class LeaveStore extends ChangeNotifier {
  LeaveStore({
    LeaveRepository? repository,
    this._departmentIdResolver,
    this._ownershipResolver,
  }) : _repository = repository ?? LeaveRepository();

  final LeaveRepository _repository;
  final String? Function(LeaveRequest request)? _departmentIdResolver;
  final bool Function(LeaveRequest request, String userId)? _ownershipResolver;

  List<LeaveRequest> _requests = [];
  final Map<String, String?> _departmentByRequestId = <String, String?>{};
  final Set<String> _ownedRequestIds = <String>{};
  String? _lastMetadataUserId;

  /// Error message from the most recent failed leave operation, or `null`
  /// when the last operation succeeded or no operation has run yet.
  ///
  /// The UI can surface this to explain authorization failures without
  /// relying on exceptions propagating out of the store.
  String? get errorMessage => _errorMessage;
  String? _errorMessage;

  /// Whether the last store operation failed.
  bool get hasError => _errorMessage != null;

  /// Clears [errorMessage] ahead of a new operation.
  void _clearError() {
    _errorMessage = null;
  }

  /// Records [error] as the current [errorMessage] without touching [_requests].
  void _setError(Object error) {
    if (error is PermissionDeniedException) {
      _errorMessage =
          'Not authorized: ${error.permissionCode}'
          '${error.userId != null ? ' (user: ${error.userId})' : ''}'
          '${error.departmentId != null ? ' (department: ${error.departmentId})' : ''}';
    } else {
      _errorMessage = error.toString();
    }
  }

  void _syncMetadataFromRepository() {
    _departmentByRequestId
      ..clear()
      ..addAll(_repository.lastResolvedDepartments);
    _ownedRequestIds
      ..clear()
      ..addAll(_repository.lastOwnedRequestIds);
    _lastMetadataUserId = _repository.lastMetadataUserId;
  }

  /// Resolves the department associated with a leave request, when available.
  String? departmentIdFor(LeaveRequest request) {
    final override = _departmentIdResolver?.call(request);
    if (override != null && override.isNotEmpty) return override;
    final cached = _departmentByRequestId[request.id];
    if (cached != null && cached.isNotEmpty) return cached;
    return null;
  }

  bool _isOwnRequest(LeaveRequest request, String uid) {
    if (_ownershipResolver != null && _ownershipResolver(request, uid)) {
      return true;
    }
    if (_lastMetadataUserId == uid && _ownedRequestIds.contains(request.id)) {
      return true;
    }
    final sid = request.studentId;
    return sid != null && sid.isNotEmpty && sid == uid;
  }

  /// Whether the current user holds an active institute-wide role.
  /// Institute-wide users bypass department scoping and see all requests.
  bool get _isInstituteWide {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role =
          PermissionService.instance.roleById(roleId) ??
          PermissionService.instance.roleByCode(roleId);
      return role != null &&
          !role.isDeleted &&
          (role.isInstituteWide || Role.isCodeInstituteWide(role.code));
    });
  }

  /// Whether the current user holds a department-scoped role (e.g. HOD or
  /// custom department role) granted [PermissionCodes.leaveApprove].
  bool get _isDepartmentScopedLeaveManager {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return false;
    }
    if (_isInstituteWide) return false;
    final hasDeptScopedRole = PermissionService.instance
        .roleIdsForUser(uid)
        .any((roleId) {
          final role =
              PermissionService.instance.roleById(roleId) ??
              PermissionService.instance.roleByCode(roleId);
          return role != null &&
              !role.isDeleted &&
              (role.code == 'hod' || role.isCustom);
        });
    if (!hasDeptScopedRole) return false;
    return PermissionService.instance.hasPermission(
      PermissionCodes.leaveApprove,
      userId: uid,
    );
  }

  /// Department ids the current user is assigned to.
  /// Empty when unauthenticated, suspended, or not assigned to any department.
  List<String> get _departmentIds {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return const <String>[];
    return PermissionService.instance.departmentIdsForUser(uid).toList();
  }

  /// Non-deleted leave requests visible to the current user, most recent first.
  ///
  /// - Unauthenticated / suspended users see an empty list (fail-closed).
  /// - Institute-wide users see all non-deleted requests.
  /// - Department-scoped `leave.approve` managers (HOD / custom dept roles)
  ///   see their own submitted requests plus requests belonging to their
  ///   assigned department(s).
  /// - Regular / unlinked teachers and other users see only their own
  ///   submitted leave requests (even when assigned 0 departments).
  ///
  /// Callers requiring student-level self-service scoping should use
  /// [loadForStudent] and [requestsForStudent].
  List<LeaveRequest> get requests {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return const <LeaveRequest>[];
    }
    final active = _requests.where((r) => !r.isDeleted);
    if (_isInstituteWide) {
      return List.unmodifiable(active.toList());
    }
    if (_isDepartmentScopedLeaveManager) {
      final depts = _departmentIds.toSet();
      return List.unmodifiable(
        active.where((r) {
          if (_isOwnRequest(r, uid)) return true;
          final deptId = departmentIdFor(r);
          return deptId != null && depts.contains(deptId);
        }).toList(),
      );
    }
    return List.unmodifiable(
      active.where((r) => _isOwnRequest(r, uid)).toList(),
    );
  }

  /// Non-deleted leave requests scoped to a specific [studentId].
  ///
  /// Used by the student and parent self-service portals, which are scoped to
  /// their own or linked child's records rather than a staff department.
  List<LeaveRequest> requestsForStudent(String studentId) {
    if (studentId.isEmpty) return const <LeaveRequest>[];
    return List.unmodifiable(
      _requests.where((r) => !r.isDeleted && r.studentId == studentId),
    );
  }

  int get pendingCount =>
      requests.where((r) => r.status == LeaveStatus.pending).length;

  int get approvedCount =>
      requests.where((r) => r.status == LeaveStatus.approved).length;

  int get rejectedCount =>
      requests.where((r) => r.status == LeaveStatus.rejected).length;

  bool _requestsEqual(List<LeaveRequest> a, List<LeaveRequest> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].toMap(), b[i].toMap())) return false;
    }
    return true;
  }

  /// Loads leave requests from the database.
  /// If [studentId] is specified, only that student's records are loaded.
  ///
  /// On failure the previously loaded [_requests] are kept intact (no state
  /// corruption) and [errorMessage] is set instead. When [silent] is `true`,
  /// only calls [notifyListeners] if the loaded requests or error changed.
  Future<void> loadAll({
    String? studentId,
    String? departmentId,
    bool silent = false,
  }) async {
    final prevError = _errorMessage;
    _clearError();
    var changed = false;
    try {
      final loaded = await _repository.getAll(
        studentId: studentId,
        departmentId: departmentId,
      );
      _syncMetadataFromRepository();
      changed = !silent || !_requestsEqual(_requests, loaded);
      _requests = loaded;
    } on PermissionDeniedException catch (e) {
      _setError(e);
    } catch (e, s) {
      _setError(e);
      debugPrint('LeaveStore.loadAll failed: $e');
      debugPrintStack(stackTrace: s);
    }
    if (!silent || changed || _errorMessage != prevError) {
      notifyListeners();
    }
  }

  /// Loads leave requests for a single student.
  ///
  /// On failure the previously loaded [_requests] are kept intact and
  /// [errorMessage] is set instead.
  Future<void> loadForStudent(String studentId, {String? departmentId}) async {
    _clearError();
    try {
      _requests = await _repository.getByStudentId(
        studentId,
        departmentId: departmentId,
      );
      _syncMetadataFromRepository();
    } on PermissionDeniedException catch (e) {
      _setError(e);
    } catch (e, s) {
      _setError(e);
      debugPrint('LeaveStore.loadForStudent failed: $e');
      debugPrintStack(stackTrace: s);
    }
    notifyListeners();
  }

  /// Submits a new leave request.
  ///
  /// Authenticated students/staff may submit their own requests without
  /// administrative permissions; the repository rejects unauthenticated
  /// submission and impersonation of another user. On failure [errorMessage]
  /// is set, local state is not corrupted, and the exception is rethrown.
  Future<LeaveRequest> applyLeave({
    required String requesterName,
    required String leaveType,
    required DateTime startDate,
    required DateTime endDate,
    required String reason,
    String? studentId,
    String? attachmentUrl,
  }) async {
    _clearError();
    try {
      final request = LeaveRequest(
        requesterName: requesterName.trim(),
        leaveType: leaveType,
        startDate: startDate,
        endDate: endDate,
        reason: reason.trim().isNotEmpty ? reason.trim() : 'Personal leave',
        studentId: studentId,
        attachmentUrl: attachmentUrl,
      );

      final inserted = await _repository.insert(request);
      // Refresh the caller's own list. A refresh failure must not undo a
      // successful submission.
      try {
        await loadAll(studentId: studentId);
      } catch (e, s) {
        debugPrint(
            'LeaveStore.applyLeave post-submit refresh failed: $e');
        debugPrintStack(stackTrace: s);
      }
      return inserted;
    } on PermissionDeniedException catch (e) {
      _setError(e);
      rethrow;
    } catch (e, s) {
      _setError(e);
      debugPrint('LeaveStore.applyLeave failed: $e');
      debugPrintStack(stackTrace: s);
      rethrow;
    }
  }

  /// Updates the status of a leave request (approve or reject).
  ///
  /// [id] is the canonical UUID of the request. Resolves and forwards
  /// [departmentId] to the repository, which enforces
  /// [PermissionCodes.leaveApprove], department scoping, and the self-approval
  /// block. On failure [errorMessage] is set, local state is not corrupted,
  /// and the exception is rethrown.
  Future<void> updateStatus(
    String id,
    LeaveStatus newStatus, {
    String? remarks,
    String? departmentId,
  }) async {
    _clearError();
    try {
      final target = _requests.where((r) => r.id == id).firstOrNull;
      final resolvedDepartmentId =
          departmentId ?? (target != null ? departmentIdFor(target) : null);
      await _repository.updateStatus(
        id,
        newStatus,
        remarks: remarks,
        departmentId: resolvedDepartmentId,
      );
      await loadAll();
    } on PermissionDeniedException catch (e) {
      _setError(e);
      rethrow;
    } catch (e, s) {
      _setError(e);
      debugPrint('LeaveStore.updateStatus failed: $e');
      debugPrintStack(stackTrace: s);
      rethrow;
    }
  }
}
