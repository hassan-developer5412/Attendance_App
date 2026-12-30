import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';

/// Teacher page: enter marks + per-topic readiness for all students of a
/// [ScheduledTest], then publish results + topic assessments via
/// [ScheduledTestStore.publishTestResults] and auto-generate a [Notice] via
/// [NoticeStore.addTestNotice].
class TestResultsEntryPage extends StatefulWidget {
  const TestResultsEntryPage({
    super.key,
    required this.test,
  });

  final ScheduledTestWithTopics test;

  @override
  State<TestResultsEntryPage> createState() => _TestResultsEntryPageState();
}

class _TestResultsEntryPageState extends State<TestResultsEntryPage> {
  final _formKey = GlobalKey<FormState>();

  // Per-student editable state
  late final Map<String, _StudentEditorState> _editors;

  // Students in the class (resolved lazily)
  List<Student> _students = [];
  bool _studentsLoaded = false;
  bool _isAuthorized = false;

  // Topic readiness defaults from the bulk bar
  TopicReadinessLevel? _bulkDefaultLevel;

  // Publishing state
  bool _isPublishing = false;
  String? _publishError;

  // Whether results are already published (loaded from repository)
  bool _alreadyPublished = false;

  bool _canEnterResults({
    required InstituteStore instituteStore,
    RBACStore? rbacStore,
    AuthStore? authStore,
  }) {
    final test = widget.test.test;
    final schoolClass = instituteStore.classById(test.classId);
    final subject = instituteStore.subjectById(test.subjectId);
    final deptId = schoolClass?.departmentId ?? subject?.departmentId;

    final uid =
        authStore?.currentUser?.id ?? PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return false;
    }

    if (!PermissionService.instance.hasPermission(
      PermissionCodes.testManage,
      userId: uid,
      departmentId: deptId,
    )) {
      return false;
    }

    final effectiveRoles =
        (rbacStore != null && rbacStore.currentUserRoles.isNotEmpty)
            ? rbacStore.currentUserRoles
            : PermissionService.instance
                .roleIdsForUser(uid)
                .map((id) =>
                    PermissionService.instance.roleById(id) ??
                    PermissionService.instance.roleByCode(id))
                .whereType<Role>()
                .where((r) => !r.isDeleted)
                .toList();

    if (effectiveRoles.isEmpty) return false;

    if (PermissionService.instance.isSuperAdmin(userId: uid) ||
        effectiveRoles.any((r) => r.isInstituteWide)) {
      return true;
    }

    final effectiveDeptIds =
        (rbacStore != null && rbacStore.currentUserDepartmentIds.isNotEmpty)
            ? rbacStore.currentUserDepartmentIds.toSet()
            : PermissionService.instance.departmentIdsForUser(uid).toSet();

    final isDeptScoped =
        effectiveRoles.any((r) => r.code == 'hod' || r.isCustom);
    if (isDeptScoped &&
        deptId != null &&
        deptId.isNotEmpty &&
        effectiveDeptIds.contains(deptId)) {
      return true;
    }

    Teacher? currentTeacher;
    for (final t in instituteStore.teachers) {
      if (!t.isDeleted && t.userId == uid) {
        currentTeacher = t;
        break;
      }
    }
    if (currentTeacher != null && test.teacherId == currentTeacher.id) {
      return true;
    }

    return false;
  }

  @override
  void initState() {
    super.initState();
    _editors = {};
    _loadStudentsAndExistingResults();
  }

  @override
  void dispose() {
    for (final editor in _editors.values) {
      editor.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStudentsAndExistingResults() async {
    final testStore = context.read<ScheduledTestStore>();
    final instituteStore = context.read<InstituteStore>();
    RBACStore? rbacStore;
    try {
      rbacStore = Provider.of<RBACStore>(context, listen: false);
    } catch (_) {}
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: false);
    } catch (_) {}

    if (!_canEnterResults(
      instituteStore: instituteStore,
      rbacStore: rbacStore,
      authStore: authStore,
    )) {
      if (mounted) {
        setState(() {
          _isAuthorized = false;
          _studentsLoaded = true;
        });
      }
      return;
    }

    final test = widget.test.test;

    // Load students for the class
    final students = instituteStore.studentsForClass(test.classId);
    for (final student in students.where((s) => !s.isDeleted && s.isActive)) {
      _editors.putIfAbsent(
        student.id,
        () => _StudentEditorState(
          student: student,
          totalMarks: test.totalMarks,
          topicIds: widget.test.topicIds,
          topicTitles: widget.test.topicTitles,
          defaultLevel: _bulkDefaultLevel,
        )..initDefaults(),
      );
    }

    // Load existing published results & topic assessments if any
    bool hasPublished = false;
    try {
      final existing =
          await testStore.getResultsWithAssessmentsForTest(test.id);
      if (existing.isNotEmpty) {
        hasPublished = true;
        for (final entry in existing) {
          final editor = _editors[entry.result.studentId];
          if (editor == null) continue;
          editor.isAbsent = entry.result.isAbsent;
          if (!entry.result.isAbsent && entry.result.marksObtained != null) {
            editor.marksController.text =
                _formatMarks(entry.result.marksObtained!);
          }
          if (entry.result.remarks != null) {
            editor.remarksController.text = entry.result.remarks!;
          }
          final levelByTopicId = {
            for (final a in entry.assessments) a.topicId: a.readinessLevel,
          };
          for (var i = 0; i < widget.test.topicIds.length; i++) {
            final level = levelByTopicId[widget.test.topicIds[i]];
            if (level != null && i < editor.topicLevels.length) {
              editor.topicLevels[i] = level;
            }
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isAuthorized = true;
        _students = students;
        _studentsLoaded = true;
        _alreadyPublished = hasPublished;
      });
    }
  }

  List<Student> get _visibleStudents =>
      _students.where((s) => !s.isDeleted && s.isActive).toList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final test = widget.test.test;

    final instituteStore = context.watch<InstituteStore>();
    RBACStore? rbacStore;
    try {
      rbacStore = Provider.of<RBACStore>(context, listen: true);
    } catch (_) {}
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: true);
    } catch (_) {}

    final canEdit = _canEnterResults(
      instituteStore: instituteStore,
      rbacStore: rbacStore,
      authStore: authStore,
    );

    final subject = instituteStore.subjectById(test.subjectId);
    final schoolClass = instituteStore.classById(test.classId);
    final subjectLabel =
        subject != null ? '${subject.name} (${subject.code})' : test.subjectId;
    final classLabel =
        schoolClass?.displayName ?? instituteStore.classLabel(test.classId);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Enter Results — ${test.title}',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          if (_alreadyPublished)
            Tooltip(
              message: 'Results already published',
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.45),
                  ),
                ),
                child: const Text(
                  'Published',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.info_outline_rounded),
            tooltip: 'Help',
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: 'Test Results Entry',
              applicationVersion: '',
              children: [
                const Text(
                  'Enter marks and per-topic preparation ratings for every '
                  'student in the class. Use the bulk default bar to pre-fill '
                  'all students with one readiness level, then customize '
                  'individual students as needed. Publish once complete.',
                ),
              ],
            ),
          ),
        ],
      ),
      body: !_studentsLoaded
          ? const Center(child: CircularProgressIndicator())
          : (!canEdit || !_isAuthorized)
              ? _buildAccessDenied(theme, colorScheme)
              : _buildBody(theme, colorScheme, test, subjectLabel, classLabel),
    );
  }

  Widget _buildAccessDenied(ThemeData theme, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 56,
              color: colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              'Access Denied',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'You do not have permission to enter or publish results for this '
              'test. Only the assigned teacher, department head, or an '
              'administrator can access results entry.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    ThemeData theme,
    ColorScheme colorScheme,
    ScheduledTest test,
    String subjectLabel,
    String classLabel,
  ) {
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          // Test header summary card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            test.title,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$subjectLabel • $classLabel',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      _ResultsStatusPill(published: _alreadyPublished),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      _MetaChip(
                        icon: Icons.event_rounded,
                        label: DateFormat('EEE, d MMM yyyy')
                            .format(DateTime.tryParse(test.testDate) ?? DateTime.now()),
                      ),
                      if (test.startTime != null && test.startTime!.isNotEmpty)
                        _MetaChip(
                          icon: Icons.schedule_rounded,
                          label: test.startTime!,
                        ),
                      _MetaChip(
                        icon: Icons.quiz_outlined,
                        label: test.testType.label,
                      ),
                      if (test.totalMarks != null)
                        _MetaChip(
                          icon: Icons.grading_rounded,
                          label:
                              'Total: ${_formatMarks(test.totalMarks!)}',
                        ),
                      if (test.passingMarks != null)
                        _MetaChip(
                          icon: Icons.check_circle_outline_rounded,
                          label:
                              'Passing: ${_formatMarks(test.passingMarks!)}',
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Quick Bulk Default Bar
          if (_visibleStudents.isNotEmpty) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Set Class Default',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Pre-fill all students with one topic readiness level, '
                      'then customize individual students below.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (widget.test.topicTitles.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: widget.test.topicTitles
                            .map(
                              (title) => Chip(
                                label: Text(
                                  title,
                                  style: theme.textTheme.bodySmall,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            )
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final level in TopicReadinessLevel.values)
                          _BulkDefaultChip(
                            level: level,
                            selected: _bulkDefaultLevel == level,
                            onTap: () {
                              setState(() {
                                if (_bulkDefaultLevel == level) {
                                  _bulkDefaultLevel = null;
                                  for (final editor in _editors.values) {
                                    editor.clearDefault();
                                  }
                                } else {
                                  _bulkDefaultLevel = level;
                                  for (final editor in _editors.values) {
                                    editor.setDefault(level);
                                  }
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    if (_bulkDefaultLevel != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          label: const Text('Clear Default'),
                          onPressed: () {
                            setState(() {
                              _bulkDefaultLevel = null;
                              for (final editor in _editors.values) {
                                editor.clearDefault();
                              }
                            });
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],

          // Per-student result cards
          if (_visibleStudents.isEmpty)
            const _ResultsNotPublishedCard()
          else ...[
            Text(
              'Student Results (${_visibleStudents.length})',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            ..._visibleStudents.map((student) {
              final editor = _editors.putIfAbsent(
                student.id,
                () => _StudentEditorState(
                  student: student,
                  totalMarks: test.totalMarks,
                  topicIds: widget.test.topicIds,
                  topicTitles: widget.test.topicTitles,
                  defaultLevel: _bulkDefaultLevel,
                ),
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _StudentResultCard(
                  key: ValueKey('student_${student.id}'),
                  editor: editor,
                  test: test,
                  topicIds: widget.test.topicIds,
                  topicTitles: widget.test.topicTitles,
                  topicReadinessColors: _topicReadinessColors,
                ),
              );
            }),
            const SizedBox(height: 20),
          ],

          // Publish action
          if (_visibleStudents.isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              child: OnlineActionGuard.builder(
                builder: (context, isOnline) => FilledButton.icon(
                  key: const ValueKey('publish_results_button'),
                  onPressed: (_isPublishing || !isOnline) ? null : _publishResults,
                  icon: _isPublishing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.publish_rounded, size: 18),
                  label: Text(
                    _isPublishing
                        ? 'Publishing...'
                        : _alreadyPublished
                            ? 'Update Results'
                            : 'Publish Results',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
            if (_publishError != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colorScheme.error),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      color: colorScheme.error,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _publishError!,
                        style: TextStyle(
                          color: colorScheme.error,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
      ),
    );
  }

  static const Map<TopicReadinessLevel, Color> _topicReadinessColors = {
    TopicReadinessLevel.wellPrepared: Colors.green,
    TopicReadinessLevel.partlyPrepared: Colors.amber,
    TopicReadinessLevel.needsAttention: Colors.red,
  };

  Future<void> _publishResults() async {
    final instituteStore = context.read<InstituteStore>();
    RBACStore? rbacStore;
    try {
      rbacStore = Provider.of<RBACStore>(context, listen: false);
    } catch (_) {}
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: false);
    } catch (_) {}

    if (!_canEnterResults(
      instituteStore: instituteStore,
      rbacStore: rbacStore,
      authStore: authStore,
    )) {
      setState(() {
        _publishError =
            'You do not have permission to enter or publish results for this test.';
      });
      return;
    }

    if (!OnlineActionGuard.ensureOnline(context)) return;
    if (!(_formKey.currentState?.validate() ?? true)) {
      return;
    }

    final testStore = context.read<ScheduledTestStore>();
    NoticeStore? noticeStore;
    try {
      noticeStore = Provider.of<NoticeStore>(context, listen: false);
    } catch (_) {}
    final test = widget.test.test;

    setState(() {
      _isPublishing = true;
      _publishError = null;
    });

    try {
      final now = DateTime.now().toUtc();
      final results = <TestResult>[];
      final assessments = <StudentTopicAssessment>[];

      for (final student in _visibleStudents) {
        final editor = _editors[student.id]!;
        final marks = editor.marksController.text.trim().isEmpty
            ? null
            : double.tryParse(editor.marksController.text.trim());
        final isAbsent = editor.isAbsent;
        final remarks = editor.remarksController.text.trim().isEmpty
            ? null
            : editor.remarksController.text.trim();

        results.add(
          TestResult(
            instituteId: test.instituteId,
            scheduledTestId: test.id,
            studentId: student.id,
            marksObtained: marks,
            isAbsent: isAbsent,
            remarks: remarks,
            publishedAt: now,
          ),
        );

        for (var i = 0; i < widget.test.topicIds.length; i++) {
          assessments.add(
            StudentTopicAssessment(
              instituteId: test.instituteId,
              scheduledTestId: test.id,
              studentId: student.id,
              topicId: widget.test.topicIds[i],
              readinessLevel: editor.topicLevels[i],
            ),
          );
        }
      }

      await testStore.publishTestResults(
        scheduledTestId: test.id,
        results: results,
        assessments: assessments,
      );

      // Auto-generate notice
      final schoolClass = instituteStore.classById(test.classId);
      final subject = instituteStore.subjectById(test.subjectId);
      final classLabel =
          schoolClass?.displayName ?? instituteStore.classLabel(test.classId);
      final subjectLabel = subject != null
          ? '${subject.name} (${subject.code})'
          : test.subjectId;
      final user = authStore?.currentUser;

      final title =
          'Results Published: ${test.title} ($classLabel)';
      final body = StringBuffer()
        ..writeln('Results and topic-wise preparation feedback for "${test.title}" have been published.')
        ..writeln()
        ..writeln('Type: ${test.testType.label}')
        ..writeln('Class: $classLabel')
        ..writeln('Subject: $subjectLabel')
        ..writeln('Date: ${DateFormat('EEE, d MMM yyyy').format(DateTime.tryParse(test.testDate) ?? DateTime.now())}');
      if (test.totalMarks != null || test.passingMarks != null) {
        body.writeln();
        body.writeln('Marks: ${[
          if (test.totalMarks != null) 'Total: ${_formatMarks(test.totalMarks!)}',
          if (test.passingMarks != null) 'Passing: ${_formatMarks(test.passingMarks!)}',
        ].join(' • ')}');
      }
      body.writeln();
      body.writeln('Log in to the Student / Parent Portal to view marks and topic readiness ratings.');

      if (noticeStore != null) {
        await noticeStore.addTestNotice(
          instituteId: test.instituteId,
          title: title,
          body: body.toString().trim(),
          publishedBy: user?.id ?? test.teacherId,
          publishedByName: user?.displayName,
          targetRole: 'all',
          departmentId: schoolClass?.departmentId ?? subject?.departmentId,
        );
      }

      if (mounted) {
        setState(() {
          _isPublishing = false;
          _alreadyPublished = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Results published! Students and parents have been notified.',
            ),
            backgroundColor: Colors.green,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on TestOfflineException catch (e) {
      if (mounted) {
        setState(() {
          _isPublishing = false;
          _publishError = e.message;
        });
      }
    } on PermissionDeniedException catch (e) {
      if (mounted) {
        setState(() {
          _isPublishing = false;
          _publishError =
              'Permission denied: ${e.permissionCode}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPublishing = false;
          _publishError = 'Failed to publish results: $e';
        });
      }
    }
  }
}

/// Holds editable state for a single student's result card.
class _StudentEditorState {
  _StudentEditorState({
    required this.student,
    required this.totalMarks,
    required this.topicIds,
    required this.topicTitles,
    this.defaultLevel,
  });

  final Student student;
  final double? totalMarks;
  final List<String> topicIds;
  final List<String> topicTitles;
  final TopicReadinessLevel? defaultLevel;

  final marksController = TextEditingController();
  final remarksController = TextEditingController();
  bool isAbsent = false;
  final List<TopicReadinessLevel> topicLevels = [];

  void setDefault(TopicReadinessLevel level) {
    for (var i = 0; i < topicLevels.length; i++) {
      topicLevels[i] = level;
    }
  }

  void clearDefault() {
    for (var i = 0; i < topicLevels.length; i++) {
      topicLevels[i] = TopicReadinessLevel.needsAttention;
    }
  }

  void initDefaults() {
    if (topicLevels.isNotEmpty) return;
    final fallback = defaultLevel ?? TopicReadinessLevel.needsAttention;
    topicLevels.addAll(List.filled(topicIds.length, fallback));
  }

  void dispose() {
    marksController.dispose();
    remarksController.dispose();
  }
}

/// A single student's result & topic readiness card.
class _StudentResultCard extends StatefulWidget {
  const _StudentResultCard({
    super.key,
    required this.editor,
    required this.test,
    required this.topicIds,
    required this.topicTitles,
    required this.topicReadinessColors,
  });

  final _StudentEditorState editor;
  final ScheduledTest test;
  final List<String> topicIds;
  final List<String> topicTitles;
  final Map<TopicReadinessLevel, Color> topicReadinessColors;

  @override
  State<_StudentResultCard> createState() => _StudentResultCardState();
}

class _StudentResultCardState extends State<_StudentResultCard> {
  @override
  void initState() {
    super.initState();
    widget.editor.initDefaults();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final editor = widget.editor;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Student identity row
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: colorScheme.primaryContainer,
                  child: Text(
                    editor.student.name.isNotEmpty
                        ? editor.student.name[0].toUpperCase()
                        : 'S',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        editor.student.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Roll No: ${editor.student.rollNumber}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // Absent switch
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Absent'),
                    const SizedBox(width: 8),
                    Switch(
                      value: editor.isAbsent,
                      onChanged: (val) {
                        setState(() {
                          editor.isAbsent = val;
                          if (val) {
                            editor.marksController.clear();
                          }
                        });
                      },
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Marks Obtained field
            TextFormField(
              controller: editor.marksController,
              enabled: !editor.isAbsent,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Marks Obtained',
                hintText: widget.test.totalMarks != null
                    ? '0 / ${_formatMarks(widget.test.totalMarks!)}'
                    : 'Enter marks',
                prefixIcon: const Icon(Icons.numbers_rounded, size: 20),
                suffixText: widget.test.totalMarks != null
                    ? '/${_formatMarks(widget.test.totalMarks!)}'
                    : null,
                filled: editor.isAbsent,
                fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              ),
              validator: editor.isAbsent
                  ? null
                  : (val) {
                      if (val == null || val.trim().isEmpty) return null;
                      final marks = double.tryParse(val.trim());
                      if (marks == null) return 'Enter a number';
                      if (marks < 0) return 'Marks >= 0';
                      if (widget.test.totalMarks != null &&
                          marks > widget.test.totalMarks!) {
                        return 'Marks <= ${widget.test.totalMarks!.toInt()}';
                      }
                      return null;
                    },
            ),
            const SizedBox(height: 12),

            // Remarks
            TextFormField(
              controller: editor.remarksController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Remarks (optional)',
                hintText: 'e.g., Good effort, needs practice on...',
                prefixIcon: Icon(Icons.comment_rounded, size: 20),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),

            // Topic readiness selectors
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Topic Readiness',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: List.generate(
                          widget.topicIds.length,
                          (i) {
                            final topicId = widget.topicIds[i];
                            final topicTitle = i < widget.topicTitles.length
                                ? widget.topicTitles[i]
                                : topicId;
                            final currentLevel = editor.topicLevels[i];
                            return _TopicReadinessChip(
                              topicTitle: topicTitle,
                              level: currentLevel,
                              colors: widget.topicReadinessColors,
                              onChanged: (level) {
                                setState(() {
                                  editor.topicLevels[i] = level;
                                });
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Formats marks for display (whole numbers when possible).
String _formatMarks(double value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }
  return value.toStringAsFixed(1);
}

/// Widget shown when results have not yet been published for a test.
class _ResultsNotPublishedCard extends StatelessWidget {
  const _ResultsNotPublishedCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.assessment_outlined,
              size: 44,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 12),
            Text(
              'Results Not Published',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Enter marks and topic readiness ratings below, then publish to share with students and parents.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Status pill shown on test cards to indicate whether results are published.
class _ResultsStatusPill extends StatelessWidget {
  const _ResultsStatusPill({required this.published});

  final bool published;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: published
            ? Colors.green.withValues(alpha: 0.14)
            : Colors.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: published
              ? Colors.green.withValues(alpha: 0.45)
              : Colors.amber.withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        published ? 'Results Published' : 'Pending Results',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Metadata chip for test header.
class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
          ),
        ],
      ),
    );
  }
}

/// 3-option segmented chip for topic readiness level.
class _TopicReadinessChip extends StatelessWidget {
  const _TopicReadinessChip({
    required this.topicTitle,
    required this.level,
    required this.colors,
    required this.onChanged,
  });

  final String topicTitle;
  final TopicReadinessLevel level;
  final Map<TopicReadinessLevel, Color> colors;
  final ValueChanged<TopicReadinessLevel> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final levelColor = colors[level] ?? Colors.grey;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          topicTitle,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
        const SizedBox(height: 6),
        if (AppResponsive.isMobile(context))
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final option in const [
                (
                  TopicReadinessLevel.wellPrepared,
                  'Well Prepared',
                  Icons.check_circle_rounded,
                ),
                (
                  TopicReadinessLevel.partlyPrepared,
                  'Partly Prepared',
                  Icons.remove_circle_rounded,
                ),
                (
                  TopicReadinessLevel.needsAttention,
                  'Needs Attention',
                  Icons.error_rounded,
                ),
              ])
                ChoiceChip(
                  avatar: Icon(
                    option.$3,
                    size: 14,
                    color: level == option.$1
                        ? Colors.white
                        : (colors[option.$1] ?? Colors.grey),
                  ),
                  label: Text(option.$2),
                  showCheckmark: false,
                  selected: level == option.$1,
                  selectedColor: colors[option.$1] ?? Colors.grey,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: level == option.$1 ? Colors.white : null,
                  ),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onChanged(option.$1),
                ),
            ],
          )
        else
          SegmentedButton<TopicReadinessLevel>(
            segments: const [
              ButtonSegment(
                value: TopicReadinessLevel.wellPrepared,
                label: Text('Well Prepared'),
                icon: Icon(Icons.check_circle_rounded, size: 14),
              ),
              ButtonSegment(
                value: TopicReadinessLevel.partlyPrepared,
                label: Text('Partly Prepared'),
                icon: Icon(Icons.remove_circle_rounded, size: 14),
              ),
              ButtonSegment(
                value: TopicReadinessLevel.needsAttention,
                label: Text('Needs Attention'),
                icon: Icon(Icons.error_rounded, size: 14),
              ),
            ],
            selected: {level},
            onSelectionChanged: (newSelection) {
              if (newSelection.isNotEmpty) {
                onChanged(newSelection.first);
              }
            },
            style: SegmentedButton.styleFrom(
              backgroundColor: levelColor.withValues(alpha: 0.1),
              selectedBackgroundColor: levelColor,
              selectedForegroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
            ),
          ),
      ],
    );
  }
}

/// Quick default selector chip for the bulk bar.
class _BulkDefaultChip extends StatelessWidget {
  const _BulkDefaultChip({
    required this.level,
    required this.selected,
    required this.onTap,
  });

  final TopicReadinessLevel level;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (level) {
      TopicReadinessLevel.wellPrepared => Colors.green,
      TopicReadinessLevel.partlyPrepared => Colors.amber,
      TopicReadinessLevel.needsAttention => Colors.red,
    };
    return ChoiceChip(
      label: Text(level.displayLabel),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: color,
      labelStyle: TextStyle(
        color: selected ? Colors.white : null,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}