/// A relationship between a parent login and one student.
class ParentLink {
  const ParentLink({
    required this.id,
    required this.userId,
    required this.studentId,
    this.relationship = 'Guardian',
    required this.instituteId,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    this.syncStatus = 'PENDING',
    this.isSynced = false,
  });

  final String id;
  final String userId;
  final String studentId;
  final String relationship;
  final String instituteId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isDeleted;
  final String syncStatus;
  final bool isSynced;

  factory ParentLink.fromMap(Map<String, dynamic> map) {
    final now = DateTime.now().toUtc();
    return ParentLink(
      id: map['id'] as String,
      userId: map['user_id'] as String,
      studentId: map['student_id'] as String,
      relationship: map['relationship'] as String? ?? 'Guardian',
      instituteId: map['institute_id'] as String,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? now,
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ?? now,
      isDeleted: _asBool(map['is_deleted']),
      syncStatus: map['sync_status'] as String? ?? 'PENDING',
      isSynced: _asBool(map['is_synced']),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'user_id': userId,
    'student_id': studentId,
    'relationship': relationship,
    'institute_id': instituteId,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'is_deleted': isDeleted ? 1 : 0,
    'sync_status': syncStatus,
    'is_synced': isSynced ? 1 : 0,
  };

  ParentLink copyWith({
    String? id,
    String? userId,
    String? studentId,
    String? relationship,
    String? instituteId,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
    String? syncStatus,
    bool? isSynced,
  }) => ParentLink(
    id: id ?? this.id,
    userId: userId ?? this.userId,
    studentId: studentId ?? this.studentId,
    relationship: relationship ?? this.relationship,
    instituteId: instituteId ?? this.instituteId,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isDeleted: isDeleted ?? this.isDeleted,
    syncStatus: syncStatus ?? this.syncStatus,
    isSynced: isSynced ?? this.isSynced,
  );

  static bool _asBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    return value?.toString() == '1' ||
        value?.toString().toLowerCase() == 'true';
  }
}
