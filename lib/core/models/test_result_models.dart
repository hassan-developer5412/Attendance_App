import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Readiness level for a student on a specific test topic.
///
/// Used when publishing test results to indicate how well-prepared the student
/// was for each topic covered by the test.
enum TopicReadinessLevel {
  wellPrepared('well_prepared', 'Well Prepared'),
  partlyPrepared('partly_prepared', 'Partly Prepared'),
  needsAttention('needs_attention', 'Needs Attention');

  const TopicReadinessLevel(this.dbValue, this.displayLabel);

  /// Value stored in the database.
  final String dbValue;

  /// Human-readable label for UI display.
  final String displayLabel;

  /// Creates a [TopicReadinessLevel] from its database value.
  static TopicReadinessLevel fromDbValue(String value) {
    return TopicReadinessLevel.values.firstWhere(
      (level) => level.dbValue == value,
      orElse: () => TopicReadinessLevel.needsAttention,
    );
  }

  /// Creates a [TopicReadinessLevel] from a display label (case-insensitive).
  static TopicReadinessLevel fromDisplayLabel(String label) {
    return TopicReadinessLevel.values.firstWhere(
      (level) =>
          level.displayLabel.toLowerCase() == label.toLowerCase().trim(),
      orElse: () => TopicReadinessLevel.needsAttention,
    );
  }
}

/// Represents a student's test result for a scheduled test.
///
/// Contains marks obtained, absentee status, optional remarks, and publication
/// timestamp. Soft-deleted results are excluded from active queries.
class TestResult {
  TestResult({
    String? id,
    required this.instituteId,
    required this.scheduledTestId,
    required this.studentId,
    this.marksObtained,
    this.isAbsent = false,
    this.remarks,
    this.publishedAt,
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
  final String scheduledTestId;
  final String studentId;
  final double? marksObtained;
  final bool isAbsent;
  final String? remarks;
  final DateTime? publishedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  factory TestResult.fromMap(Map<String, dynamic> map) {
    return TestResult(
      id: map['id'].toString(),
      instituteId: map['institute_id'] as String,
      scheduledTestId: map['scheduled_test_id'] as String,
      studentId: map['student_id'] as String,
      marksObtained: (map['marks_obtained'] as num?)?.toDouble(),
      isAbsent: (map['is_absent'] as int? ?? 0) == 1,
      remarks: map['remarks'] as String?,
      publishedAt: map['published_at'] != null
          ? DateTime.tryParse(map['published_at'] as String)?.toUtc()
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
      'scheduled_test_id': scheduledTestId,
      'student_id': studentId,
      'marks_obtained': marksObtained,
      'is_absent': isAbsent ? 1 : 0,
      'remarks': remarks,
      'published_at': publishedAt?.toIso8601String(),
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
      'scheduled_test_id': scheduledTestId,
      'student_id': studentId,
      'marks_obtained': marksObtained,
      'is_absent': isAbsent,
      'remarks': remarks,
      'published_at': publishedAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  TestResult copyWith({
    String? id,
    String? instituteId,
    String? scheduledTestId,
    String? studentId,
    double? marksObtained,
    bool? isAbsent,
    String? remarks,
    DateTime? publishedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return TestResult(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      scheduledTestId: scheduledTestId ?? this.scheduledTestId,
      studentId: studentId ?? this.studentId,
      marksObtained: marksObtained ?? this.marksObtained,
      isAbsent: isAbsent ?? this.isAbsent,
      remarks: remarks ?? this.remarks,
      publishedAt: publishedAt ?? this.publishedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }

  /// Whether the result has been published (has a publication timestamp).
  bool get isPublished => publishedAt != null;

  /// Display string for the result (marks or "Absent").
  String get displayMarks {
    if (isAbsent) return 'Absent';
    if (marksObtained == null) return '—';
    return marksObtained!.toStringAsFixed(marksObtained! == marksObtained!.toInt() ? 0 : 1);
  }
}

/// Represents a student's readiness assessment for a specific topic within a test.
///
/// Links a [TestResult] (via scheduled_test_id + student_id) to a [SubjectTopic]
/// and records the teacher's evaluation of the student's preparation level.
class StudentTopicAssessment {
  StudentTopicAssessment({
    String? id,
    required this.instituteId,
    required this.scheduledTestId,
    required this.studentId,
    required this.topicId,
    required this.readinessLevel,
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
  final String scheduledTestId;
  final String studentId;
  final String topicId;
  final TopicReadinessLevel readinessLevel;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  factory StudentTopicAssessment.fromMap(Map<String, dynamic> map) {
    return StudentTopicAssessment(
      id: map['id'].toString(),
      instituteId: map['institute_id'] as String,
      scheduledTestId: map['scheduled_test_id'] as String,
      studentId: map['student_id'] as String,
      topicId: map['topic_id'] as String,
      readinessLevel: TopicReadinessLevel.fromDbValue(
        map['readiness_level'] as String? ?? 'needs_attention',
      ),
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
      'scheduled_test_id': scheduledTestId,
      'student_id': studentId,
      'topic_id': topicId,
      'readiness_level': readinessLevel.dbValue,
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
      'scheduled_test_id': scheduledTestId,
      'student_id': studentId,
      'topic_id': topicId,
      'readiness_level': readinessLevel.dbValue,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  StudentTopicAssessment copyWith({
    String? id,
    String? instituteId,
    String? scheduledTestId,
    String? studentId,
    String? topicId,
    TopicReadinessLevel? readinessLevel,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return StudentTopicAssessment(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      scheduledTestId: scheduledTestId ?? this.scheduledTestId,
      studentId: studentId ?? this.studentId,
      topicId: topicId ?? this.topicId,
      readinessLevel: readinessLevel ?? this.readinessLevel,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}

/// Aggregated topic strength/weakness for a student across tests in a subject.
class StudentTopicAggregate {
  const StudentTopicAggregate({
    required this.topicId,
    required this.topicTitle,
    required this.subjectId,
    required this.subjectName,
    required this.wellPreparedCount,
    required this.partlyPreparedCount,
    required this.needsAttentionCount,
    required this.totalAssessments,
  });

  final String topicId;
  final String topicTitle;
  final String subjectId;
  final String subjectName;
  final int wellPreparedCount;
  final int partlyPreparedCount;
  final int needsAttentionCount;
  final int totalAssessments;

  /// Percentage of assessments where the student was well prepared.
  double get wellPreparedPercentage =>
      totalAssessments > 0 ? (wellPreparedCount / totalAssessments) * 100 : 0;

  /// Percentage of assessments where the student needs attention.
  double get needsAttentionPercentage =>
      totalAssessments > 0 ? (needsAttentionCount / totalAssessments) * 100 : 0;

  /// Overall readiness classification based on the majority of assessments.
  TopicReadinessLevel get overallReadiness {
    if (wellPreparedCount >= partlyPreparedCount &&
        wellPreparedCount >= needsAttentionCount) {
      return TopicReadinessLevel.wellPrepared;
    } else if (partlyPreparedCount >= needsAttentionCount) {
      return TopicReadinessLevel.partlyPrepared;
    } else {
      return TopicReadinessLevel.needsAttention;
    }
  }
}

/// Extension on [TestResult] to provide UI convenience properties.
///
/// These properties require looking up the related [ScheduledTest] for
/// full values; the getters below return sensible defaults when the test
/// data is not yet loaded.
extension TestResultUI on TestResult {
  /// Display title for the test (defaults to the scheduled test id).
  String get testTitle => scheduledTestId;

  /// Display date for the test (empty when unknown).
  String get testDate => '';

  /// Display type label for the test (empty when unknown).
  String get testTypeLabel => '';

  /// Passing marks for the test (null when unknown).
  double? get passingMarksForTest => null;
}

/// Extension on [StudentTopicAssessment] to provide UI convenience properties.
extension StudentTopicAssessmentUI on StudentTopicAssessment {
  /// Display title for the topic (defaults to the topic id).
  String get topicTitle => topicId;
}
