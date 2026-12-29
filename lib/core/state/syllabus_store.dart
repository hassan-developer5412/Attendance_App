import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';

/// Manages subject chapters, topics, and syllabus coverage backed by
/// [SyllabusRepository].
///
/// Every mutation delegates persistence and sync scheduling to the repository,
/// then updates the in-memory projections and calls [notifyListeners].
class SyllabusStore extends ChangeNotifier {
  SyllabusStore({SyllabusRepository? repository})
      : _repository = repository ?? SyllabusRepository();

  final SyllabusRepository _repository;

  final List<SubjectChapter> _chapters = [];
  final List<SubjectTopic> _topics = [];
  final Map<String, int> _testCountByTopicId = {};

  /// All non-deleted chapters loaded from the local database.
  List<SubjectChapter> get chapters => List.unmodifiable(_chapters);

  /// All non-deleted topics loaded from the local database.
  List<SubjectTopic> get topics => List.unmodifiable(_topics);

  /// Non-deleted chapters for [subjectId], ordered by [SubjectChapter.chapterNumber].
  List<SubjectChapter> chaptersForSubject(String subjectId) {
    return _chapters
        .where((c) => !c.isDeleted && c.subjectId == subjectId)
        .toList()
      ..sort((a, b) => a.chapterNumber.compareTo(b.chapterNumber));
  }

  /// Non-deleted topics for [chapterId], ordered by [SubjectTopic.topicOrder].
  List<SubjectTopic> topicsForChapter(String chapterId) {
    return _topics
        .where((t) => !t.isDeleted && t.chapterId == chapterId)
        .toList()
      ..sort((a, b) => a.topicOrder.compareTo(b.topicOrder));
  }

  /// Non-deleted topics for [subjectId], ordered by chapter number then topic order.
  List<SubjectTopic> topicsForSubject(String subjectId) {
    final chapterOrder = <String, int>{
      for (final c in chaptersForSubject(subjectId)) c.id: c.chapterNumber,
    };
    return _topics
        .where((t) => !t.isDeleted && t.subjectId == subjectId)
        .toList()
      ..sort((a, b) {
        final cA = chapterOrder[a.chapterId] ?? 0;
        final cB = chapterOrder[b.chapterId] ?? 0;
        final cmp = cA.compareTo(cB);
        if (cmp != 0) return cmp;
        return a.topicOrder.compareTo(b.topicOrder);
      });
  }

  /// Number of non-cancelled scheduled tests that include [topicId].
  int testCountForTopic(String topicId) => _testCountByTopicId[topicId] ?? 0;

  /// Coverage summary for every active topic in [subjectId].
  List<TopicCoverageInfo> coverageForSubject(String subjectId) {
    return topicsForSubject(subjectId)
        .map(
          (topic) => TopicCoverageInfo(
            topic: topic,
            testCount: testCountForTopic(topic.id),
          ),
        )
        .toList();
  }

  /// Fraction of active topics in [subjectId] marked covered (`0.0` to `1.0`).
  double completionRatioForSubject(String subjectId) {
    final subjectTopics = topicsForSubject(subjectId);
    if (subjectTopics.isEmpty) return 0;
    final covered = subjectTopics.where((t) => t.isCovered).length;
    return covered / subjectTopics.length;
  }

  bool _listsEqual<T>(
    List<T> a,
    List<T> b,
    Map<String, dynamic> Function(T item) toMap,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(toMap(a[i]), toMap(b[i]))) return false;
    }
    return true;
  }

  /// Loads all active chapters, topics, and test coverage counts from SQLite.
  ///
  /// When [silent] is `true`, only calls [notifyListeners] if the loaded
  /// chapters, topics, or coverage counts actually changed.
  Future<void> init({bool silent = false}) async {
    final loadedChapters = await _repository.getAllChapters();
    final loadedCoverage = await _repository.getAllTopicCoverage();
    final loadedTopics = loadedCoverage.isNotEmpty
        ? loadedCoverage.map((c) => c.topic).toList()
        : await _repository.getAllTopics();
    final loadedCounts = <String, int>{
      for (final c in loadedCoverage) c.topic.id: c.testCount,
    };

    final changed = !silent ||
        !_listsEqual(_chapters, loadedChapters, (c) => c.toMap()) ||
        !_listsEqual(_topics, loadedTopics, (t) => t.toMap()) ||
        !mapEquals(_testCountByTopicId, loadedCounts);

    _chapters
      ..clear()
      ..addAll(loadedChapters);
    _topics
      ..clear()
      ..addAll(loadedTopics);
    _testCountByTopicId
      ..clear()
      ..addAll(loadedCounts);
    if (changed) {
      notifyListeners();
    }
  }

  /// Refreshes syllabus data from SQLite (e.g. after scheduled test updates or sync).
  Future<void> reload({bool silent = false}) => init(silent: silent);

  /// Refreshes coverage counts for [subjectId] directly from SQLite.
  Future<List<TopicCoverageInfo>> refreshSubjectCoverage(String subjectId) async {
    final coverage = await _repository.getTopicCoverageForSubject(subjectId);
    for (final info in coverage) {
      _testCountByTopicId[info.topic.id] = info.testCount;
      final idx = _topics.indexWhere((t) => t.id == info.topic.id);
      if (idx >= 0) {
        _topics[idx] = info.topic;
      }
    }
    notifyListeners();
    return coverage;
  }

  // ---------------------------------------------------------------------------
  // Chapter mutations
  // ---------------------------------------------------------------------------

  Future<SubjectChapter> addChapter({
    required String instituteId,
    required String subjectId,
    required String title,
    required int chapterNumber,
    String? description,
  }) async {
    final chapter = SubjectChapter(
      instituteId: instituteId,
      subjectId: subjectId,
      title: title.trim(),
      chapterNumber: chapterNumber,
      description: description?.trim(),
    );
    await _repository.insertChapter(chapter);
    _chapters.add(chapter);
    notifyListeners();
    return chapter;
  }

  Future<void> updateChapter(SubjectChapter updated) async {
    await _repository.updateChapter(updated);
    final idx = _chapters.indexWhere((c) => c.id == updated.id);
    if (idx >= 0) {
      _chapters[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> deleteChapter(String id) async {
    await _repository.softDeleteChapter(id);
    _chapters.removeWhere((c) => c.id == id);
    final removedTopicIds =
        _topics.where((t) => t.chapterId == id).map((t) => t.id).toSet();
    _topics.removeWhere((t) => t.chapterId == id);
    for (final topicId in removedTopicIds) {
      _testCountByTopicId.remove(topicId);
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Topic mutations
  // ---------------------------------------------------------------------------

  Future<SubjectTopic> addTopic({
    required String instituteId,
    required String subjectId,
    required String chapterId,
    required String title,
    required int topicOrder,
  }) async {
    final topic = SubjectTopic(
      instituteId: instituteId,
      subjectId: subjectId,
      chapterId: chapterId,
      title: title.trim(),
      topicOrder: topicOrder,
    );
    await _repository.insertTopic(topic);
    _topics.add(topic);
    _testCountByTopicId.putIfAbsent(topic.id, () => 0);
    notifyListeners();
    return topic;
  }

  Future<void> updateTopic(SubjectTopic updated) async {
    await _repository.updateTopic(updated);
    final idx = _topics.indexWhere((t) => t.id == updated.id);
    if (idx >= 0) {
      _topics[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> deleteTopic(String id) async {
    await _repository.softDeleteTopic(id);
    _topics.removeWhere((t) => t.id == id);
    _testCountByTopicId.remove(id);
    notifyListeners();
  }

  Future<void> setTopicCovered(String topicId, bool covered) async {
    await _repository.setTopicCovered(topicId, covered);
    final idx = _topics.indexWhere((t) => t.id == topicId);
    if (idx >= 0) {
      final now = DateTime.now().toUtc();
      _topics[idx] = _topics[idx].copyWith(
        isCovered: covered,
        coveredAt: covered ? now : null,
        updatedAt: now,
      );
      notifyListeners();
    }
  }
}
