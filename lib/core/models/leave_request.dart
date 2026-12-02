import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Status of a leave request.
enum LeaveStatus {
  pending,
  approved,
  rejected;

  String get value => name;

  /// Human-readable display name.
  String get displayName {
    switch (this) {
      case LeaveStatus.pending:
        return 'Pending';
      case LeaveStatus.approved:
        return 'Approved';
      case LeaveStatus.rejected:
        return 'Rejected';
    }
  }

  /// Semantic color for this status.
  Color get color {
    switch (this) {
      case LeaveStatus.pending:
        return Colors.orange;
      case LeaveStatus.approved:
        return Colors.green;
      case LeaveStatus.rejected:
        return Colors.red;
    }
  }

  static LeaveStatus fromString(String value) {
    return LeaveStatus.values.firstWhere(
      (s) => s.name == value,
      orElse: () => LeaveStatus.pending,
    );
  }
}

/// A leave request submitted by a teacher or staff member.
class LeaveRequest {
  LeaveRequest({
    String? id,
    required this.requesterName,
    required this.leaveType,
    required this.startDate,
    required this.endDate,
    required this.reason,
    this.status = LeaveStatus.pending,
    this.studentId,
    this.remarks,
    this.attachmentUrl,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.syncStatus = SyncStatus.pending,
    this.isDeleted = false,
  })  : id = id ?? UuidUtils.generate(),
        createdAt = createdAt ?? DateTime.now().toUtc(),
        updatedAt = updatedAt ?? DateTime.now().toUtc();

  final String id;
  final String requesterName;
  final String leaveType;
  final DateTime startDate;
  final DateTime endDate;
  final String reason;
  LeaveStatus status;
  final String? studentId;
  final String? remarks;
  final String? attachmentUrl;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;

  /// Formatted date range string (e.g. '15 Sep - 17 Sep 2026').
  String get dateRange {
    final startFormatted = DateFormat('d MMM').format(startDate);
    final endFormatted = DateFormat('d MMM yyyy').format(endDate);
    if (startDate.year == endDate.year &&
        startDate.month == endDate.month &&
        startDate.day == endDate.day) {
      return DateFormat('d MMM yyyy').format(startDate);
    }
    return '$startFormatted - $endFormatted';
  }

  /// Creates a [LeaveRequest] from a database row map.
  ///
  /// Handles v5 rows (integer id + uuid column) and v6 rows (TEXT UUID as id).
  factory LeaveRequest.fromMap(Map<String, dynamic> map) {
    final rawUuid = map['uuid']?.toString();
    final rawId = map['id']?.toString();
    bool looksLikeInt(String? s) => s != null && RegExp(r'^\d+$').hasMatch(s);
    final canonicalId = (rawUuid != null && rawUuid.isNotEmpty && !looksLikeInt(rawUuid))
        ? rawUuid
        : (rawId != null && !looksLikeInt(rawId))
            ? rawId
            : (rawId ?? UuidUtils.generate());

    return LeaveRequest(
      id: canonicalId,
      requesterName: (map['requester_name'] as String?) ?? '',
      leaveType: (map['leave_type'] as String?) ?? '',
      startDate: DateTime.parse(map['start_date'] as String),
      endDate: DateTime.parse(map['end_date'] as String),
      reason: (map['reason'] as String?) ?? '',
      status: LeaveStatus.fromString(map['status'] as String),
      studentId: (map['student_id'] as String?) ?? (map['studentId'] as String?),
      remarks: (map['remarks'] as String?) ??
          (map['admin_remarks'] as String?) ??
          (map['teacher_remarks'] as String?),
      attachmentUrl: (map['attachment_url'] as String?) ??
          (map['attachmentUrl'] as String?) ??
          (map['document_url'] as String?),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'] as String)?.toUtc()
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'] as String)?.toUtc()
          : null,
      syncStatus: SyncStatus.fromString(map['sync_status'] as String?),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
    );
  }

  /// Converts to a database row map for insert/update.
  ///
  /// In the v6 schema `id` is the TEXT UUID primary key.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'requester_name': requesterName,
      'leave_type': leaveType,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'reason': reason,
      'status': status.value,
      'student_id': studentId,
      'remarks': remarks,
      'attachment_url': attachmentUrl,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'sync_status': syncStatus.value,
      'is_deleted': isDeleted ? 1 : 0,
    };
  }

  /// REST API JSON format
  Map<String, dynamic> toServerJson() {
    return {
      'id': id,
      'requester_name': requesterName,
      'leave_type': leaveType,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'reason': reason,
      'status': status.value,
      'student_id': studentId,
      'remarks': remarks,
      'attachment_url': attachmentUrl,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'sync_status': syncStatus.value,
      'is_deleted': isDeleted,
    };
  }

  /// Supabase replication payload: canonical uuid as `id`, JSON-native types,
  /// and no local-only bookkeeping (`sync_status`, `is_synced`).
  /// `institute_id` is stamped centrally by `SyncService` at send time.
  Map<String, dynamic> toSupabaseJson() {
    return {
      'id': id,
      'requester_name': requesterName,
      'leave_type': leaveType,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'reason': reason,
      'status': status.value,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
      if (studentId != null) 'student_id': studentId,
      if (remarks != null) 'remarks': remarks,
      if (attachmentUrl != null) 'attachment_url': attachmentUrl,
    };
  }

  LeaveRequest copyWith({
    String? id,
    String? requesterName,
    String? leaveType,
    DateTime? startDate,
    DateTime? endDate,
    String? reason,
    LeaveStatus? status,
    String? studentId,
    String? remarks,
    String? attachmentUrl,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
  }) {
    return LeaveRequest(
      id: id ?? this.id,
      requesterName: requesterName ?? this.requesterName,
      leaveType: leaveType ?? this.leaveType,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      reason: reason ?? this.reason,
      status: status ?? this.status,
      studentId: studentId ?? this.studentId,
      remarks: remarks ?? this.remarks,
      attachmentUrl: attachmentUrl ?? this.attachmentUrl,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }
}

