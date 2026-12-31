import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/test_results_entry_page.dart';

/// Offline error message surfaced when attempting to publish, reschedule, or
/// cancel a test without an active internet/Supabase connection.
const String kTestOfflineWarningMessage =
    'An active internet connection is required to publish test updates to students and parents.';

/// Lifecycle event used when generating an automatic [Notice] for a test.
enum TestNoticeEvent {
  scheduled,
  rescheduled,
  postponed,
  cancelled,
}

/// Formats automatic [Notice] titles and bodies for scheduled test lifecycle
/// changes so they surface clearly in Student and Parent portals.
class TestNoticeFormatter {
  TestNoticeFormatter._();

  static String formatDisplayDate(String isoDate) {
    final parsed = DateTime.tryParse(isoDate);
    if (parsed == null) return isoDate;
    return DateFormat('EEE, d MMM yyyy').format(parsed);
  }

  static String buildTitle({
    required TestNoticeEvent event,
    required TestType testType,
    required String subjectLabel,
    required String classLabel,
  }) {
    final prefix = switch (event) {
      TestNoticeEvent.scheduled => 'New ${testType.label}',
      TestNoticeEvent.rescheduled => 'Rescheduled ${testType.label}',
      TestNoticeEvent.postponed => 'Postponed ${testType.label}',
      TestNoticeEvent.cancelled => 'Cancelled ${testType.label}',
    };
    return '$prefix: $subjectLabel ($classLabel)';
  }

  static String buildBody({
    required TestNoticeEvent event,
    required ScheduledTest test,
    required String subjectLabel,
    required String classLabel,
    required List<String> topicIds,
    required SyllabusStore syllabusStore,
    List<String> fallbackTopicTitles = const [],
  }) {
    final actionText = switch (event) {
      TestNoticeEvent.scheduled => 'A new ${test.testType.label} has been scheduled.',
      TestNoticeEvent.rescheduled =>
        'The ${test.testType.label} schedule has been updated.',
      TestNoticeEvent.postponed =>
        'The ${test.testType.label} has been postponed to ${formatDisplayDate(test.testDate)}.',
      TestNoticeEvent.cancelled =>
        'The ${test.testType.label} scheduled for ${formatDisplayDate(test.testDate)} has been cancelled.',
    };

    final buffer = StringBuffer()
      ..writeln(actionText)
      ..writeln()
      ..writeln('Title: ${test.title}')
      ..writeln('Type: ${test.testType.label}')
      ..writeln('Class: $classLabel')
      ..writeln('Subject: $subjectLabel')
      ..writeln('Date: ${formatDisplayDate(test.testDate)}');

    if (test.startTime != null && test.startTime!.trim().isNotEmpty) {
      buffer.writeln('Time / Period: ${test.startTime!.trim()}');
    }

    if (test.totalMarks != null || test.passingMarks != null) {
      final marksParts = <String>[];
      if (test.totalMarks != null) {
        marksParts.add('Total: ${_formatMarks(test.totalMarks!)}');
      }
      if (test.passingMarks != null) {
        marksParts.add('Passing: ${_formatMarks(test.passingMarks!)}');
      }
      buffer.writeln('Marks: ${marksParts.join(' • ')}');
    }

    if (event != TestNoticeEvent.scheduled) {
      buffer.writeln('Status: ${test.status.label}');
    }

    final syllabusLines = _formatCoveredSyllabus(
      subjectId: test.subjectId,
      topicIds: topicIds,
      syllabusStore: syllabusStore,
      fallbackTopicTitles: fallbackTopicTitles,
    );
    if (syllabusLines.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('Syllabus Covered:');
      for (final line in syllabusLines) {
        buffer.writeln('• $line');
      }
    }

    if (test.instructions != null && test.instructions!.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('Instructions: ${test.instructions!.trim()}');
    }

    return buffer.toString().trim();
  }

  static List<String> _formatCoveredSyllabus({
    required String subjectId,
    required List<String> topicIds,
    required SyllabusStore syllabusStore,
    required List<String> fallbackTopicTitles,
  }) {
    if (topicIds.isEmpty && fallbackTopicTitles.isEmpty) return const [];

    final chapters = syllabusStore.chaptersForSubject(subjectId);
    final chapterById = {for (final c in chapters) c.id: c};
    final topics = syllabusStore.topicsForSubject(subjectId);
    final topicById = {for (final t in topics) t.id: t};

    final topicsByChapterId = <String, List<SubjectTopic>>{};
    final unmatchedTopics = <String>[];

    for (final id in topicIds) {
      final topic = topicById[id];
      if (topic != null) {
        topicsByChapterId.putIfAbsent(topic.chapterId, () => []).add(topic);
      }
    }

    if (topicsByChapterId.isEmpty && fallbackTopicTitles.isNotEmpty) {
      return fallbackTopicTitles;
    }

    final sortedChapterIds = topicsByChapterId.keys.toList()
      ..sort((a, b) {
        final numA = chapterById[a]?.chapterNumber ?? 0;
        final numB = chapterById[b]?.chapterNumber ?? 0;
        return numA.compareTo(numB);
      });

    final lines = <String>[];
    for (final chapterId in sortedChapterIds) {
      final chapter = chapterById[chapterId];
      final chapterTopics = topicsByChapterId[chapterId]!
        ..sort((a, b) => a.topicOrder.compareTo(b.topicOrder));
      final topicNames = chapterTopics.map((t) => t.title).join(', ');
      if (chapter != null) {
        lines.add('Ch. ${chapter.chapterNumber} (${chapter.title}): $topicNames');
      } else {
        lines.add(topicNames);
      }
    }

    if (lines.isEmpty && unmatchedTopics.isNotEmpty) {
      lines.addAll(unmatchedTopics);
    }

    return lines;
  }

  static String _formatMarks(double value) {
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toStringAsFixed(1);
  }
}

/// Resolves role-based subject, class, department, and teacher context for
/// test scheduling and management.
class _TestSchedulingContext {
  const _TestSchedulingContext({
    required this.isInstituteWide,
    required this.isHodOrDeptScoped,
    required this.allowedDepartmentIds,
    required this.currentTeacher,
    required this.allowedSubjects,
    required this.allowedClasses,
  });

  final bool isInstituteWide;
  final bool isHodOrDeptScoped;
  final Set<String> allowedDepartmentIds;
  final Teacher? currentTeacher;
  final List<Subject> allowedSubjects;
  final List<SchoolClass> allowedClasses;

  bool get canAssignOtherTeacher => isInstituteWide || isHodOrDeptScoped;

  bool canViewTest(
    ScheduledTest test, {
    required InstituteStore instituteStore,
  }) {
    if (isInstituteWide) {
      return true;
    }

    final schoolClass = instituteStore.classById(test.classId);
    final subject = instituteStore.subjectById(test.subjectId);
    final deptId = schoolClass?.departmentId ?? subject?.departmentId;

    if (isHodOrDeptScoped) {
      if (currentTeacher != null && test.teacherId == currentTeacher!.id) {
        return true;
      }
      if (allowedClasses.isEmpty) {
        return false;
      }
      if (deptId != null &&
          deptId.isNotEmpty &&
          allowedDepartmentIds.contains(deptId)) {
        return true;
      }
      return false;
    }

    if (currentTeacher != null) {
      if (test.teacherId == currentTeacher!.id) return true;
      if (allowedSubjects.any((s) => s.id == test.subjectId)) return true;
    }
    return false;
  }

  bool canManageTest(
    ScheduledTest test, {
    required InstituteStore instituteStore,
  }) {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return false;
    }

    if (!PermissionService.instance.hasPermission(
      PermissionCodes.testManage,
      userId: uid,
    )) {
      return false;
    }

    if (isInstituteWide) {
      return true;
    }

    final schoolClass = instituteStore.classById(test.classId);
    final subject = instituteStore.subjectById(test.subjectId);
    final deptId = schoolClass?.departmentId ?? subject?.departmentId;

    if (isHodOrDeptScoped) {
      final classDept = schoolClass?.departmentId;
      final subjectDept = subject?.departmentId;
      final classAllowed = classDept == null ||
          classDept.isEmpty ||
          allowedDepartmentIds.contains(classDept);
      final subjectAllowed = subjectDept == null ||
          subjectDept.isEmpty ||
          allowedDepartmentIds.contains(subjectDept);
      if (deptId != null &&
          deptId.isNotEmpty &&
          classAllowed &&
          subjectAllowed &&
          PermissionService.instance.hasPermission(
            PermissionCodes.testManage,
            userId: uid,
            departmentId: deptId,
          )) {
        return true;
      }
    }

    if (currentTeacher != null && test.teacherId == currentTeacher!.id) {
      return true;
    }

    return false;
  }

  static _TestSchedulingContext resolve({
    required AuthStore? authStore,
    required RBACStore? rbacStore,
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
  }) {
    final currentUser = authStore?.currentUser;
    final uid = currentUser?.id ?? PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return const _TestSchedulingContext(
        isInstituteWide: false,
        isHodOrDeptScoped: false,
        allowedDepartmentIds: <String>{},
        currentTeacher: null,
        allowedSubjects: <Subject>[],
        allowedClasses: <SchoolClass>[],
      );
    }

    final roles = (rbacStore != null && rbacStore.currentUserRoles.isNotEmpty)
        ? rbacStore.currentUserRoles
        : PermissionService.instance
            .roleIdsForUser(uid)
            .map((id) =>
                PermissionService.instance.roleById(id) ??
                PermissionService.instance.roleByCode(id))
            .whereType<Role>()
            .where((r) => !r.isDeleted)
            .toList();

    final isInstituteWide = PermissionService.instance.isSuperAdmin(userId: uid) ||
        roles.any((r) => r.isInstituteWide);
    final isHodOrDeptScoped = !isInstituteWide &&
        roles.any((r) => r.code == 'hod' || r.isCustom);

    final deptIds = (rbacStore != null &&
            rbacStore.currentUserDepartmentIds.isNotEmpty)
        ? rbacStore.currentUserDepartmentIds.toSet()
        : PermissionService.instance.departmentIdsForUser(uid).toSet();

    Teacher? currentTeacher;
    for (final t in instituteStore.teachers) {
      if (!t.isDeleted && t.isActive && t.userId == uid) {
        currentTeacher = t;
        break;
      }
    }

    final allSubjects =
        instituteStore.subjects.where((s) => !s.isDeleted).toList();
    final allClasses =
        instituteStore.classes.where((c) => !c.isDeleted).toList();

    if (isInstituteWide) {
      return _TestSchedulingContext(
        isInstituteWide: true,
        isHodOrDeptScoped: false,
        allowedDepartmentIds: deptIds,
        currentTeacher: currentTeacher,
        allowedSubjects: allSubjects,
        allowedClasses: allClasses,
      );
    }

    final teacherId = currentTeacher?.id;
    final timetableSubjectIds = <String>{
      if (teacherId != null && timetableStore != null)
        for (final slot in timetableStore.slots)
          if (!slot.isDeleted && slot.teacherId == teacherId) slot.subjectId,
    };
    final timetableClassIds = <String>{
      if (teacherId != null && timetableStore != null)
        for (final slot in timetableStore.slots)
          if (!slot.isDeleted && slot.teacherId == teacherId) slot.classId,
    };

    if (isHodOrDeptScoped) {
      final deptClasses = deptIds.isEmpty
          ? <SchoolClass>[]
          : allClasses
              .where((c) =>
                  c.departmentId != null && deptIds.contains(c.departmentId))
              .toList();
      final deptSubjects = deptIds.isEmpty
          ? <Subject>[]
          : allSubjects
              .where((s) =>
                  s.departmentId != null && deptIds.contains(s.departmentId))
              .toList();

      final allowedSubjectIds = <String>{
        for (final s in deptSubjects) s.id,
        if (teacherId != null)
          for (final s in allSubjects)
            if (s.teacherId == teacherId || timetableSubjectIds.contains(s.id))
              s.id,
      };
      final allowedSubjects =
          allSubjects.where((s) => allowedSubjectIds.contains(s.id)).toList();

      final allowedClassIds = <String>{
        for (final c in deptClasses) c.id,
        if (teacherId != null) ...timetableClassIds,
        if (teacherId != null)
          for (final s in allSubjects)
            if (s.teacherId == teacherId && s.classId.isNotEmpty) s.classId,
      };
      final allowedClasses =
          allClasses.where((c) => allowedClassIds.contains(c.id)).toList();

      return _TestSchedulingContext(
        isInstituteWide: false,
        isHodOrDeptScoped: true,
        allowedDepartmentIds: deptIds,
        currentTeacher: currentTeacher,
        allowedSubjects: allowedSubjects,
        allowedClasses: allowedClasses,
      );
    }

    if (currentTeacher == null) {
      return const _TestSchedulingContext(
        isInstituteWide: false,
        isHodOrDeptScoped: false,
        allowedDepartmentIds: <String>{},
        currentTeacher: null,
        allowedSubjects: <Subject>[],
        allowedClasses: <SchoolClass>[],
      );
    }

    final teacherSubjects = allSubjects.where((s) {
      return s.teacherId == teacherId || timetableSubjectIds.contains(s.id);
    }).toList();
    final teacherClasses = allClasses
        .where((c) =>
            teacherSubjects.any((s) => s.classId == c.id) ||
            timetableClassIds.contains(c.id))
        .toList();

    return _TestSchedulingContext(
      isInstituteWide: false,
      isHodOrDeptScoped: false,
      allowedDepartmentIds: deptIds,
      currentTeacher: currentTeacher,
      allowedSubjects: teacherSubjects,
      allowedClasses: teacherClasses,
    );
  }
}

/// Opens the Create / Edit Test & Exam dialog and returns `true` if a test was
/// saved & notice published, or `false` if cancelled.
Future<bool> showScheduledTestFormDialog(
  BuildContext context, {
  ScheduledTestWithTopics? existing,
  String? initialClassId,
  String? initialSubjectId,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ScheduledTestFormDialog(
      existing: existing,
      initialClassId: initialClassId,
      initialSubjectId: initialSubjectId,
    ),
  );
  return result == true;
}

/// Staff & Teacher Tests & Exams management page.
///
/// Displays filterable Upcoming and Past/Completed tabs, supports creating,
/// rescheduling/editing, postponing, and cancelling tests with connectivity
/// verification, inline syllabus topic creation, and automatic Notice publishing
/// for Student and Parent portals.
class TestsManagementPage extends StatefulWidget {
  const TestsManagementPage({
    super.key,
    this.initialTestToEnterResults,
    this.onInitialTestConsumed,
  });

  final ScheduledTestWithTopics? initialTestToEnterResults;
  final VoidCallback? onInitialTestConsumed;

  /// Resolves the teacher id to attribute a scheduled test to.
  /// Fails closed (`null`) when an unlinked non-manager teacher attempts to
  /// schedule a test, and never falls back to `activeTeachers.first.id`.
  @visibleForTesting
  static String? resolveTeacherId({
    required Teacher? currentTeacher,
    required bool canAssignOtherTeacher,
    required Subject subject,
    required String classId,
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
  }) =>
      _ScheduledTestFormDialogState._resolveTeacherId(
        currentTeacher: currentTeacher,
        canAssignOtherTeacher: canAssignOtherTeacher,
        subject: subject,
        classId: classId,
        instituteStore: instituteStore,
        timetableStore: timetableStore,
      );

  @override
  State<TestsManagementPage> createState() => _TestsManagementPageState();
}

class _TestsManagementPageState extends State<TestsManagementPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  String? _filterClassId;
  String? _filterSubjectId;
  TestType? _filterType;
  bool _isRefreshing = false;
  bool _handledInitialTest = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshData());
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    setState(() => _isRefreshing = true);
    try {
      final testStore = context.read<ScheduledTestStore>();
      final syllabusStore = context.read<SyllabusStore>();
      TimetableStore? timetableStore;
      try {
        timetableStore = Provider.of<TimetableStore>(context, listen: false);
      } catch (_) {}

      await Future.wait([
        testStore.init(),
        syllabusStore.init(),
        if (timetableStore != null && timetableStore.slots.isEmpty)
          timetableStore.init(),
      ]);
      if (mounted &&
          !_handledInitialTest &&
          widget.initialTestToEnterResults != null) {
        _handledInitialTest = true;
        final target = widget.initialTestToEnterResults!;
        widget.onInitialTestConsumed?.call();
        await _openResultsEntry(target);
      }
    } catch (e) {
      debugPrint('TestsManagementPage._refreshData error: $e');
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  String get _todayIso {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _openCreateDialog() async {
    final saved = await showScheduledTestFormDialog(
      context,
      initialClassId: _filterClassId,
      initialSubjectId: _filterSubjectId,
    );
    if (saved && mounted) {
      setState(() {});
    }
  }

  Future<void> _openEditDialog(ScheduledTestWithTopics item) async {
    final saved = await showScheduledTestFormDialog(context, existing: item);
    if (saved && mounted) {
      setState(() {});
    }
  }

  Future<void> _postponeTest(ScheduledTestWithTopics item) async {
    final currentParsed =
        DateTime.tryParse(item.test.testDate) ?? DateTime.now();
    DateTime pickedDate = currentParsed.isBefore(DateTime.now())
        ? DateTime.now().add(const Duration(days: 1))
        : currentParsed.add(const Duration(days: 1));
    final timeController =
        TextEditingController(text: item.test.startTime ?? '');
    String? dialogError;
    bool isSubmitting = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;
            final dateLabel = DateFormat('EEE, d MMM yyyy').format(pickedDate);

            return AlertDialog(
              insetPadding: AppResponsive.dialogInsetPadding,
              title: const Row(
                children: [
                  Icon(Icons.update_rounded, color: Colors.orange),
                  SizedBox(width: 10),
                  Expanded(child: Text('Postpone / Reschedule Test')),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.test.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Select the new date and optional time. The test status will '
                          'be marked as Postponed and students & parents will be notified.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (dialogError != null) ...[
                          const SizedBox(height: 12),
                          _InlineErrorBanner(message: dialogError!),
                        ],
                        const SizedBox(height: 16),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: isSubmitting
                              ? null
                              : () async {
                                  final chosen = await showDatePicker(
                                    context: ctx,
                                    initialDate: pickedDate,
                                    firstDate: DateTime.now()
                                        .subtract(const Duration(days: 30)),
                                    lastDate: DateTime.now()
                                        .add(const Duration(days: 365)),
                                  );
                                  if (chosen != null) {
                                    setDialogState(() => pickedDate = chosen);
                                  }
                                },
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'New Test Date *',
                              prefixIcon: Icon(Icons.event_rounded),
                            ),
                            child: Text(dateLabel),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: timeController,
                          enabled: !isSubmitting,
                          decoration: InputDecoration(
                            labelText: 'Start Time / Period (optional)',
                            prefixIcon: const Icon(Icons.schedule_rounded),
                            suffixIcon: IconButton(
                              tooltip: 'Pick time',
                              icon: const Icon(Icons.access_time_rounded),
                              onPressed: () async {
                                final picked = await showTimePicker(
                                  context: ctx,
                                  initialTime: const TimeOfDay(hour: 9, minute: 0),
                                );
                                if (picked != null) {
                                  final hh = picked.hour.toString().padLeft(2, '0');
                                  final mm =
                                      picked.minute.toString().padLeft(2, '0');
                                  timeController.text = '$hh:$mm';
                                }
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      isSubmitting ? null : () => Navigator.of(ctx).pop(false),
                  child: const Text('Back'),
                ),
                FilledButton.icon(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() {
                            isSubmitting = true;
                            dialogError = null;
                          });
                          final newDateIso = DateFormat('yyyy-MM-dd')
                              .format(pickedDate);
                          final newTime = timeController.text.trim().isEmpty
                              ? null
                              : timeController.text.trim();

                          try {
                            final testStore =
                                context.read<ScheduledTestStore>();
                            await testStore.rescheduleTest(
                              item.test.id,
                              newDateIso,
                              newTime,
                              status: TestStatus.postponed,
                            );
                            if (ctx.mounted) {
                              await _publishLifecycleNotice(
                                event: TestNoticeEvent.postponed,
                                test: item.test.copyWith(
                                  testDate: newDateIso,
                                  startTime: newTime,
                                  status: TestStatus.postponed,
                                ),
                                topicIds: item.topicIds,
                                fallbackTopicTitles: item.topicTitles,
                              );
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          } on TestOfflineException {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = kTestOfflineWarningMessage;
                            });
                            _showOfflineSnackBar();
                          } on PermissionDeniedException catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError =
                                  'Permission denied: ${e.permissionCode}';
                            });
                          } catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = 'Failed to postpone test: $e';
                            });
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.orange.shade700,
                  ),
                  icon: const Icon(Icons.update_rounded, size: 18),
                  label: Text(isSubmitting ? 'Saving...' : 'Mark Postponed'),
                ),
              ],
            );
          },
        );
      },
    );

    timeController.dispose();

    if (confirmed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Test marked postponed & notice sent to students and parents.'),
          backgroundColor: Colors.orange,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _cancelTest(ScheduledTestWithTopics item) async {
    String? dialogError;
    bool isSubmitting = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final theme = Theme.of(ctx);
            return AlertDialog(
              insetPadding: AppResponsive.dialogInsetPadding,
              title: Row(
                children: [
                  Icon(
                    Icons.cancel_outlined,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('Cancel Scheduled Test')),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cancel "${item.test.title}" scheduled on '
                          '${TestNoticeFormatter.formatDisplayDate(item.test.testDate)}?',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'The record will remain visible with a Cancelled badge (never deleted), '
                          'and a cancellation notice will be published to students and parents.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (dialogError != null) ...[
                          const SizedBox(height: 12),
                          _InlineErrorBanner(message: dialogError!),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      isSubmitting ? null : () => Navigator.of(ctx).pop(false),
                  child: const Text('Keep Test'),
                ),
                FilledButton.icon(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() {
                            isSubmitting = true;
                            dialogError = null;
                          });
                          try {
                            final testStore =
                                context.read<ScheduledTestStore>();
                            final syllabusStore =
                                context.read<SyllabusStore>();
                            await testStore.cancelTest(item.test.id);
                            if (mounted) {
                              await _publishLifecycleNotice(
                                event: TestNoticeEvent.cancelled,
                                test: item.test.copyWith(
                                  status: TestStatus.cancelled,
                                ),
                                topicIds: item.topicIds,
                                fallbackTopicTitles: item.topicTitles,
                              );
                            }
                            try {
                              await syllabusStore
                                  .refreshSubjectCoverage(item.test.subjectId);
                            } catch (_) {}
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          } on TestOfflineException {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = kTestOfflineWarningMessage;
                            });
                            _showOfflineSnackBar();
                          } on PermissionDeniedException catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError =
                                  'Permission denied: ${e.permissionCode}';
                            });
                          } catch (e) {
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = 'Failed to cancel test: $e';
                            });
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.error,
                  ),
                  icon: const Icon(Icons.cancel_rounded, size: 18),
                  label: Text(isSubmitting ? 'Cancelling...' : 'Cancel Test'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Test marked cancelled & notice sent to students and parents.',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _publishLifecycleNotice({
    required TestNoticeEvent event,
    required ScheduledTest test,
    required List<String> topicIds,
    List<String> fallbackTopicTitles = const [],
  }) async {
    NoticeStore? noticeStore;
    try {
      noticeStore = Provider.of<NoticeStore>(context, listen: false);
    } catch (_) {
      noticeStore = null;
    }
    if (noticeStore == null) return;

    final instituteStore = context.read<InstituteStore>();
    final syllabusStore = context.read<SyllabusStore>();
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: false);
    } catch (_) {}

    final schoolClass = instituteStore.classById(test.classId);
    final subject = instituteStore.subjectById(test.subjectId);
    final classLabel =
        schoolClass?.displayName ?? instituteStore.classLabel(test.classId);
    final subjectLabel = subject != null
        ? '${subject.name} (${subject.code})'
        : test.subjectId;
    final departmentId = schoolClass?.departmentId ?? subject?.departmentId;

    final title = TestNoticeFormatter.buildTitle(
      event: event,
      testType: test.testType,
      subjectLabel: subjectLabel,
      classLabel: classLabel,
    );
    final body = TestNoticeFormatter.buildBody(
      event: event,
      test: test,
      subjectLabel: subjectLabel,
      classLabel: classLabel,
      topicIds: topicIds,
      syllabusStore: syllabusStore,
      fallbackTopicTitles: fallbackTopicTitles,
    );

    final user = authStore?.currentUser;
    await noticeStore.addTestNotice(
      instituteId: test.instituteId,
      title: title,
      body: body,
      publishedBy: user?.id ?? test.teacherId,
      publishedByName: user?.displayName,
      targetRole: 'all',
      departmentId: departmentId,
    );
  }

  void _showOfflineSnackBar() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(kTestOfflineWarningMessage),
        backgroundColor: Theme.of(context).colorScheme.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Navigates to [TestResultsEntryPage] for the selected [ScheduledTestWithTopics]
  /// only when the current user passes department and ownership checks.
  Future<void> _openResultsEntry(ScheduledTestWithTopics item) async {
    final instituteStore = context.read<InstituteStore>();
    final rbacStore = context.read<RBACStore>();
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: false);
    } catch (_) {}
    TimetableStore? timetableStore;
    try {
      timetableStore = Provider.of<TimetableStore>(context, listen: false);
    } catch (_) {}

    final schedulingContext = _TestSchedulingContext.resolve(
      authStore: authStore,
      rbacStore: rbacStore,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
    );
    if (!schedulingContext.canManageTest(
      item.test,
      instituteStore: instituteStore,
    )) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'You do not have permission to enter results for this test.',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => TestResultsEntryPage(test: item),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final instituteStore = context.watch<InstituteStore>();
    final testStore = context.watch<ScheduledTestStore>();
    final syllabusStore = context.watch<SyllabusStore>();
    final rbacStore = context.watch<RBACStore>();
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: true);
    } catch (_) {}
    TimetableStore? timetableStore;
    try {
      timetableStore = Provider.of<TimetableStore>(context, listen: true);
    } catch (_) {}

    final schedulingContext = _TestSchedulingContext.resolve(
      authStore: authStore,
      rbacStore: rbacStore,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
    );

    final canManageTests = rbacStore.hasPermission(PermissionCodes.testManage);
    final isOffline = !SyncService.instance.isEnabled ||
        SyncService.instance.syncState == SyncState.offline ||
        !SyncService.instance.isAuthenticated;

    // Filter visible tests based on role, department scope, ownership, + filter bar.
    final visibleTests = testStore.testsWithTopics.where((item) {
      final t = item.test;
      if (t.isDeleted) return false;

      if (!schedulingContext.canViewTest(t, instituteStore: instituteStore)) {
        return false;
      }

      if (_filterClassId != null && t.classId != _filterClassId) {
        return false;
      }
      if (_filterSubjectId != null && t.subjectId != _filterSubjectId) {
        return false;
      }
      if (_filterType != null && t.testType != _filterType) {
        return false;
      }
      return true;
    }).toList();

    final today = _todayIso;
    final upcomingTests = visibleTests
        .where((item) => item.test.testDate.compareTo(today) >= 0)
        .toList()
      ..sort((a, b) {
        final dateCmp = a.test.testDate.compareTo(b.test.testDate);
        if (dateCmp != 0) return dateCmp;
        return (a.test.startTime ?? '').compareTo(b.test.startTime ?? '');
      });

    final pastTests = visibleTests
        .where((item) => item.test.testDate.compareTo(today) < 0)
        .toList()
      ..sort((a, b) {
        final dateCmp = b.test.testDate.compareTo(a.test.testDate);
        if (dateCmp != 0) return dateCmp;
        return (b.test.startTime ?? '').compareTo(a.test.startTime ?? '');
      });

    // Subjects shown in the Subject filter dropdown (narrowed if a class is selected).
    final filterSubjects = _filterClassId == null
        ? schedulingContext.allowedSubjects
        : schedulingContext.allowedSubjects
            .where((s) =>
                s.classId == _filterClassId ||
                (timetableStore?.slots.any((slot) =>
                        !slot.isDeleted &&
                        slot.classId == _filterClassId &&
                        slot.subjectId == s.id) ??
                    false))
            .toList();

    // Classes shown in the Class filter dropdown.
    final filterClasses = schedulingContext.allowedClasses;

    final effectiveFilterClassId =
        filterClasses.any((c) => c.id == _filterClassId) ? _filterClassId : null;
    final effectiveFilterSubjectId =
        filterSubjects.any((s) => s.id == _filterSubjectId)
            ? _filterSubjectId
            : null;

    return SafeArea(
      child: Column(
        children: [
          // Header + Quick Create Action
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);

                // Extracted header actions so they can be positioned
                // independently of the title/subtitle on narrow screens.
                final refreshButton = IconButton(
                  tooltip: 'Refresh',
                  onPressed: _isRefreshing ? null : _refreshData,
                  icon: _isRefreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                );

                final scheduleTestButton = PermissionGuard(
                  permission: PermissionCodes.testManage,
                  fallback: const SizedBox.shrink(),
                  child: OnlineActionGuard.builder(
                    builder: (context, isOnline) => FilledButton.icon(
                      key: const ValueKey('tests_page_schedule_button'),
                      onPressed: isOnline ? _openCreateDialog : null,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Schedule Test'),
                    ),
                  ),
                );

                final titleText = Text(
                  'Tests & Exams',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                );

                final subtitleText = Text(
                  'Schedule class tests & exams, map syllabus topics, and '
                  'notify students & parents',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                );

                final titleBlock = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    titleText,
                    const SizedBox(height: 2),
                    subtitleText,
                  ],
                );

                if (isMobile) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Title and refresh icon share the top row; the icon
                      // stays at the top-right instead of dropping below.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: titleText),
                          refreshButton,
                        ],
                      ),
                      const SizedBox(height: 2),
                      subtitleText,
                      const SizedBox(height: 12),
                      scheduleTestButton,
                    ],
                  );
                }

                // Desktop: title + subtitle on the left, refresh icon and
                // Schedule Test button together on the right (unchanged).
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: titleBlock),
                    const SizedBox(width: 12),
                    Flexible(
                      flex: 0,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [refreshButton, scheduleTestButton],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Offline Status Banner
          if (isOffline)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.amber.shade700.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.wifi_off_rounded,
                      size: 18,
                      color: Colors.amber.shade900,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Offline mode: cached tests are visible, but an active connection is required to publish, reschedule, or cancel tests.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.amber.shade900,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Filter Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow =
                        AppResponsive.isMobileWidth(constraints.maxWidth);

                    final classDropdown = AppDropdownButtonFormField<String?>(
                      key: ValueKey('filter_class_${effectiveFilterClassId ?? 'all'}'),
                      initialValue: effectiveFilterClassId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Class / Section',
                        prefixIcon: Icon(Icons.class_outlined, size: 18),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Classes'),
                        ),
                        ...filterClasses.map(
                          (c) => DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(
                              c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _filterClassId = val;
                          if (_filterSubjectId != null &&
                              val != null &&
                              !schedulingContext.allowedSubjects.any((s) =>
                                  s.id == _filterSubjectId &&
                                  s.classId == val)) {
                            _filterSubjectId = null;
                          }
                        });
                      },
                    );

                    final subjectDropdown = AppDropdownButtonFormField<String?>(
                      key: ValueKey(
                        'filter_subject_${effectiveFilterSubjectId ?? 'all'}_${effectiveFilterClassId ?? 'all'}',
                      ),
                      initialValue: effectiveFilterSubjectId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Subject',
                        prefixIcon: Icon(Icons.menu_book_outlined, size: 18),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Subjects'),
                        ),
                        ...filterSubjects.map(
                          (s) => DropdownMenuItem<String?>(
                            value: s.id,
                            child: Text(
                              '${s.name} (${s.code})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _filterSubjectId = val;
                          // Auto-inherit class from subject when it differs from the current filter class.
                          if (val != null) {
                            final subject =
                                instituteStore.subjectById(val);
                            if (subject != null &&
                                subject.classId.isNotEmpty &&
                                subject.classId != _filterClassId) {
                              _filterClassId = subject.classId;
                            }
                          }
                        });
                      },
                    );

                    final typeChips = Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ChoiceChip(
                          label: const Text('All'),
                          selected: _filterType == null,
                          onSelected: (_) =>
                              setState(() => _filterType = null),
                        ),
                        ChoiceChip(
                          label: const Text('Class Test'),
                          selected: _filterType == TestType.classTest,
                          onSelected: (_) => setState(
                            () => _filterType = TestType.classTest,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('Exam'),
                          selected: _filterType == TestType.exam,
                          onSelected: (_) =>
                              setState(() => _filterType = TestType.exam),
                        ),
                        if (_filterClassId != null ||
                            _filterSubjectId != null ||
                            _filterType != null)
                          TextButton.icon(
                            onPressed: () => setState(() {
                              _filterClassId = null;
                              _filterSubjectId = null;
                              _filterType = null;
                            }),
                            icon: const Icon(Icons.clear_all_rounded, size: 16),
                            label: const Text('Reset'),
                          ),
                      ],
                    );

                    if (isNarrow) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          classDropdown,
                          const SizedBox(height: 10),
                          subjectDropdown,
                          const SizedBox(height: 10),
                          typeChips,
                        ],
                      );
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: classDropdown),
                            const SizedBox(width: 12),
                            Expanded(child: subjectDropdown),
                          ],
                        ),
                        const SizedBox(height: 10),
                        typeChips,
                      ],
                    );
                  },
                ),
              ),
            ),
          ),

          // Tabs: Upcoming vs Past / Completed
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Upcoming (${upcomingTests.length})'),
              Tab(text: 'Past / Completed (${pastTests.length})'),
            ],
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildTestsList(
                  items: upcomingTests,
                  isUpcoming: true,
                  schedulingContext: schedulingContext,
                  canCreateTests: canManageTests,
                  instituteStore: instituteStore,
                  syllabusStore: syllabusStore,
                  testStore: testStore,
                  onPublishResults: _openResultsEntry,
                  emptyTitle: 'No upcoming tests scheduled',
                  emptySubtitle: canManageTests
                      ? 'Tap "Schedule Test" to publish a Class Test or Exam with syllabus topics.'
                      : 'No upcoming tests or exams match the current filters.',
                ),
                _buildTestsList(
                  items: pastTests,
                  isUpcoming: false,
                  schedulingContext: schedulingContext,
                  canCreateTests: canManageTests,
                  instituteStore: instituteStore,
                  syllabusStore: syllabusStore,
                  testStore: testStore,
                  onPublishResults: _openResultsEntry,
                  emptyTitle: 'No past tests recorded',
                  emptySubtitle:
                      'Completed tests and exams prior to today will appear here.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTestsList({
    required List<ScheduledTestWithTopics> items,
    required bool isUpcoming,
    required _TestSchedulingContext schedulingContext,
    required bool canCreateTests,
    required InstituteStore instituteStore,
    required SyllabusStore syllabusStore,
    required ScheduledTestStore testStore,
    required String emptyTitle,
    required String emptySubtitle,
    required Future<void> Function(ScheduledTestWithTopics item) onPublishResults,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refreshData,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(32),
          children: [
            const SizedBox(height: 40),
            Icon(
              Icons.assignment_outlined,
              size: 56,
              color: colorScheme.outline,
            ),
            const SizedBox(height: 14),
            Text(
              emptyTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              emptySubtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refreshData,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
          final item = items[index];
          final canManageThisTest = schedulingContext.canManageTest(
            item.test,
            instituteStore: instituteStore,
          );
          return _ScheduledTestCard(
            item: item,
            isUpcoming: isUpcoming,
            canManage: canManageThisTest,
            instituteStore: instituteStore,
            syllabusStore: syllabusStore,
            testStore: testStore,
            onEdit: () => _openEditDialog(item),
            onPostpone: () => _postponeTest(item),
            onCancel: () => _cancelTest(item),
            onPublishResults: () => onPublishResults(item),
          );
        },
      ),
    );
  }
}

// =============================================================================
// Test Card Widget
// =============================================================================

class _ScheduledTestCard extends StatefulWidget {
  const _ScheduledTestCard({
    required this.item,
    required this.isUpcoming,
    required this.canManage,
    required this.instituteStore,
    required this.syllabusStore,
    required this.testStore,
    required this.onEdit,
    required this.onPostpone,
    required this.onCancel,
    required this.onPublishResults,
  });

  final ScheduledTestWithTopics item;
  final bool isUpcoming;
  final bool canManage;
  final InstituteStore instituteStore;
  final SyllabusStore syllabusStore;
  final ScheduledTestStore testStore;
  final VoidCallback onEdit;
  final VoidCallback onPostpone;
  final VoidCallback onCancel;
  final Future<void> Function() onPublishResults;

  @override
  State<_ScheduledTestCard> createState() => _ScheduledTestCardState();
}

class _ScheduledTestCardState extends State<_ScheduledTestCard> {
  bool _resultsPublished = false;
  bool _loadingResults = true;

  @override
  void initState() {
    super.initState();
    _loadResultsStatus();
  }

  Future<void> _loadResultsStatus() async {
    try {
      final results =
          await widget.testStore.getResultsWithAssessmentsForTest(
        widget.item.test.id,
      );
      if (mounted) {
        setState(() {
          _resultsPublished = results.isNotEmpty;
          _loadingResults = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingResults = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final test = widget.item.test;

    final subject = widget.instituteStore.subjectById(test.subjectId);
    final schoolClass = widget.instituteStore.classById(test.classId);
    final subjectLabel = subject != null
        ? '${subject.name} (${subject.code})'
        : test.subjectId;
    final classLabel =
        schoolClass?.displayName ?? widget.instituteStore.classLabel(test.classId);

    final isCancelled = test.status == TestStatus.cancelled;
    final isPostponed = test.status == TestStatus.postponed;

    final statusColor = switch (test.status) {
      TestStatus.scheduled => Colors.green.shade700,
      TestStatus.postponed => Colors.orange.shade800,
      TestStatus.cancelled => colorScheme.error,
    };

    final typeColor = test.testType == TestType.exam
        ? Colors.deepPurple
        : colorScheme.primary;

    // Resolve chapter + topic labels for covered syllabus display.
    final chaptersById = {
      for (final c in widget.syllabusStore.chaptersForSubject(test.subjectId))
        c.id: c,
    };
    final topicsById = {
      for (final t in widget.syllabusStore.topicsForSubject(test.subjectId))
        t.id: t,
    };

    final topicLabels = <String>[];
    for (var i = 0; i < widget.item.topicIds.length; i++) {
      final topic = topicsById[widget.item.topicIds[i]];
      if (topic != null) {
        final ch = chaptersById[topic.chapterId];
        topicLabels.add(
          ch != null ? 'Ch.${ch.chapterNumber}: ${topic.title}' : topic.title,
        );
      } else if (i < widget.item.topicTitles.length) {
        topicLabels.add(widget.item.topicTitles[i]);
      }
    }
    if (topicLabels.isEmpty && widget.item.topicTitles.isNotEmpty) {
      topicLabels.addAll(widget.item.topicTitles);
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isCancelled
              ? colorScheme.error.withValues(alpha: 0.45)
              : isPostponed
                  ? Colors.orange.withValues(alpha: 0.5)
                  : colorScheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Badges row: Test Type + Status
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _BadgePill(
                  label: test.testType.label,
                  color: typeColor,
                  icon: test.testType == TestType.exam
                      ? Icons.school_rounded
                      : Icons.quiz_outlined,
                ),
                _BadgePill(
                  label: test.status.label,
                  color: statusColor,
                  icon: switch (test.status) {
                    TestStatus.scheduled => Icons.event_available_rounded,
                    TestStatus.postponed => Icons.update_rounded,
                    TestStatus.cancelled => Icons.cancel_outlined,
                  },
                ),
                _BadgePill(
                  label: classLabel,
                  color: colorScheme.secondary,
                  icon: Icons.class_outlined,
                ),
                // Results status pill (shown on non-cancelled test cards)
                if (!isCancelled)
                  _ResultsStatusPill(published: _resultsPublished),
              ],
            ),
            const SizedBox(height: 10),

            // Title & Subject
            Text(
              test.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                decoration: isCancelled ? TextDecoration.lineThrough : null,
                color: isCancelled ? colorScheme.onSurfaceVariant : null,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subjectLabel,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),

            // Date, Start Time, Marks metadata
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                _MetaInfo(
                  icon: Icons.calendar_today_rounded,
                  text: TestNoticeFormatter.formatDisplayDate(test.testDate),
                ),
                if (test.startTime != null && test.startTime!.trim().isNotEmpty)
                  _MetaInfo(
                    icon: Icons.schedule_rounded,
                    text: test.startTime!.trim(),
                  ),
                if (test.totalMarks != null || test.passingMarks != null)
                  _MetaInfo(
                    icon: Icons.grading_rounded,
                    text: [
                      if (test.totalMarks != null)
                        'Total: ${TestNoticeFormatter._formatMarks(test.totalMarks!)}',
                      if (test.passingMarks != null)
                        'Pass: ${TestNoticeFormatter._formatMarks(test.passingMarks!)}',
                    ].join(' • '),
                  ),
              ],
            ),

            // Covered Topics
            if (topicLabels.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Syllabus Topics (${topicLabels.length}):',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: topicLabels.map((label) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(
                      label,
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  );
                }).toList(),
              ),
            ],

            // Instructions
            if (test.instructions != null &&
                test.instructions!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        test.instructions!.trim(),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Lifecycle actions & Publish/Edit Results on non-cancelled tests
            if (widget.canManage && (widget.isUpcoming || !isCancelled)) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (widget.isUpcoming) ...[
                    OutlinedButton.icon(
                      onPressed: widget.onEdit,
                      icon: const Icon(Icons.edit_calendar_rounded, size: 17),
                      label: const Text('Reschedule / Edit'),
                    ),
                    if (!isCancelled)
                      OutlinedButton.icon(
                        onPressed: widget.onPostpone,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.orange.shade800,
                          side: BorderSide(
                            color: Colors.orange.withValues(alpha: 0.5),
                          ),
                        ),
                        icon: const Icon(Icons.update_rounded, size: 17),
                        label: const Text('Postpone'),
                      ),
                    if (!isCancelled)
                      OutlinedButton.icon(
                        onPressed: widget.onCancel,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colorScheme.error,
                          side: BorderSide(
                            color: colorScheme.error.withValues(alpha: 0.5),
                          ),
                        ),
                        icon: const Icon(Icons.cancel_outlined, size: 17),
                        label: const Text('Cancel'),
                      ),
                  ],
                  // Publish / Edit Results button
                  if (!isCancelled)
                    FilledButton.icon(
                      key: ValueKey('publish_results_btn_${test.id}'),
                      onPressed: _loadingResults
                          ? null
                          : () async {
                              await widget.onPublishResults();
                              if (mounted) {
                                await _loadResultsStatus();
                              }
                            },
                      icon: _resultsPublished
                          ? const Icon(Icons.edit_rounded, size: 17)
                          : const Icon(Icons.publish_rounded, size: 17),
                      label: Text(
                        _resultsPublished ? 'Edit Results' : 'Publish Results',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: _resultsPublished
                            ? Colors.blue.shade700
                            : Colors.green.shade700,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaInfo extends StatelessWidget {
  const _MetaInfo({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
        ),
      ],
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.error),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: colorScheme.error, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: colorScheme.error,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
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

// =============================================================================
// Create / Edit Scheduled Test Dialog
// =============================================================================

class _ScheduledTestFormDialog extends StatefulWidget {
  const _ScheduledTestFormDialog({
    this.existing,
    this.initialClassId,
    this.initialSubjectId,
  });

  final ScheduledTestWithTopics? existing;
  final String? initialClassId;
  final String? initialSubjectId;

  @override
  State<_ScheduledTestFormDialog> createState() =>
      _ScheduledTestFormDialogState();
}

class _ScheduledTestFormDialogState extends State<_ScheduledTestFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _titleController;
  late final TextEditingController _startTimeController;
  late final TextEditingController _totalMarksController;
  late final TextEditingController _passingMarksController;
  late final TextEditingController _instructionsController;

  // Inline ad-hoc topic creation controllers
  final _newChapterTitleController = TextEditingController();
  final _newTopicTitleController = TextEditingController();

  static const String _createNewChapterSentinel = '__create_new_chapter__';

  String? _adminClassFilterId;
  String? _selectedSubjectId;
  String? _selectedClassId;
  TestType _testType = TestType.classTest;
  DateTime _testDate = DateTime.now().add(const Duration(days: 1));
  TestStatus _editStatus = TestStatus.scheduled;

  final Set<String> _selectedTopicIds = <String>{};
  String? _topicsError;
  String? _submitError;
  bool _isSubmitting = false;

  // Inline topic creator state
  bool _showInlineTopicCreator = false;
  String? _inlineChapterChoice;
  String? _inlineTopicError;
  bool _isSavingInlineTopic = false;

  bool get _isEditMode => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final existingTest = existing?.test;

    _titleController = TextEditingController(text: existingTest?.title ?? '');
    _startTimeController =
        TextEditingController(text: existingTest?.startTime ?? '');
    _totalMarksController = TextEditingController(
      text: existingTest?.totalMarks != null
          ? TestNoticeFormatter._formatMarks(existingTest!.totalMarks!)
          : '',
    );
    _passingMarksController = TextEditingController(
      text: existingTest?.passingMarks != null
          ? TestNoticeFormatter._formatMarks(existingTest!.passingMarks!)
          : '',
    );
    _instructionsController =
        TextEditingController(text: existingTest?.instructions ?? '');

    if (existingTest != null) {
      _selectedSubjectId = existingTest.subjectId;
      _selectedClassId = existingTest.classId;
      _testType = existingTest.testType;
      _testDate = DateTime.tryParse(existingTest.testDate) ?? _testDate;
      _editStatus = existingTest.status;
      _selectedTopicIds.addAll(existing!.topicIds);
    } else {
      _adminClassFilterId = widget.initialClassId;
      _selectedSubjectId = widget.initialSubjectId;
      _selectedClassId = widget.initialClassId;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final syllabusStore = context.read<SyllabusStore>();
      if (_selectedSubjectId != null) {
        unawaited(syllabusStore.refreshSubjectCoverage(_selectedSubjectId!));
      } else if (syllabusStore.chapters.isEmpty) {
        unawaited(syllabusStore.init());
      }
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _startTimeController.dispose();
    _totalMarksController.dispose();
    _passingMarksController.dispose();
    _instructionsController.dispose();
    _newChapterTitleController.dispose();
    _newTopicTitleController.dispose();
    super.dispose();
  }

  List<SchoolClass> _validClassesForSubject({
    required Subject? subject,
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
    required Teacher? currentTeacher,
    required bool isAdminOrHod,
    required List<SchoolClass> allowedClasses,
  }) {
    final allClasses = allowedClasses;
    if (subject == null) return allClasses;

    final currentSessionId = instituteStore.currentAcademicSession?.id;
    final matchedIds = <String>{};

    if (subject.classId.isNotEmpty) {
      matchedIds.add(subject.classId);
    }
    if (timetableStore != null) {
      for (final slot in timetableStore.slots) {
        if (slot.isDeleted) continue;
        if (slot.subjectId != subject.id) continue;
        if (!isAdminOrHod &&
            currentTeacher != null &&
            slot.teacherId != currentTeacher.id) {
          continue;
        }
        matchedIds.add(slot.classId);
      }
    }

    var candidates = allClasses
        .where((c) => matchedIds.contains(c.id))
        .toList();

    if (candidates.isEmpty) {
      candidates = allClasses
          .where((c) =>
              (subject.departmentId == null ||
                  c.departmentId == subject.departmentId) &&
              ((subject.academicSessionId ?? currentSessionId) == null ||
                  c.academicSessionId ==
                      (subject.academicSessionId ?? currentSessionId)))
          .toList();
    }

    if (candidates.isEmpty && subject.departmentId != null) {
      candidates = allClasses
          .where((c) => c.departmentId == subject.departmentId)
          .toList();
    }

    if (candidates.isEmpty) {
      candidates = allClasses;
    }

    // Prefer classes in the active session when more than one exists, while
    // always keeping the subject's direct classId.
    if (currentSessionId != null && candidates.length > 1) {
      final sessionMatches = candidates
          .where((c) =>
              c.academicSessionId == currentSessionId ||
              c.id == subject.classId)
          .toList();
      if (sessionMatches.isNotEmpty) {
        candidates = sessionMatches;
      }
    }

    return candidates;
  }

  List<TimetableSlot> _matchingTimetableSlots({
    required TimetableStore? timetableStore,
    required String? classId,
    required String? subjectId,
    required Teacher? currentTeacher,
    required bool isAdminOrHod,
  }) {
    if (timetableStore == null || classId == null || subjectId == null) {
      return const [];
    }
    return timetableStore.slots.where((slot) {
      if (slot.isDeleted) return false;
      if (slot.classId != classId || slot.subjectId != subjectId) return false;
      if (!isAdminOrHod &&
          currentTeacher != null &&
          slot.teacherId != currentTeacher.id) {
        return false;
      }
      return true;
    }).toList();
  }

  String _dayShortLabel(int dayOfWeek) {
    const names = {
      1: 'Mon',
      2: 'Tue',
      3: 'Wed',
      4: 'Thu',
      5: 'Fri',
      6: 'Sat',
      7: 'Sun',
    };
    return names[dayOfWeek] ?? 'Day $dayOfWeek';
  }

  void _onSubjectChanged(
    String? subjectId, {
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
    required Teacher? currentTeacher,
    required bool isAdminOrHod,
    required List<SchoolClass> allowedClasses,
  }) {
    setState(() {
      _selectedSubjectId = subjectId;
      _selectedTopicIds.clear();
      _topicsError = null;
      _showInlineTopicCreator = false;
      _inlineChapterChoice = null;
      _inlineTopicError = null;

      final subject = instituteStore.subjectById(subjectId);
      final validClasses = _validClassesForSubject(
        subject: subject,
        instituteStore: instituteStore,
        timetableStore: timetableStore,
        currentTeacher: currentTeacher,
        isAdminOrHod: isAdminOrHod,
        allowedClasses: allowedClasses,
      );

      if (_selectedClassId == null ||
          !validClasses.any((c) => c.id == _selectedClassId)) {
        _selectedClassId =
            validClasses.isNotEmpty ? validClasses.first.id : null;
      }
    });

    if (subjectId != null) {
      unawaited(
        context.read<SyllabusStore>().refreshSubjectCoverage(subjectId),
      );
    }
  }

  Future<void> _saveInlineTopic(SyllabusStore syllabusStore) async {
    final subjectId = _selectedSubjectId;
    if (subjectId == null) return;

    final topicTitle = _newTopicTitleController.text.trim();
    if (topicTitle.isEmpty) {
      setState(() => _inlineTopicError = 'Enter a topic title.');
      return;
    }

    final chapters = syllabusStore.chaptersForSubject(subjectId);
    final creatingNewChapter =
        _inlineChapterChoice == _createNewChapterSentinel || chapters.isEmpty;

    if (creatingNewChapter && _newChapterTitleController.text.trim().isEmpty) {
      setState(() => _inlineTopicError = 'Enter a chapter title.');
      return;
    }

    setState(() {
      _isSavingInlineTopic = true;
      _inlineTopicError = null;
    });

    try {
      final instituteId = SupabaseConfig.instituteId.isNotEmpty
          ? SupabaseConfig.instituteId
          : AppConstants.defaultInstituteId;

      String targetChapterId;
      if (creatingNewChapter) {
        final nextChapterNumber = chapters.isEmpty
            ? 1
            : chapters
                    .map((c) => c.chapterNumber)
                    .reduce((a, b) => a > b ? a : b) +
                1;
        final createdChapter = await syllabusStore.addChapter(
          instituteId: instituteId,
          subjectId: subjectId,
          title: _newChapterTitleController.text.trim(),
          chapterNumber: nextChapterNumber,
        );
        targetChapterId = createdChapter.id;
      } else {
        targetChapterId = _inlineChapterChoice ?? chapters.first.id;
      }

      final existingChapterTopics =
          syllabusStore.topicsForChapter(targetChapterId);
      final nextOrder = existingChapterTopics.isEmpty
          ? 1
          : existingChapterTopics
                  .map((t) => t.topicOrder)
                  .reduce((a, b) => a > b ? a : b) +
              1;

      final createdTopic = await syllabusStore.addTopic(
        instituteId: instituteId,
        subjectId: subjectId,
        chapterId: targetChapterId,
        title: topicTitle,
        topicOrder: nextOrder,
      );

      if (!mounted) return;
      setState(() {
        _selectedTopicIds.add(createdTopic.id);
        _topicsError = null;
        _newChapterTitleController.clear();
        _newTopicTitleController.clear();
        _showInlineTopicCreator = false;
        _inlineChapterChoice = targetChapterId;
        _isSavingInlineTopic = false;
      });
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingInlineTopic = false;
        _inlineTopicError = 'Permission denied: ${e.permissionCode}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingInlineTopic = false;
        _inlineTopicError = 'Could not save topic: $e';
      });
    }
  }

  static String? _resolveTeacherId({
    required Teacher? currentTeacher,
    required bool canAssignOtherTeacher,
    required Subject subject,
    required String classId,
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
  }) {
    if (currentTeacher != null) return currentTeacher.id;
    if (!canAssignOtherTeacher) return null;

    if (subject.teacherId != null &&
        subject.teacherId!.isNotEmpty &&
        instituteStore.teachers
            .any((t) => !t.isDeleted && t.id == subject.teacherId)) {
      return subject.teacherId;
    }
    if (timetableStore != null) {
      for (final slot in timetableStore.slots) {
        if (!slot.isDeleted &&
            slot.classId == classId &&
            slot.subjectId == subject.id) {
          return slot.teacherId;
        }
      }
    }
    return null;
  }

  Future<void> _submit({
    required _TestSchedulingContext schedulingContext,
    required InstituteStore instituteStore,
    required TimetableStore? timetableStore,
  }) async {
    final formValid = _formKey.currentState?.validate() ?? false;
    if (_selectedTopicIds.isEmpty) {
      setState(() {
        _topicsError = 'Select at least 1 syllabus topic to cover in this test.';
      });
    } else {
      setState(() => _topicsError = null);
    }

    if (!formValid || _selectedTopicIds.isEmpty) return;

    final subject = instituteStore.subjectById(_selectedSubjectId);
    final classId = _selectedClassId;
    if (subject == null || classId == null) return;

    if (_isEditMode &&
        !schedulingContext.canManageTest(
          widget.existing!.test,
          instituteStore: instituteStore,
        )) {
      setState(() {
        _submitError = 'You do not have permission to edit this test.';
      });
      return;
    }

    final teacherId = _resolveTeacherId(
      currentTeacher: schedulingContext.currentTeacher,
      canAssignOtherTeacher: schedulingContext.canAssignOtherTeacher,
      subject: subject,
      classId: classId,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
    );
    if (teacherId == null) {
      setState(() {
        _submitError = schedulingContext.canAssignOtherTeacher
            ? 'No assigned teacher was found for this subject/class to attribute the test.'
            : 'Your account is not linked to an active teacher profile. Please contact an administrator.';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    final testDateIso = DateFormat('yyyy-MM-dd').format(_testDate);
    final startTime = _startTimeController.text.trim().isEmpty
        ? null
        : _startTimeController.text.trim();
    final totalMarks = _totalMarksController.text.trim().isEmpty
        ? null
        : double.tryParse(_totalMarksController.text.trim());
    final passingMarks = _passingMarksController.text.trim().isEmpty
        ? null
        : double.tryParse(_passingMarksController.text.trim());
    final instructions = _instructionsController.text.trim().isEmpty
        ? null
        : _instructionsController.text.trim();

    final targetClass = instituteStore.classById(classId);
    final academicSessionId = targetClass?.academicSessionId ??
        subject.academicSessionId ??
        instituteStore.currentAcademicSession?.id;
    final instituteId = SupabaseConfig.instituteId.isNotEmpty
        ? SupabaseConfig.instituteId
        : AppConstants.defaultInstituteId;

    final testStore = context.read<ScheduledTestStore>();
    final syllabusStore = context.read<SyllabusStore>();
    NoticeStore? noticeStore;
    try {
      noticeStore = Provider.of<NoticeStore>(context, listen: false);
    } catch (_) {
      noticeStore = null;
    }
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: false);
    } catch (_) {}

    try {
      late final ScheduledTest savedTest;
      late final TestNoticeEvent noticeEvent;

      if (_isEditMode) {
        final original = widget.existing!.test;
        final updated = original.copyWith(
          academicSessionId: academicSessionId,
          classId: classId,
          subjectId: subject.id,
          teacherId: teacherId,
          testType: _testType,
          title: _titleController.text.trim(),
          testDate: testDateIso,
          startTime: startTime,
          totalMarks: totalMarks,
          passingMarks: passingMarks,
          instructions: instructions,
          status: _editStatus,
        );
        await testStore.updateTest(updated, _selectedTopicIds.toList());
        savedTest = updated;
        noticeEvent = _editStatus == TestStatus.postponed
            ? TestNoticeEvent.postponed
            : TestNoticeEvent.rescheduled;
      } else {
        savedTest = await testStore.createTest(
          instituteId: instituteId,
          academicSessionId: academicSessionId,
          classId: classId,
          subjectId: subject.id,
          teacherId: teacherId,
          testType: _testType,
          title: _titleController.text.trim(),
          testDate: testDateIso,
          startTime: startTime,
          totalMarks: totalMarks,
          passingMarks: passingMarks,
          instructions: instructions,
          topicIds: _selectedTopicIds.toList(),
        );
        noticeEvent = TestNoticeEvent.scheduled;
      }

      // Auto-generate Notice for Student and Parent portals.
      if (noticeStore != null) {
        final classLabel =
            targetClass?.displayName ?? instituteStore.classLabel(classId);
        final subjectLabel = '${subject.name} (${subject.code})';
        final departmentId = targetClass?.departmentId ?? subject.departmentId;
        final currentUser = authStore?.currentUser;

        await noticeStore.addTestNotice(
          instituteId: savedTest.instituteId,
          title: TestNoticeFormatter.buildTitle(
            event: noticeEvent,
            testType: savedTest.testType,
            subjectLabel: subjectLabel,
            classLabel: classLabel,
          ),
          body: TestNoticeFormatter.buildBody(
            event: noticeEvent,
            test: savedTest,
            subjectLabel: subjectLabel,
            classLabel: classLabel,
            topicIds: _selectedTopicIds.toList(),
            syllabusStore: syllabusStore,
          ),
          publishedBy: currentUser?.id ?? teacherId,
          publishedByName: currentUser?.displayName ??
              schedulingContext.currentTeacher?.name,
          targetRole: 'all',
          departmentId: departmentId,
        );
      }

      // Refresh tested topic counts.
      await syllabusStore.refreshSubjectCoverage(subject.id);

      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isEditMode
                ? 'Test updated & notice published to students and parents!'
                : 'Test scheduled & notice published to students and parents!',
          ),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on TestOfflineException {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = kTestOfflineWarningMessage;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(kTestOfflineWarningMessage),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Permission denied: ${e.permissionCode}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Failed to publish test: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final instituteStore = context.watch<InstituteStore>();
    final syllabusStore = context.watch<SyllabusStore>();
    final rbacStore = context.watch<RBACStore>();
    AuthStore? authStore;
    try {
      authStore = Provider.of<AuthStore>(context, listen: true);
    } catch (_) {}
    TimetableStore? timetableStore;
    try {
      timetableStore = Provider.of<TimetableStore>(context, listen: true);
    } catch (_) {}

    final schedulingContext = _TestSchedulingContext.resolve(
      authStore: authStore,
      rbacStore: rbacStore,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
    );

    final isAdminOrHod = schedulingContext.canAssignOtherTeacher;
    final adminClasses = schedulingContext.allowedClasses;
    final effectiveAdminClassFilter =
        isAdminOrHod &&
                _adminClassFilterId != null &&
                adminClasses.any((c) => c.id == _adminClassFilterId)
            ? _adminClassFilterId
            : null;

    // Subject options: teachers see only their assigned subjects;
    // Admin/Principal/VP/HOD see all subjects (filtered by selected class filter if set).
    final availableSubjects = (isAdminOrHod && effectiveAdminClassFilter != null)
        ? schedulingContext.allowedSubjects
            .where((s) =>
                s.classId == effectiveAdminClassFilter ||
                (timetableStore?.slots.any((slot) =>
                        !slot.isDeleted &&
                        slot.classId == effectiveAdminClassFilter &&
                        slot.subjectId == s.id) ??
                    false))
            .toList()
        : schedulingContext.allowedSubjects;

    final effectiveSubjectId =
        availableSubjects.any((s) => s.id == _selectedSubjectId)
            ? _selectedSubjectId
            : null;
    final selectedSubject = instituteStore.subjectById(effectiveSubjectId);

    final validClasses = _validClassesForSubject(
      subject: selectedSubject,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
      currentTeacher: schedulingContext.currentTeacher,
      isAdminOrHod: isAdminOrHod,
      allowedClasses: schedulingContext.allowedClasses,
    );
    final effectiveClassId = validClasses.any((c) => c.id == _selectedClassId)
        ? _selectedClassId
        : (selectedSubject != null && validClasses.isNotEmpty
            ? validClasses.first.id
            : null);

    // Sync auto-selected class if needed
    if (effectiveClassId != _selectedClassId && selectedSubject != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedClassId != effectiveClassId) {
          setState(() => _selectedClassId = effectiveClassId);
        }
      });
    }

    final matchingSlots = _matchingTimetableSlots(
      timetableStore: timetableStore,
      classId: effectiveClassId,
      subjectId: effectiveSubjectId,
      currentTeacher: schedulingContext.currentTeacher,
      isAdminOrHod: isAdminOrHod,
    );

    final isOffline = !SyncService.instance.isEnabled ||
        SyncService.instance.syncState == SyncState.offline ||
        !SyncService.instance.isAuthenticated;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: Row(
        children: [
          Icon(
            _isEditMode ? Icons.edit_calendar_rounded : Icons.assignment_add,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _isEditMode ? 'Reschedule / Edit Test' : 'Schedule Test or Exam',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isOffline) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.amber.shade700.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wifi_off_rounded,
                          size: 18,
                          color: Colors.amber.shade900,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            kTestOfflineWarningMessage,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_submitError != null) ...[
                  _InlineErrorBanner(message: _submitError!),
                  const SizedBox(height: 12),
                ],

                // Optional Class filter for Admin / Principal / VP / HOD
                if (isAdminOrHod && !_isEditMode && adminClasses.isNotEmpty) ...[
                  AppDropdownButtonFormField<String?>(
                    key: ValueKey('admin_class_filter_${effectiveAdminClassFilter ?? 'all'}'),
                    initialValue: effectiveAdminClassFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Filter Subjects by Class (optional)',
                      prefixIcon: Icon(Icons.filter_list_rounded),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All Classes / Departments'),
                      ),
                      ...adminClasses.map(
                        (c) => DropdownMenuItem<String?>(
                          value: c.id,
                          child: Text(
                            c.displayName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: _isSubmitting
                        ? null
                        : (val) {
                            setState(() {
                              _adminClassFilterId = val;
                              if (val != null) {
                                _selectedClassId = val;
                              }
                            });
                          },
                  ),
                  const SizedBox(height: 12),
                ],

                // 1. Subject Dropdown (Required)
                AppDropdownButtonFormField<String>(
                  key: ValueKey(
                    'test_subject_${effectiveSubjectId ?? 'none'}_${effectiveAdminClassFilter ?? 'all'}',
                  ),
                  initialValue: effectiveSubjectId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Subject *',
                    prefixIcon: const Icon(Icons.menu_book_rounded),
                    helperText: availableSubjects.isEmpty
                        ? (isAdminOrHod
                            ? 'No subjects available for the selected class/department'
                            : 'Only subjects assigned to you appear here')
                        : null,
                  ),
                  items: availableSubjects.map((s) {
                    final clsLabel = instituteStore.classLabel(s.classId);
                    return DropdownMenuItem<String>(
                      value: s.id,
                      child: Text(
                        '${s.name} (${s.code}) • $clsLabel',
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  validator: (val) =>
                      val == null || val.isEmpty ? 'Subject is required' : null,
                  onChanged: _isSubmitting
                      ? null
                      : (val) => _onSubjectChanged(
                            val,
                            instituteStore: instituteStore,
                            timetableStore: timetableStore,
                            currentTeacher: schedulingContext.currentTeacher,
                            isAdminOrHod: isAdminOrHod,
                            allowedClasses: schedulingContext.allowedClasses,
                          ),
                ),
                const SizedBox(height: 12),

                // 2. Target Class / Section Dropdown (Required)
                AppDropdownButtonFormField<String>(
                  key: ValueKey(
                    'test_class_${effectiveClassId ?? 'none'}_${effectiveSubjectId ?? 'none'}',
                  ),
                  initialValue: effectiveClassId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Target Class / Section *',
                    prefixIcon: Icon(Icons.class_rounded),
                  ),
                  items: validClasses.map((c) {
                    return DropdownMenuItem<String>(
                      value: c.id,
                      child: Text(
                        c.displayName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  validator: (val) => val == null || val.isEmpty
                      ? 'Target class / section is required'
                      : null,
                  onChanged: _isSubmitting
                      ? null
                      : (val) => setState(() => _selectedClassId = val),
                ),
                const SizedBox(height: 14),

                // 3. Assessment Type (Required — strictly Class Test or Exam)
                Text(
                  'Assessment Type *',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<TestType>(
                    segments: const [
                      ButtonSegment<TestType>(
                        value: TestType.classTest,
                        icon: Icon(Icons.quiz_outlined, size: 18),
                        label: Text('Class Test'),
                      ),
                      ButtonSegment<TestType>(
                        value: TestType.exam,
                        icon: Icon(Icons.school_rounded, size: 18),
                        label: Text('Exam'),
                      ),
                    ],
                    selected: <TestType>{_testType},
                    onSelectionChanged: _isSubmitting
                        ? null
                        : (selection) {
                            if (selection.isNotEmpty) {
                              setState(() => _testType = selection.first);
                            }
                          },
                  ),
                ),
                const SizedBox(height: 14),

                // 4. Test Title (Required)
                TextFormField(
                  controller: _titleController,
                  enabled: !_isSubmitting,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Test Title *',
                    hintText: 'e.g., Unit 2 Class Test — VLANs & Subnetting',
                    prefixIcon: Icon(Icons.title_rounded),
                  ),
                  validator: (val) => val == null || val.trim().isEmpty
                      ? 'Test title is required'
                      : null,
                ),
                const SizedBox(height: 12),

                // 5. Test Date (Required)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _isSubmitting
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _testDate,
                            firstDate: DateTime.now()
                                .subtract(const Duration(days: 365)),
                            lastDate:
                                DateTime.now().add(const Duration(days: 730)),
                          );
                          if (picked != null) {
                            setState(() {
                              _testDate = picked;
                              if (_isEditMode &&
                                  _editStatus == TestStatus.scheduled &&
                                  DateFormat('yyyy-MM-dd').format(picked) !=
                                      widget.existing!.test.testDate) {
                                _editStatus = TestStatus.postponed;
                              }
                            });
                          }
                        },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Test Date *',
                      prefixIcon: Icon(Icons.event_rounded),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(DateFormat('EEE, d MMM yyyy').format(_testDate)),
                        Icon(
                          Icons.calendar_month_rounded,
                          size: 18,
                          color: colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),

                // Status selector when editing
                if (_isEditMode) ...[
                  const SizedBox(height: 12),
                  AppDropdownButtonFormField<TestStatus>(
                    initialValue: _editStatus,
                    decoration: const InputDecoration(
                      labelText: 'Test Status',
                      prefixIcon: Icon(Icons.flag_outlined),
                    ),
                    items: TestStatus.values
                        .map(
                          (s) => DropdownMenuItem<TestStatus>(
                            value: s,
                            child: Text(s.label),
                          ),
                        )
                        .toList(),
                    onChanged: _isSubmitting
                        ? null
                        : (val) {
                            if (val != null) setState(() => _editStatus = val);
                          },
                  ),
                ],
                const SizedBox(height: 16),

                // 6. Syllabus Topics Selector (Required — at least 1 topic)
                _buildSyllabusTopicsPicker(
                  theme: theme,
                  colorScheme: colorScheme,
                  subjectId: effectiveSubjectId,
                  syllabusStore: syllabusStore,
                ),
                const SizedBox(height: 16),

                // 7. Optional Fields (NO Room/Lab)
                Text(
                  'Optional Details',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),

                // Start Time / Period + Quick-fill chips from timetable_slots
                TextFormField(
                  controller: _startTimeController,
                  enabled: !_isSubmitting,
                  decoration: InputDecoration(
                    labelText: 'Start Time / Period (optional)',
                    hintText: 'e.g., 09:00 or Period 2 (09:50)',
                    prefixIcon: const Icon(Icons.schedule_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'Pick time',
                      icon: const Icon(Icons.access_time_rounded),
                      onPressed: _isSubmitting
                          ? null
                          : () async {
                              final picked = await showTimePicker(
                                context: context,
                                initialTime:
                                    const TimeOfDay(hour: 9, minute: 0),
                              );
                              if (picked != null) {
                                final hh =
                                    picked.hour.toString().padLeft(2, '0');
                                final mm =
                                    picked.minute.toString().padLeft(2, '0');
                                _startTimeController.text = '$hh:$mm';
                              }
                            },
                    ),
                  ),
                ),
                if (matchingSlots.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: matchingSlots.map((slot) {
                      final label =
                          '${_dayShortLabel(slot.dayOfWeek)} • P${slot.periodSlot} (${slot.formattedStartTime})';
                      return ActionChip(
                        avatar: const Icon(Icons.bolt_rounded, size: 15),
                        label: Text(label, style: const TextStyle(fontSize: 12)),
                        onPressed: _isSubmitting
                            ? null
                            : () {
                                setState(() {
                                  _startTimeController.text =
                                      '${slot.startTime} (Period ${slot.periodSlot})';
                                });
                              },
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),

                // Total Marks & Passing Marks
                ResponsiveFormRow(
                  children: [
                    TextFormField(
                      controller: _totalMarksController,
                      enabled: !_isSubmitting,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Total Marks (optional)',
                        prefixIcon: Icon(Icons.score_outlined),
                      ),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) return null;
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed <= 0) {
                          return 'Enter > 0';
                        }
                        return null;
                      },
                    ),
                    TextFormField(
                      controller: _passingMarksController,
                      enabled: !_isSubmitting,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Passing Marks (optional)',
                        prefixIcon: Icon(Icons.check_circle_outline_rounded),
                      ),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) return null;
                        final passing = double.tryParse(val.trim());
                        if (passing == null || passing < 0) {
                          return 'Enter >= 0';
                        }
                        final totalText = _totalMarksController.text.trim();
                        if (totalText.isNotEmpty) {
                          final total = double.tryParse(totalText);
                          if (total != null && passing > total) {
                            return 'Must be <= Total Marks';
                          }
                        }
                        return null;
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Teacher Notes / Instructions
                TextFormField(
                  controller: _instructionsController,
                  enabled: !_isSubmitting,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Teacher Notes / Instructions (optional)',
                    hintText: 'e.g., Bring scientific calculator',
                    alignLabelWithHint: true,
                    prefixIcon: Padding(
                      padding: EdgeInsets.only(bottom: 24),
                      child: Icon(Icons.notes_rounded),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _isSubmitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('save_scheduled_test_button'),
          onPressed: _isSubmitting
              ? null
              : () => _submit(
                    schedulingContext: schedulingContext,
                    instituteStore: instituteStore,
                    timetableStore: timetableStore,
                  ),
          icon: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.publish_rounded, size: 18),
          label: Text(
            _isSubmitting
                ? 'Publishing...'
                : (_isEditMode ? 'Save & Notify' : 'Publish Test'),
          ),
        ),
      ],
    );
  }

  Widget _buildSyllabusTopicsPicker({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required String? subjectId,
    required SyllabusStore syllabusStore,
  }) {
    if (subjectId == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.menu_book_outlined,
              color: colorScheme.onSurfaceVariant,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Select a subject first to load its course outline',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final chapters = syllabusStore.chaptersForSubject(subjectId);

    // Ensure inline chapter dropdown defaults cleanly
    if (_inlineChapterChoice == null ||
        (_inlineChapterChoice != _createNewChapterSentinel &&
            !chapters.any((c) => c.id == _inlineChapterChoice))) {
      _inlineChapterChoice = chapters.isNotEmpty
          ? chapters.first.id
          : _createNewChapterSentinel;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _topicsError != null
              ? colorScheme.error
              : colorScheme.outlineVariant,
          width: _topicsError != null ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Syllabus Topics Covered * (${_selectedTopicIds.length} selected)',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              TextButton.icon(
                key: const ValueKey('toggle_inline_topic_creator'),
                onPressed: _isSubmitting
                    ? null
                    : () {
                        setState(() {
                          _showInlineTopicCreator = !_showInlineTopicCreator;
                          _inlineTopicError = null;
                        });
                      },
                icon: Icon(
                  _showInlineTopicCreator
                      ? Icons.close_rounded
                      : Icons.add_circle_outline_rounded,
                  size: 17,
                ),
                label: Text(
                  _showInlineTopicCreator
                      ? 'Close'
                      : '+ Add New Topic to Outline',
                ),
              ),
            ],
          ),

          if (_topicsError != null) ...[
            const SizedBox(height: 4),
            Text(
              _topicsError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          // Inline Ad-Hoc Topic Creation form
          if (_showInlineTopicCreator) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add Topic Directly to Course Outline',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_inlineTopicError != null) ...[
                    Text(
                      _inlineTopicError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('inline_chapter_${_inlineChapterChoice ?? 'new'}'),
                    initialValue: _inlineChapterChoice,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Chapter',
                      isDense: true,
                    ),
                    items: [
                      ...chapters.map(
                        (c) => DropdownMenuItem<String>(
                          value: c.id,
                          child: Text(
                            'Ch. ${c.chapterNumber}: ${c.title}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const DropdownMenuItem<String>(
                        value: _createNewChapterSentinel,
                        child: Text('+ Create New Chapter'),
                      ),
                    ],
                    onChanged: _isSavingInlineTopic
                        ? null
                        : (val) => setState(() => _inlineChapterChoice = val),
                  ),
                  if (_inlineChapterChoice == _createNewChapterSentinel ||
                      chapters.isEmpty) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _newChapterTitleController,
                      enabled: !_isSavingInlineTopic,
                      decoration: const InputDecoration(
                        labelText: 'New Chapter Title',
                        hintText: 'e.g., Network Security',
                        isDense: true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: _newTopicTitleController,
                    enabled: !_isSavingInlineTopic,
                    decoration: const InputDecoration(
                      labelText: 'New Topic Title',
                      hintText: 'e.g., Access Control Lists',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _isSavingInlineTopic
                            ? null
                            : () => setState(() {
                                  _showInlineTopicCreator = false;
                                  _inlineTopicError = null;
                                }),
                        child: const Text('Cancel'),
                      ),
                      FilledButton.icon(
                        key: const ValueKey('save_inline_topic_button'),
                        onPressed: _isSavingInlineTopic
                            ? null
                            : () => _saveInlineTopic(syllabusStore),
                        icon: _isSavingInlineTopic
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 16),
                        label: Text(
                          _isSavingInlineTopic
                              ? 'Saving...'
                              : 'Save & Select Topic',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 8),

          if (chapters.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No chapters or topics in this subject\'s outline yet. '
                'Use "+ Add New Topic to Outline" above to add one.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Column(
              children: chapters.map((chapter) {
                final chapterTopics = syllabusStore.topicsForChapter(chapter.id);
                final allSelected = chapterTopics.isNotEmpty &&
                    chapterTopics
                        .every((t) => _selectedTopicIds.contains(t.id));

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Chapter ${chapter.chapterNumber}: ${chapter.title}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (chapterTopics.isNotEmpty)
                              TextButton(
                                onPressed: _isSubmitting
                                    ? null
                                    : () {
                                        setState(() {
                                          if (allSelected) {
                                            for (final t in chapterTopics) {
                                              _selectedTopicIds.remove(t.id);
                                            }
                                          } else {
                                            for (final t in chapterTopics) {
                                              _selectedTopicIds.add(t.id);
                                            }
                                            _topicsError = null;
                                          }
                                        });
                                      },
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: Text(
                                  allSelected
                                      ? 'Deselect Chapter'
                                      : 'Select All in Chapter',
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (chapterTopics.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                          child: Text(
                            'No topics in this chapter yet.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final topic in chapterTopics)
                          _buildTopicCheckboxRow(
                            topic: topic,
                            testCount: syllabusStore.testCountForTopic(topic.id),
                            theme: theme,
                            colorScheme: colorScheme,
                          ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildTopicCheckboxRow({
    required SubjectTopic topic,
    required int testCount,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    final isSelected = _selectedTopicIds.contains(topic.id);

    return InkWell(
      onTap: _isSubmitting
          ? null
          : () {
              setState(() {
                if (isSelected) {
                  _selectedTopicIds.remove(topic.id);
                } else {
                  _selectedTopicIds.add(topic.id);
                  _topicsError = null;
                }
              });
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: isSelected,
              onChanged: _isSubmitting
                  ? null
                  : (checked) {
                      setState(() {
                        if (checked == true) {
                          _selectedTopicIds.add(topic.id);
                          _topicsError = null;
                        } else {
                          _selectedTopicIds.remove(topic.id);
                        }
                      });
                    },
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 10, right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      topic.title,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (topic.isCovered)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'Taught',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Colors.green.shade800,
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: testCount > 0
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            testCount > 0 ? 'Tested $testCount×' : 'Untested',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: testCount > 0
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
