import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// A chapter within a subject's syllabus outline.
///
/// Chapters are ordered by [chapterNumber] and belong to a specific [subjectId].
/// Soft-deleted chapters are excluded from the active outline.
class SubjectChapter {
  SubjectChapter({
    String? id,
    required this.instituteId,
    required this.subjectId,
    required this.title,
    required this.chapterNumber,
    this.description,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.syncStatus = SyncStatus.pending,
    this.isDeleted = false,
    this.isSynced = false,
  })  : id = id ?? UuidUtils.generate(),
        createdAt = createdAt ?? DateTime.now().toUtc(),
        updatedAt = updatedAt ?? DateTime.now().toUtc();

  final String id;
  final String instituteId;
  final String subjectId;
  final String title;
  final int chapterNumber;
  final String? description;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  factory SubjectChapter.fromMap(Map<String, dynamic> map) {
    return SubjectChapter(
      id: map['id'].toString(),
      instituteId: map['institute_id'] as String,
      subjectId: map['subject_id'] as String,
      title: map['title'] as String,
      chapterNumber: (map['chapter_number'] as num).toInt(),
      description: map['description'] as String?,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : null,
      syncStatus: SyncStatus.fromString(map['sync_status'] as String?),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
      isSynced: (map['is_synced'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'institute_id': instituteId,
      'subject_id': subjectId,
      'title': title,
      'chapter_number': chapterNumber,
      'description': description,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted ? 1 : 0,
      'sync_status': syncStatus.value,
      'is_synced': isSynced ? 1 : 0,
    };
  }

  Map<String, dynamic> toSupabaseJson() {
    return {
      'id': id,
      'institute_id': instituteId,
      'subject_id': subjectId,
      'title': title,
      'chapter_number': chapterNumber,
      'description': description,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  SubjectChapter copyWith({
    String? id,
    String? instituteId,
    String? subjectId,
    String? title,
    int? chapterNumber,
    String? description,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return SubjectChapter(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      subjectId: subjectId ?? this.subjectId,
      title: title ?? this.title,
      chapterNumber: chapterNumber ?? this.chapterNumber,
      description: description ?? this.description,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}

/// A topic within a subject chapter.
///
/// Topics are ordered by [topicOrder] within their chapter and track coverage
/// status via [isCovered] and [coveredAt].
class SubjectTopic {
  SubjectTopic({
    String? id,
    required this.instituteId,
    required this.subjectId,
    required this.chapterId,
    required this.title,
    required this.topicOrder,
    this.isCovered = false,
    this.coveredAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.syncStatus = SyncStatus.pending,
    this.isDeleted = false,
    this.isSynced = false,
  })  : id = id ?? UuidUtils.generate(),
        createdAt = createdAt ?? DateTime.now().toUtc(),
        updatedAt = updatedAt ?? DateTime.now().toUtc();

  final String id;
  final String instituteId;
  final String subjectId;
  final String chapterId;
  final String title;
  final int topicOrder;
  final bool isCovered;
  final DateTime? coveredAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  factory SubjectTopic.fromMap(Map<String, dynamic> map) {
    return SubjectTopic(
      id: map['id'].toString(),
      instituteId: map['institute_id'] as String,
      subjectId: map['subject_id'] as String,
      chapterId: map['chapter_id'] as String,
      title: map['title'] as String,
      topicOrder: (map['topic_order'] as num).toInt(),
      isCovered: (map['is_covered'] as int? ?? 0) == 1,
      coveredAt: map['covered_at'] != null
          ? DateTime.tryParse(map['covered_at'] as String)?.toUtc()
          : null,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'] as String)?.toUtc() ??
              DateTime.now().toUtc()
          : null,
      syncStatus: SyncStatus.fromString(map['sync_status'] as String?),
      isDeleted: (map['is_deleted'] as int? ?? 0) == 1,
      isSynced: (map['is_synced'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'institute_id': instituteId,
      'subject_id': subjectId,
      'chapter_id': chapterId,
      'title': title,
      'topic_order': topicOrder,
      'is_covered': isCovered ? 1 : 0,
      'covered_at': coveredAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted ? 1 : 0,
      'sync_status': syncStatus.value,
      'is_synced': isSynced ? 1 : 0,
    };
  }

  Map<String, dynamic> toSupabaseJson() {
    return {
      'id': id,
      'institute_id': instituteId,
      'subject_id': subjectId,
      'chapter_id': chapterId,
      'title': title,
      'topic_order': topicOrder,
      'is_covered': isCovered,
      'covered_at': coveredAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  SubjectTopic copyWith({
    String? id,
    String? instituteId,
    String? subjectId,
    String? chapterId,
    String? title,
    int? topicOrder,
    bool? isCovered,
    DateTime? coveredAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return SubjectTopic(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      subjectId: subjectId ?? this.subjectId,
      chapterId: chapterId ?? this.chapterId,
      title: title ?? this.title,
      topicOrder: topicOrder ?? this.topicOrder,
      isCovered: isCovered ?? this.isCovered,
      coveredAt: coveredAt ?? this.coveredAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}