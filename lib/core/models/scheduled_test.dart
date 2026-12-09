import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

enum TestType {
  classTest('class_test'),
  exam('exam');

  const TestType(this.value);
  final String value;
  static TestType fromString(String value) => TestType.values.firstWhere(
    (t) => t.value == value, orElse: () => TestType.classTest);
  String get label => this == TestType.classTest ? 'Class Test' : 'Exam';
}

enum TestStatus {
  scheduled('scheduled'),
  postponed('postponed'),
  cancelled('cancelled');

  const TestStatus(this.value);
  final String value;
  static TestStatus fromString(String value) => TestStatus.values.firstWhere(
    (s) => s.value == value, orElse: () => TestStatus.scheduled);
  String get label {
    switch (this) {
      case TestStatus.scheduled: return 'Scheduled';
      case TestStatus.postponed: return 'Postponed';
      case TestStatus.cancelled: return 'Cancelled';
    }
  }
}

class ScheduledTest {
  ScheduledTest({
    String? id,
    required this.instituteId,
    this.academicSessionId,
    required this.classId,
    required this.subjectId,
    required this.teacherId,
    required this.testType,
    required this.title,
    required this.testDate,
    this.startTime,
    this.totalMarks,
    this.passingMarks,
    this.instructions,
    this.status = TestStatus.scheduled,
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
  final String? academicSessionId;
  final String classId;
  final String subjectId;
  final String teacherId;
  final TestType testType;
  final String title;
  final String testDate;
  final String? startTime;
  final double? totalMarks;
  final double? passingMarks;
  final String? instructions;
  final TestStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncStatus syncStatus;
  final bool isDeleted;
  final bool isSynced;

  factory ScheduledTest.fromMap(Map<String, dynamic> map) {
    return ScheduledTest(
      id: map['id'].toString(),
      instituteId: map['institute_id'] as String,
      academicSessionId: map['academic_session_id'] as String?,
      classId: map['class_id'] as String,
      subjectId: map['subject_id'] as String,
      teacherId: map['teacher_id'] as String,
      testType: TestType.fromString(map['test_type'] as String? ?? 'class_test'),
      title: map['title'] as String,
      testDate: map['test_date'] as String,
      startTime: map['start_time'] as String?,
      totalMarks: (map['total_marks'] as num?)?.toDouble(),
      passingMarks: (map['passing_marks'] as num?)?.toDouble(),
      instructions: map['instructions'] as String?,
      status: TestStatus.fromString(map['status'] as String? ?? 'scheduled'),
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
      'academic_session_id': academicSessionId,
      'class_id': classId,
      'subject_id': subjectId,
      'teacher_id': teacherId,
      'test_type': testType.value,
      'title': title,
      'test_date': testDate,
      'start_time': startTime,
      'total_marks': totalMarks,
      'passing_marks': passingMarks,
      'instructions': instructions,
      'status': status.value,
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
      'academic_session_id': academicSessionId,
      'class_id': classId,
      'subject_id': subjectId,
      'teacher_id': teacherId,
      'test_type': testType.value,
      'title': title,
      'test_date': testDate,
      'start_time': startTime,
      'total_marks': totalMarks,
      'passing_marks': passingMarks,
      'instructions': instructions,
      'status': status.value,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  ScheduledTest copyWith({
    String? id,
    String? instituteId,
    String? academicSessionId,
    String? classId,
    String? subjectId,
    String? teacherId,
    TestType? testType,
    String? title,
    String? testDate,
    String? startTime,
    double? totalMarks,
    double? passingMarks,
    String? instructions,
    TestStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    SyncStatus? syncStatus,
    bool? isDeleted,
    bool? isSynced,
  }) {
    return ScheduledTest(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      academicSessionId: academicSessionId ?? this.academicSessionId,
      classId: classId ?? this.classId,
      subjectId: subjectId ?? this.subjectId,
      teacherId: teacherId ?? this.teacherId,
      testType: testType ?? this.testType,
      title: title ?? this.title,
      testDate: testDate ?? this.testDate,
      startTime: startTime ?? this.startTime,
      totalMarks: totalMarks ?? this.totalMarks,
      passingMarks: passingMarks ?? this.passingMarks,
      instructions: instructions ?? this.instructions,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      isDeleted: isDeleted ?? this.isDeleted,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}

/// Represents a scheduled test with its associated topic IDs and titles
/// for UI display purposes.
class ScheduledTestWithTopics {
  const ScheduledTestWithTopics({
    required this.test,
    required this.topicIds,
    required this.topicTitles,
  });

  final ScheduledTest test;
  final List<String> topicIds;
  final List<String> topicTitles;

  String get topicTitlesString => topicTitles.join(', ');
}