import 'package:attendance_app/core/constants/app_constants.dart';

/// The effect of a per-user permission override.
enum OverrideEffect {
  grant('grant'),
  revoke('revoke');

  const OverrideEffect(this.value);
  final String value;

  static OverrideEffect fromString(String? value) {
    switch (value) {
      case 'grant':
        return OverrideEffect.grant;
      case 'revoke':
        return OverrideEffect.revoke;
      default:
        return OverrideEffect.revoke;
    }
  }
}

/// A per-user permission override layered on top of a user's assigned roles.
///
/// Each row is identified by the composite primary key `(user_id,
/// permission_code)` and carries an `effect` of `grant` or `revoke`:
///
/// * `grant` — the permission is allowed for the user even when no assigned
///   role grants it (still subject to `user_departments` scoping).
/// * `revoke` — the permission is denied for the user even when an assigned
///   role grants it (takes precedence over the base role).
///
/// Overrides never elevate a `super_admin` / Owner beyond its unconditional
/// bypass, and are never applied to pure `student` accounts.
class UserPermissionOverride {
  UserPermissionOverride({
    required this.userId,
    required this.permissionCode,
    required this.effect,
    this.instituteId = AppConstants.defaultInstituteId,
    this.updatedBy,
    DateTime? updatedAt,
    this.syncStatus = SyncStatus.pending,
    this.isDeleted = false,
    this.isSynced = false,
  }) : updatedAt = updatedAt ?? DateTime.now().toUtc();

  final String userId;
  final String permissionCode;
  final OverrideEffect effect;
  final String instituteId;
  final String? updatedBy;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  /// Human-readable label shown in the "Edit Permissions" dialog.
  String get label {
    switch (effect) {
      case OverrideEffect.grant:
        return '+ Extra Grant';
      case OverrideEffect.revoke:
        return '− Revoked';
    }
  }

  /// Color-intent for the badge shown beside the permission in the dialog.
  /// `true` = grant (green), `false` = revoke (red).
  bool get isGrant => effect == OverrideEffect.grant;

  factory UserPermissionOverride.fromMap(Map<String, dynamic> map) {
    return UserPermissionOverride(
      userId: (map['user_id'] as String?) ?? '',
      permissionCode: (map['permission_code'] as String?) ?? '',
      effect: OverrideEffect.fromString(map['effect'] as String?),
      instituteId: (map['institute_id'] as String?) ??
          AppConstants.defaultInstituteId,
      updatedBy: map['updated_by'] as String?,
      updatedAt: _parse(map['updated_at']),
      syncStatus: SyncStatus.fromString(map['sync_status'] as String?),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
      isSynced: (map['is_synced'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'user_id': userId,
      'permission_code': permissionCode,
      'effect': effect.value,
      'institute_id': instituteId,
      'updated_by': updatedBy,
      'updated_at': updatedAt.toIso8601String(),
      'sync_status': syncStatus.value,
      'is_deleted': isDeleted ? 1 : 0,
      'is_synced': isSynced ? 1 : 0,
    };
  }

  /// Supabase replication payload (exact column whitelist, no local-only
  /// bookkeeping such as `sync_status` / `is_synced`).
  Map<String, dynamic> toSupabaseJson() {
    return {
      'user_id': userId,
      'permission_code': permissionCode,
      'effect': effect.value,
      'institute_id': instituteId,
      'updated_by': updatedBy,
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  UserPermissionOverride copyWith({
    String? userId,
    String? permissionCode,
    OverrideEffect? effect,
    String? instituteId,
    String? updatedBy,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return UserPermissionOverride(
      userId: userId ?? this.userId,
      permissionCode: permissionCode ?? this.permissionCode,
      effect: effect ?? this.effect,
      instituteId: instituteId ?? this.instituteId,
      updatedBy: updatedBy ?? this.updatedBy,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }

  static DateTime? _parse(dynamic value) {
    if (value == null) return null;
    final parsed = DateTime.tryParse(value.toString());
    return parsed?.toUtc();
  }

  @override
  String toString() =>
      'UserPermissionOverride(userId: $userId, permissionCode: $permissionCode, effect: ${effect.value})';
}
