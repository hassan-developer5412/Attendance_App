import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';

/// State store managing user accounts, staff allocations, and suspension states.
class UserStore extends ChangeNotifier {
  UserStore({UserRepository? userRepository})
    : _userRepository = userRepository ?? UserRepository();

  final UserRepository _userRepository;

  List<User> _users = [];
  bool _isLoading = false;
  String? _errorMessage;

  List<User> get users => List.unmodifiable(_users);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  bool _usersEqual(List<User> a, List<User> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].toMap(), b[i].toMap())) return false;
    }
    return true;
  }

  /// Loads all users from the local database.
  ///
  /// When [silent] is `true`, keeps `_isLoading` unchanged and retains existing
  /// users while loading, and only calls [notifyListeners] if the loaded
  /// dataset actually changed.
  Future<void> loadUsers({bool silent = false}) async {
    final prevError = _errorMessage;
    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    } else {
      _errorMessage = null;
    }

    var changed = false;
    try {
      final loaded = await _userRepository.getAll();
      if (silent) {
        changed = !_usersEqual(_users, loaded);
      }
      _users = loaded;
    } catch (e) {
      _errorMessage = 'Failed to load users: $e';
    } finally {
      if (!silent) {
        _isLoading = false;
        notifyListeners();
      } else if (changed || _errorMessage != prevError) {
        notifyListeners();
      }
    }
  }

  /// Creates a new user account with default password policy and role assignment.
  Future<User?> createUser({
    required String username,
    required String displayName,
    required String password,
    required UserRole role,
    String? email,
    String? rollNo,
    String? employeeId,
    String? departmentId,
    String? classId,
    bool isDefaultPassword = true,
    bool createTeacherProfile = false,
    bool createStudentRecord = false,
  }) async {
    _errorMessage = null;
    try {
      final user = await _userRepository.createUser(
        username: username,
        displayName: displayName,
        password: password,
        role: role,
        email: email,
        rollNo: rollNo,
        employeeId: employeeId,
        departmentId: departmentId,
        classId: classId,
        isDefaultPassword: isDefaultPassword,
        createTeacherProfile: createTeacherProfile,
        createStudentRecord: createStudentRecord,
      );
      await loadUsers();
      return user;
    } catch (e) {
      _errorMessage = 'Failed to create user: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Toggles suspension of a user account (Admin only).
  Future<void> toggleSuspension(
    String userId, {
    required bool suspend,
    String? reason,
  }) async {
    _errorMessage = null;
    try {
      await _userRepository.toggleSuspension(
        userId,
        suspend: suspend,
        reason: reason,
      );
      await loadUsers();
    } catch (e) {
      _errorMessage = 'Failed to update suspension status: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Updates a user's role and RBAC assignments (Admin only).
  Future<void> updateUserRole(String userId, UserRole newRole) async {
    _errorMessage = null;
    try {
      await _userRepository.updateUserRole(userId, newRole);
      await loadUsers();
    } catch (e) {
      _errorMessage = 'Failed to update user role: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Updates only the legacy `users.role` display/compatibility column for
  /// [userId] without touching `user_roles`, preserving multi-role assignments.
  Future<void> updateLegacyRoleColumn(String userId, UserRole newRole) async {
    _errorMessage = null;
    try {
      await _userRepository.updateLegacyRoleColumn(userId, newRole);
      await loadUsers();
    } catch (e) {
      _errorMessage = 'Failed to update user role: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Assigns a teacher or faculty member to a department and/or class (Admin only).
  Future<void> assignTeacher({
    required String userId,
    String? departmentId,
    String? classId,
  }) async {
    _errorMessage = null;
    try {
      await _userRepository.assignTeacherDetails(
        userId: userId,
        departmentId: departmentId,
        classId: classId,
      );
      await loadUsers();
    } catch (e) {
      _errorMessage = 'Failed to assign teacher: $e';
      notifyListeners();
      rethrow;
    }
  }
}
