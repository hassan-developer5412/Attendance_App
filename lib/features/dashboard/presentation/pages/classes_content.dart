import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/institute_form_dialogs.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/subjects_content.dart';

/// Admin directory for adding and removing classes.
class ClassesContent extends StatefulWidget {
  const ClassesContent({super.key});

  @override
  State<ClassesContent> createState() => _ClassesContentState();
}

class _ClassesContentState extends State<ClassesContent> {
  String _searchQuery = '';
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SchoolClass> _filtered(InstituteStore store) {
    final query = _searchQuery.toLowerCase().trim();
    if (query.isEmpty) return store.classes;
    return store.classes
        .where(
          (item) => item.displayName.toLowerCase().contains(query),
        )
        .toList();
  }

  Future<void> _confirmDelete(InstituteStore store, SchoolClass item) async {
    final studentCount =
        store.students.where((s) => s.classId == item.id).length;
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete class'),
        content: Text(
          studentCount == 0
              ? 'Remove ${item.displayName} from the institute directory?'
              : 'Remove ${item.displayName}? ${studentCount == 1 ? '1 student' : '$studentCount students'} in this class will also be removed.',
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
        await store.deleteClass(item.id);
      } on PermissionDeniedException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission denied: ${e.permissionCode}'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${item.displayName} deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAddDialog(InstituteStore store) async {
    final result = await showDialog<AddClassResult>(
      context: context,
      builder: (ctx) => AddClassDialog(
        departments: store.activeDepartments,
        sessions: store.academicSessions,
      ),
    );

    if (result == null || !mounted) return;

    try {
      await store.addClass(
        name: result.name,
        section: result.section,
        room: result.room,
        departmentId: result.departmentId,
        academicSessionId: result.academicSessionId,
        className: result.className,
        currentYear: result.currentYear,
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
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${result.name} added'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final store = context.watch<InstituteStore>();
    final items = _filtered(store);
    final guardDepartmentId = PermissionService.instance
            .departmentIdsForUser(PermissionService.instance.currentUserId)
            .firstOrNull ??
        '__ACCESS_DENIED__';

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);

          return Padding(
            padding: AppResponsive.pagePadding(constraints.maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ResponsivePageHeader(
                  title: Text(
                    'Classes',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${items.length} ${items.length == 1 ? 'class' : 'classes'}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  actions: [
                    PermissionGuard(
                      permission: PermissionCodes.classManage,
                      departmentId: guardDepartmentId,
                      fallback: const SizedBox.shrink(),
                      child: OnlineActionGuard.builder(
                        builder: (context, isOnline) => FilledButton.icon(
                          onPressed: isOnline ? () => _showAddDialog(store) : null,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add class'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  decoration: InputDecoration(
                    hintText: 'Search classes by name...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            'No classes found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final studentCount = store.students
                                .where((s) => s.classId == item.id)
                                .length;
                            final subjectCount =
                                store.subjectsForClass(item.id).length;
                            final dept =
                                store.departmentById(item.departmentId);
                            final session = store
                                .academicSessionById(item.academicSessionId);
                            final deptText = dept != null ? dept.code : '';
                            final sessionText =
                                session != null ? session.name : '';

                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 6),
                              child: ListTile(
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: isMobile ? 12 : 16,
                                  vertical: 4,
                                ),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => SubjectsContent(
                                        schoolClass: item,
                                      ),
                                    ),
                                  );
                                },
                                leading: CircleAvatar(
                                  backgroundColor:
                                      colorScheme.primaryContainer,
                                  child: Icon(
                                    Icons.class_rounded,
                                    color: colorScheme.onPrimaryContainer,
                                  ),
                                ),
                                title: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      item.displayName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                    if (deptText.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: colorScheme.secondaryContainer,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          deptText,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: colorScheme
                                                .onSecondaryContainer,
                                          ),
                                        ),
                                      ),
                                    if (sessionText.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: colorScheme
                                              .surfaceContainerHighest,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          sessionText,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    '$subjectCount subjects • $studentCount students',
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    PermissionGuard(
                                      permission: PermissionCodes.classManage,
                                      departmentId: item.departmentId,
                                      fallback: const SizedBox.shrink(),
                                      child: OnlineActionGuard.builder(
                                        builder: (context, isOnline) => IconButton(
                                          tooltip: 'Delete class',
                                          visualDensity: isMobile
                                              ? VisualDensity.compact
                                              : VisualDensity.standard,
                                          icon: Icon(
                                            Icons.delete_outline_rounded,
                                            color: colorScheme.error,
                                          ),
                                          onPressed: isOnline
                                              ? () => _confirmDelete(store, item)
                                              : null,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
