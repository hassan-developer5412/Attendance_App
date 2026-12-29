import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';

/// Manages scheduled class tests and exams backed by [ScheduledTestRepository].
///
/// Reading cached tests works fully offline via SQLite, while publishing,
/// updating, rescheduling, cancelling, or deleting a test delegates to
/// [ScheduledTestRepository], which enforces RBAC and connectivity/Supabase
/// readiness before persisting.
class ScheduledTestStore extends ChangeNotifier {
  ScheduledTestStore({ScheduledTestRepository? repository})
      : _repository = repository ?? ScheduledTestRepository();

  final ScheduledTestRepository _repository;

  final List<ScheduledTestWithTopics> _tests = [];

  /// All non-deleted tests with their linked topic IDs and titles.
  List<ScheduledTestWithTopics> get testsWithTopics => List.unmodifiable(_tests);

  /// All non-deleted [ScheduledTest] items.
  List<ScheduledTest> get tests =>
      List.unmodifiable(_tests.map((item) => item.test));

  /// Returns the [ScheduledTestWithTopics] matching [id], or null if not found.
  ScheduledTestWithTopics? testById(String id) {
    if (id.isEmpty) return null;
    for (final item in _tests) {
      if (item.test.id == id) return item;
    }
    return null;
  }

  /// Active tests for [classId], ordered by date and start time.
  List<ScheduledTestWithTopics> testsForClass(String classId) {
    return _tests
        .where((item) =>
            !item.test.isDeleted &&
            item.test.classId == classId &&
            item.test.status != TestStatus.cancelled)
        .toList();
  }

  /// Active tests for [subjectId], ordered by date and start time.
  List<ScheduledTestWithTopics> testsForSubject(String subjectId) {
    return _tests.where(
      (item) =>
          !item.test.isDeleted &&
          item.test.subjectId == subjectId &&
          item.test.status != TestStatus.cancelled,
    ).toList();
  }

  /// Active tests for [teacherId], ordered by date and start time.
  List<ScheduledTestWithTopics> testsForTeacher(String teacherId) {
    return _tests.where(
      (item) =>
          !item.test.isDeleted &&
          item.test.teacherId == teacherId &&
          item.test.status != TestStatus.cancelled,
    ).toList();
  }

  /// Non-cancelled tests on or after today's ISO date (`YYYY-MM-DD`).
  List<ScheduledTestWithTopics> upcomingTests({
    String? classId,
    String? subjectId,
    String? teacherId,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final todayIso =
        '${current.year.toString().padLeft(4, '0')}-'
        '${current.month.toString().padLeft(2, '0')}-'
        '${current.day.toString().padLeft(2, '0')}';

    return _tests.where((item) {
      final test = item.test;
      if (test.isDeleted || test.status == TestStatus.cancelled) return false;
      if (test.testDate.compareTo(todayIso) < 0) return false;
      if (classId != null && test.classId != classId) return false;
      if (subjectId != null && test.subjectId != subjectId) return false;
      if (teacherId != null && test.teacherId != teacherId) return false;
      return true;
    }).toList();
  }

  bool _testsEqual(
    List<ScheduledTestWithTopics> a,
    List<ScheduledTestWithTopics> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].test.toMap(), b[i].test.toMap()) ||
          !listEquals(a[i].topicIds, b[i].topicIds) ||
          !listEquals(a[i].topicTitles, b[i].topicTitles)) {
        return false;
      }
    }
    return true;
  }

  /// Loads all non-deleted tests and their attached topics from SQLite.
  ///
  /// When [silent] is `true`, only calls [notifyListeners] if the loaded tests
  /// actually changed.
  Future<void> init({bool silent = false}) async {
    final loaded = await _repository.getAllWithTopics();
    final changed = !silent || !_testsEqual(_tests, loaded);
    _tests
      ..clear()
      ..addAll(loaded);
    if (changed) {
      notifyListeners();
    }
  }

  /// Alias for [init], used when refreshing after a sync pull.
  Future<void> reload({bool silent = false}) => init(silent: silent);

  /// Creates and publishes a new scheduled test with optional [topicIds].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<ScheduledTest> createTest({
    required String instituteId,
    String? academicSessionId,
    required String classId,
    required String subjectId,
    required String teacherId,
    required TestType testType,
    required String title,
    required String testDate,
    String? startTime,
    double? totalMarks,
    double? passingMarks,
    String? instructions,
    List<String> topicIds = const [],
  }) async {
    final test = ScheduledTest(
      instituteId: instituteId,
      academicSessionId: academicSessionId,
      classId: classId,
      subjectId: subjectId,
      teacherId: teacherId,
      testType: testType,
      title: title.trim(),
      testDate: testDate,
      startTime: startTime?.trim(),
      totalMarks: totalMarks,
      passingMarks: passingMarks,
      instructions: instructions?.trim(),
    );
    await _repository.insert(test, topicIds);
    await init();
    return test;
  }

  /// Updates an existing test and replaces its linked [topicIds].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> updateTest(ScheduledTest updated, List<String> topicIds) async {
    await _repository.update(updated, topicIds);
    await init();
  }

  /// Reschedules [testId] to [newDate] and [newStartTime].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> rescheduleTest(
    String testId,
    String newDate,
    String? newStartTime, {
    TestStatus status = TestStatus.postponed,
  }) async {
    await _repository.reschedule(
      testId,
      newDate,
      newStartTime,
      status: status,
    );
    await init();
  }

  /// Cancels [testId] by setting its status to [TestStatus.cancelled].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> cancelTest(String testId) async {
    await _repository.cancel(testId);
    await init();
  }

  /// Updates the status of [testId].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> updateTestStatus(String testId, TestStatus status) async {
    await _repository.updateStatus(testId, status);
    await init();
  }

  /// Soft-deletes [id].
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> deleteTest(String id) async {
    await _repository.softDelete(id);
    _tests.removeWhere((item) => item.test.id == id);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // TEST RESULTS & TOPIC ASSESSMENTS
  // ---------------------------------------------------------------------------

  /// Publishes test results and topic assessments for a scheduled test.
  ///
  /// Propagates [TestOfflineException] when offline or unauthenticated.
  Future<void> publishTestResults({
    required String scheduledTestId,
    required List<TestResult> results,
    required List<StudentTopicAssessment> assessments,
  }) async {
    await _repository.publishTestResults(
      scheduledTestId: scheduledTestId,
      results: results,
      assessments: assessments,
    );
  }

  /// Gets all test results with their topic assessments for a scheduled test.
  Future<List<TestResultWithAssessments>> getResultsWithAssessmentsForTest(
    String scheduledTestId,
  ) async {
    return _repository.getResultsWithAssessmentsForTest(scheduledTestId);
  }

  /// Gets a specific student's test result for a scheduled test.
  Future<TestResult?> getResultForStudent(
    String scheduledTestId,
    String studentId,
  ) async {
    return _repository.getResultForStudent(scheduledTestId, studentId);
  }

  /// Gets topic assessments for a specific student in a scheduled test.
  Future<List<StudentTopicAssessment>> getAssessmentsForStudentInTest(
    String scheduledTestId,
    String studentId,
  ) async {
    return _repository.getAssessmentsForStudentInTest(scheduledTestId, studentId);
  }

  /// Gets all test results for a specific student across all tests.
  Future<List<TestResult>> getResultsForStudent(String studentId) async {
    return _repository.getResultsForStudent(studentId);
  }

  /// Gets all topic assessments for a specific student across all tests.
  Future<List<StudentTopicAssessment>> getAssessmentsForStudent(
    String studentId,
  ) async {
    return _repository.getAssessmentsForStudent(studentId);
  }

  /// Gets aggregated topic strengths/weaknesses for a student within a subject.
  Future<List<StudentTopicAggregate>> getTopicAggregatesForStudentInSubject(
    String studentId,
    String subjectId,
  ) async {
    return _repository.getTopicAggregatesForStudentInSubject(
      studentId,
      subjectId,
    );
  }
}
