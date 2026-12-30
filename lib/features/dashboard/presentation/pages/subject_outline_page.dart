import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';

/// Displays a subject's two-level course outline (chapters → sub-topics) and
/// syllabus coverage tracking.
///
/// The outline is openable by anyone holding `syllabus.view` (gated by the
/// caller). Editing — add/edit/delete chapters and topics plus the taught /
/// covered toggle — requires `syllabus.manage` and one of:
///   * Admin / Principal / Vice Principal (institute-wide authority), or
///   * HOD of the subject's department, or
///   * the teacher assigned to the subject (`subjects.teacher_id`) or teaching
///     it in `timetable_slots` (`teacher_id` + `subject_id`).
/// Everyone else sees a read-only view.
class SubjectOutlinePage extends StatefulWidget {
  const SubjectOutlinePage({super.key, required this.subject});

  final Subject subject;

  @override
  State<SubjectOutlinePage> createState() => _SubjectOutlinePageState();
}

class _SubjectOutlinePageState extends State<SubjectOutlinePage> {
  /// Tenant id stamped on newly created chapters / topics.
  ///
  /// The [Subject] model does not carry an institute id, so the default
  /// institute id is used — matching the id used by the seed data and the
  /// dev-bypass login path.
  static const String _instituteId = AppConstants.defaultInstituteId;

  @override
  void initState() {
    super.initState();
    // Refresh outline data when the page opens (e.g. after a background sync).
    unawaited(context.read<SyllabusStore>().init());
  }

  // -----------------------------------------------------------------------
  // Derived helpers
  // -----------------------------------------------------------------------

  List<SubjectChapter> _chapters(SyllabusStore store) =>
      store.chaptersForSubject(widget.subject.id);

  List<SubjectTopic> _topicsForChapter(SyllabusStore store, String chapterId) =>
      store.topicsForChapter(chapterId);

  int _nextChapterNumber(SyllabusStore store) {
    final chapters = _chapters(store);
    if (chapters.isEmpty) return 1;
    return chapters.map((c) => c.chapterNumber).reduce((a, b) => a > b ? a : b) + 1;
  }

  int _nextTopicOrder(SyllabusStore store, String chapterId) =>
      _topicsForChapter(store, chapterId).length + 1;

  String _coveredAtLabel(DateTime? coveredAt) {
    if (coveredAt == null) return '';
    return '${coveredAt.month}/${coveredAt.day} '
        '${coveredAt.hour}:${coveredAt.minute.toString().padLeft(2, '0')}';
  }

  // -----------------------------------------------------------------------
  // Chapter dialogs
  // -----------------------------------------------------------------------

  Future<void> _showChapterDialog({SubjectChapter? chapter}) async {
    final store = context.read<SyllabusStore>();
    final isEdit = chapter != null;
    final titleController = TextEditingController(text: chapter?.title);
    final numberController = TextEditingController(
      text: chapter?.chapterNumber.toString() ?? _nextChapterNumber(store).toString(),
    );
    final descriptionController = TextEditingController(text: chapter?.description);
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: AppResponsive.dialogInsetPadding,
        title: Text(isEdit ? 'Edit chapter' : 'Add chapter'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SizedBox(
            width: double.maxFinite,
            child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: titleController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Chapter title'),
                    validator: (value) =>
                        value == null || value.trim().isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: numberController,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(labelText: 'Chapter number'),
                    keyboardType: TextInputType.number,
                    validator: (value) =>
                        int.tryParse(value?.trim() ?? '') == null
                            ? 'Enter a valid number'
                            : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: descriptionController,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(ctx).pop(true);
            },
            child: Text(isEdit ? 'Save' : 'Add'),
          ),
        ],
      ),
    );

    titleController.dispose();
    numberController.dispose();
    descriptionController.dispose();

    if (saved != true || !mounted) return;
    try {
      final number = int.parse(numberController.text.trim());
      if (isEdit) {
        await store.updateChapter(chapter.copyWith(
          title: titleController.text.trim(),
          chapterNumber: number,
          description: descriptionController.text.trim().isEmpty
              ? null
              : descriptionController.text.trim(),
        ));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chapter updated'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        await store.addChapter(
          instituteId: _instituteId,
          subjectId: widget.subject.id,
          title: titleController.text.trim(),
          chapterNumber: number,
          description: descriptionController.text.trim().isEmpty
              ? null
              : descriptionController.text.trim(),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chapter added'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Permission denied: ${e.permissionCode}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmDeleteChapter(SubjectChapter chapter) async {
    final store = context.read<SyllabusStore>();
    final topicCount = store.topicsForChapter(chapter.id).length;
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete chapter'),
        content: Text(
          topicCount == 0
              ? 'Remove "${chapter.title}" from the course outline?'
              : 'Remove "${chapter.title}"? This will also delete its $topicCount topic'
                  '${topicCount == 1 ? '' : 's'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete == true && mounted) {
      try {
        await store.deleteChapter(chapter.id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${chapter.title} deleted'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } on PermissionDeniedException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission denied: ${e.permissionCode}'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // -----------------------------------------------------------------------
  // Topic dialogs
  // -----------------------------------------------------------------------

  Future<void> _showTopicDialog({
    required String chapterId,
    SubjectTopic? topic,
  }) async {
    final store = context.read<SyllabusStore>();
    final isEdit = topic != null;
    final titleController = TextEditingController(text: topic?.title);
    final orderController = TextEditingController(
      text: topic?.topicOrder.toString() ?? _nextTopicOrder(store, chapterId).toString(),
    );
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: AppResponsive.dialogInsetPadding,
        title: Text(isEdit ? 'Edit topic' : 'Add topic'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SizedBox(
            width: double.maxFinite,
            child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: titleController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Topic title'),
                    validator: (value) =>
                        value == null || value.trim().isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: orderController,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(labelText: 'Topic order'),
                    keyboardType: TextInputType.number,
                    validator: (value) =>
                        int.tryParse(value?.trim() ?? '') == null
                            ? 'Enter a valid number'
                            : null,
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(ctx).pop(true);
            },
            child: Text(isEdit ? 'Save' : 'Add'),
          ),
        ],
      ),
    );

    titleController.dispose();
    orderController.dispose();

    if (saved != true || !mounted) return;
    try {
      final order = int.parse(orderController.text.trim());
      if (isEdit) {
        await store.updateTopic(topic.copyWith(
          title: titleController.text.trim(),
          topicOrder: order,
        ));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Topic updated'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        await store.addTopic(
          instituteId: _instituteId,
          subjectId: widget.subject.id,
          chapterId: chapterId,
          title: titleController.text.trim(),
          topicOrder: order,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Topic added'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Permission denied: ${e.permissionCode}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmDeleteTopic(SubjectTopic topic) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete topic'),
        content: Text('Remove "${topic.title}" from the course outline?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete == true && mounted) {
      try {
        await context.read<SyllabusStore>().deleteTopic(topic.id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${topic.title} deleted'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } on PermissionDeniedException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission denied: ${e.permissionCode}'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // -----------------------------------------------------------------------
  // Coverage toggle
  // -----------------------------------------------------------------------

  Future<void> _toggleTopic(SubjectTopic topic, bool covered) async {
    try {
      await context.read<SyllabusStore>().setTopicCovered(topic.id, covered);
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Permission denied: ${e.permissionCode}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // -----------------------------------------------------------------------
  // Build
  // -----------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final store = context.watch<SyllabusStore>();
    final instituteStore = context.watch<InstituteStore>();
    final timetableStore = context.watch<TimetableStore>();
    final rbacStore = context.watch<RBACStore>();
    final authStore = context.read<AuthStore>();

    final subject = widget.subject;
    final chapters = _chapters(store);
    final topics = store.topicsForSubject(subject.id);
    final completion = store.completionRatioForSubject(subject.id);
    final coveredCount = topics.where((t) => t.isCovered).length;
    final testedCount = topics.where((t) => store.testCountForTopic(t.id) > 0).length;
    final testedPct = topics.isEmpty ? 0 : (testedCount / topics.length * 100).round();

    final canEdit = _canEditSubjectOutline(
      rbac: rbacStore,
      subject: subject,
      instituteStore: instituteStore,
      timetableStore: timetableStore,
      currentUserId: authStore.currentUser?.id,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(subject.name),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      body: LayoutBuilder(
        builder: (_, constraints) {
          final isWide = AppResponsive.isDesktopWidth(constraints.maxWidth);
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
          final content = SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSubjectHeader(subject, colorScheme),
                const SizedBox(height: 16),
                _buildSummaryBar(
                  chapterCount: chapters.length,
                  topicCount: topics.length,
                  coveredCount: coveredCount,
                  completion: completion,
                  testedPct: testedPct,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
                if (!canEdit) ...[
                  const SizedBox(height: 8),
                  Text(
                    'View only — you are not authorized to modify this course outline.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (chapters.isEmpty) ...[
                  _buildEmptyState(canEdit, theme, colorScheme),
                ] else ...[
                  for (final chapter in chapters)
                    _buildChapterCard(
                      store,
                      chapter,
                      canEdit,
                      theme,
                      colorScheme,
                      isMobile: isMobile,
                    ),
                ],
              ],
            ),
          );
          if (!isWide) return content;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: content,
            ),
          );
        },
      ),
      floatingActionButton: canEdit
          ? OnlineActionGuard.builder(
              builder: (context, isOnline) => FloatingActionButton.extended(
                onPressed: isOnline ? () => _showChapterDialog() : null,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add Chapter'),
              ),
            )
          : null,
    );
  }

  Widget _buildSubjectHeader(Subject subject, ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colorScheme.primaryContainer.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      subject.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subject.code,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    if (subject.teacherName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Teacher: ${subject.teacherName}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (subject.contactHours > 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${subject.contactHours.toStringAsFixed(1)} contact hrs/week',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryBar({
    required int chapterCount,
    required int topicCount,
    required int coveredCount,
    required double completion,
    required int testedPct,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.start,
            children: [
              _summaryPill('Chapters', '$chapterCount', colorScheme),
              _summaryPill('Topics', '$topicCount', colorScheme),
              _summaryPill('Covered', '${(completion * 100).round()}%', colorScheme,
                  color: colorScheme.primary),
              _summaryPill('Tested', '$testedPct%', colorScheme),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: completion.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: colorScheme.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$coveredCount of $topicCount topics marked as taught',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryPill(String label, String value, ColorScheme colorScheme,
      {Color? color}) {
    final ink = color ?? colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ink.withValues(alpha: 0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontWeight: FontWeight.bold, color: ink),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(bool canEdit, ThemeData theme, ColorScheme colorScheme) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.description_outlined,
            size: 72,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 16),
          Text(
            'No chapters yet',
            style: theme.textTheme.titleMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Add the first chapter to build the course outline for ${widget.subject.name}.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          if (canEdit)
            FilledButton.icon(
              onPressed: () => _showChapterDialog(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add Chapter'),
            ),
        ],
      ),
    );
  }

  Widget _buildChapterCard(
    SyllabusStore store,
    SubjectChapter chapter,
    bool canEdit,
    ThemeData theme,
    ColorScheme colorScheme, {
    required bool isMobile,
  }) {
    final chapterTopics = _topicsForChapter(store, chapter.id);
    final coveredCount = chapterTopics.where((t) => t.isCovered).length;

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: ExpansionTile(
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: colorScheme.primaryContainer,
          child: Text(
            '${chapter.chapterNumber}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
        ),
        title: Text(
          chapter.title,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
        subtitle: Text(
          '${chapterTopics.length} topic${chapterTopics.length == 1 ? '' : 's'} • '
          '$coveredCount covered',
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canEdit) ...[
              IconButton(
                tooltip: 'Edit chapter',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_rounded, size: 20),
                onPressed: () => _showChapterDialog(chapter: chapter),
              ),
              IconButton(
                tooltip: 'Delete chapter',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                ),
                color: colorScheme.error,
                onPressed: () => _confirmDeleteChapter(chapter),
              ),
            ],
          ],
        ),
        children: [
          for (final topic in chapterTopics)
            _buildTopicRow(store, topic, canEdit, colorScheme, isMobile: isMobile),
          if (canEdit) _buildAddTopicRow(chapter.id, theme, colorScheme),
        ],
      ),
    );
  }

  Widget _buildTopicRow(
    SyllabusStore store,
    SubjectTopic topic,
    bool canEdit,
    ColorScheme colorScheme, {
    required bool isMobile,
  }) {
    final testCount = store.testCountForTopic(topic.id);
    final coveredAtLabel = _coveredAtLabel(topic.coveredAt);

    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: testCount > 0
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        testCount > 0 ? 'Tested $testCount×' : 'Untested',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: testCount > 0
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );

    if (isMobile) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: topic.isCovered,
                  onChanged: canEdit
                      ? (bool? value) => _toggleTopic(topic, value ?? false)
                      : null,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          topic.title,
                          style: topic.isCovered
                              ? const TextStyle(
                                  decoration: TextDecoration.lineThrough,
                                )
                              : null,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Topic ${topic.topicOrder}'
                          '${topic.isCovered && coveredAtLabel.isNotEmpty ? ' • Covered $coveredAtLabel' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                            decoration: topic.isCovered
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: Row(
                children: [
                  badge,
                  const Spacer(),
                  if (canEdit) ...[
                    IconButton(
                      tooltip: 'Edit topic',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_rounded, size: 20),
                      onPressed: () =>
                          _showTopicDialog(chapterId: topic.chapterId, topic: topic),
                    ),
                    IconButton(
                      tooltip: 'Delete topic',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                      ),
                      color: colorScheme.error,
                      onPressed: () => _confirmDeleteTopic(topic),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 2),
      leading: Checkbox(
        value: topic.isCovered,
        onChanged: canEdit
            ? (bool? value) => _toggleTopic(topic, value ?? false)
            : null,
      ),
      title: Text(
        topic.title,
        style: topic.isCovered
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(
        'Topic ${topic.topicOrder}'
        '${topic.isCovered && coveredAtLabel.isNotEmpty ? ' • Covered $coveredAtLabel' : ''}',
        style: TextStyle(
          fontSize: 12,
          color: colorScheme.onSurfaceVariant,
          decoration: topic.isCovered
              ? TextDecoration.lineThrough
              : null,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          badge,
          if (canEdit) ...[
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Edit topic',
              icon: const Icon(Icons.edit_rounded, size: 20),
              onPressed: () => _showTopicDialog(chapterId: topic.chapterId, topic: topic),
            ),
            IconButton(
              tooltip: 'Delete topic',
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 20,
              ),
              color: colorScheme.error,
              onPressed: () => _confirmDeleteTopic(topic),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAddTopicRow(
    String chapterId,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 2),
      leading: Icon(
        Icons.add_circle_outline_rounded,
        color: colorScheme.primary,
      ),
      title: const Text('Add topic'),
      subtitle: const Text('Add a new sub-topic to this chapter'),
      onTap: () => _showTopicDialog(chapterId: chapterId),
    );
  }
}

/// Access control for a subject's course outline.
///
/// Returns `true` when the current user may edit (add / edit / delete
/// chapters and topics, and toggle topic coverage) for [subject].
bool _canEditSubjectOutline({
  required RBACStore rbac,
  required Subject subject,
  required InstituteStore instituteStore,
  required TimetableStore timetableStore,
  required String? currentUserId,
}) {
  if (currentUserId == null ||
      PermissionService.instance.isUserSuspended(currentUserId)) {
    return false;
  }

  if (!rbac.hasPermission(PermissionCodes.syllabusManage)) return false;

  if (!PermissionService.instance.hasPermission(
    PermissionCodes.syllabusManage,
    userId: currentUserId,
    departmentId: subject.departmentId,
  )) {
    return false;
  }

  final roles = rbac.currentUserRoles.isNotEmpty
      ? rbac.currentUserRoles
      : PermissionService.instance
          .roleIdsForUser(currentUserId)
          .map((id) =>
              PermissionService.instance.roleById(id) ??
              PermissionService.instance.roleByCode(id))
          .whereType<Role>()
          .where((r) => !r.isDeleted)
          .toList();

  // Super Admin or institute-wide roles holding syllabus.manage explicitly.
  if (PermissionService.instance.isSuperAdmin(userId: currentUserId)) {
    return true;
  }
  if (roles.any((role) => role.isInstituteWide) &&
      PermissionService.instance.hasPermission(
        PermissionCodes.syllabusManage,
        userId: currentUserId,
      )) {
    return true;
  }

  // HOD / department-scoped roles: strictly within their assigned department(s).
  final userDepts = rbac.currentUserDepartmentIds.isNotEmpty
      ? rbac.currentUserDepartmentIds.toSet()
      : PermissionService.instance.departmentIdsForUser(currentUserId).toSet();
  if (subject.departmentId != null &&
      subject.departmentId!.isNotEmpty &&
      roles.any((role) => role.code == 'hod' || role.isCustom) &&
      userDepts.contains(subject.departmentId) &&
      PermissionService.instance.hasPermission(
        PermissionCodes.syllabusManage,
        userId: currentUserId,
        departmentId: subject.departmentId,
      )) {
    return true;
  }

  // Assigned teacher: via subjects.teacher_id or timetable_slots
  // (teacher_id + subject_id).
  Teacher? assignedTeacher;
  for (final teacher in instituteStore.teachers) {
    if (!teacher.isDeleted && teacher.userId == currentUserId) {
      assignedTeacher = teacher;
      break;
    }
  }
  if (assignedTeacher != null) {
    if (subject.teacherId == assignedTeacher.id) return true;
    final teacher = assignedTeacher;
    if (timetableStore.slots.any(
        (slot) =>
            !slot.isDeleted &&
            slot.teacherId == teacher.id &&
            slot.subjectId == subject.id)) {
      return true;
    }
  }

  return false;
}