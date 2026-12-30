import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/department.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

/// Result returned by [NoticeFormDialog.showPublishDialog].
class NoticeFormResult {
  const NoticeFormResult({
    required this.title,
    required this.body,
    this.targetRole,
    this.departmentId,
    this.attachmentUrl,
    required this.isPinned,
  });

  final String title;
  final String body;
  final String? targetRole;
  final String? departmentId;
  final String? attachmentUrl;
  final bool isPinned;
}

/// Dialog for publishing a new notice or editing an existing one.
///
/// Open via the static [showPublishDialog] helper which returns a
/// [NoticeFormResult] when the user confirms, or `null` when cancelled.
class NoticeFormDialog extends StatefulWidget {
  const NoticeFormDialog({super.key, this.existing});

  /// When non-null the dialog opens in edit mode with fields pre-filled.
  final Notice? existing;

  // ---------------------------------------------------------------------------
  // Static launcher
  // ---------------------------------------------------------------------------

  /// Shows the dialog and returns a [NoticeFormResult] on confirm, or `null`
  /// if the user cancels.
  static Future<NoticeFormResult?> showPublishDialog(
    BuildContext context, {
    Notice? existing,
  }) {
    return showDialog<NoticeFormResult>(
      context: context,
      builder: (_) => NoticeFormDialog(existing: existing),
    );
  }

  @override
  State<NoticeFormDialog> createState() => _NoticeFormDialogState();
}

class _NoticeFormDialogState extends State<NoticeFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late final TextEditingController _attachmentController;

  String? _targetRole; // null means 'all'
  String? _departmentId;
  bool _isPinned = false;
  bool _didInitDeptScope = false;

  bool get _isEditMode => widget.existing != null;

  T? _maybeRead<T>() {
    try {
      return Provider.of<T>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  ({
    bool canPublishAllDepartments,
    List<Department> allowedDepartments,
  }) _resolveNoticeScope() {
    final instituteStore = _maybeRead<InstituteStore>();
    final rbacStore = _maybeRead<RBACStore>();
    final authStore = _maybeRead<AuthStore>();
    final activeDepartments = instituteStore?.activeDepartments ?? const <Department>[];

    final uid = authStore?.currentUser?.id ?? PermissionService.instance.currentUserId;
    if (uid == null || uid.isEmpty || PermissionService.instance.isUserSuspended(uid)) {
      return (canPublishAllDepartments: false, allowedDepartments: const []);
    }

    final roles = (rbacStore != null && rbacStore.currentUserRoles.isNotEmpty)
        ? rbacStore.currentUserRoles.where((r) => !r.isDeleted).toList()
        : PermissionService.instance
            .roleIdsForUser(uid)
            .map((id) =>
                PermissionService.instance.roleById(id) ??
                PermissionService.instance.roleByCode(id))
            .whereType<Role>()
            .where((r) => !r.isDeleted)
            .toList();

    final hasInstituteWideRole = PermissionService.instance
            .isSuperAdmin(userId: uid) ||
        roles.any(
          (r) => r.isInstituteWide || Role.isCodeInstituteWide(r.code),
        );

    final hasNoticeManageGlobal = authStore != null
        ? authStore.hasPermission(PermissionCodes.noticeManage)
        : PermissionService.instance
            .hasPermission(PermissionCodes.noticeManage, userId: uid);

    final canPublishAll = hasInstituteWideRole && hasNoticeManageGlobal;
    if (canPublishAll) {
      return (
        canPublishAllDepartments: true,
        allowedDepartments: activeDepartments,
      );
    }

    final assignedDeptIds =
        (rbacStore != null && rbacStore.currentUserDepartmentIds.isNotEmpty)
            ? rbacStore.currentUserDepartmentIds.toSet()
            : PermissionService.instance.departmentIdsForUser(uid).toSet();

    final allowed = activeDepartments.where((d) {
      if (!assignedDeptIds.contains(d.id)) return false;
      return authStore != null
          ? authStore.hasPermission(
              PermissionCodes.noticeManage,
              departmentId: d.id,
            )
          : PermissionService.instance.hasPermission(
              PermissionCodes.noticeManage,
              userId: uid,
              departmentId: d.id,
            );
    }).toList();

    return (
      canPublishAllDepartments: false,
      allowedDepartments: allowed,
    );
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _titleController = TextEditingController(text: e?.title ?? '');
    _bodyController = TextEditingController(text: e?.body ?? '');
    _attachmentController =
        TextEditingController(text: e?.attachmentUrl ?? '');
    _targetRole = (e?.targetRole == null || e!.targetRole == 'all')
        ? null
        : e.targetRole;
    _departmentId = e?.departmentId;
    _isPinned = e?.isPinned ?? false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitDeptScope) return;
    _didInitDeptScope = true;
    final scope = _resolveNoticeScope();
    if (!scope.canPublishAllDepartments) {
      final allowedIds = scope.allowedDepartments.map((d) => d.id).toSet();
      if (_departmentId == null || !allowedIds.contains(_departmentId)) {
        _departmentId = scope.allowedDepartments.firstOrNull?.id;
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _attachmentController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!OnlineActionGuard.ensureOnline(context)) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final scope = _resolveNoticeScope();
    final allowedIds = scope.allowedDepartments.map((d) => d.id).toSet();
    if (!scope.canPublishAllDepartments &&
        (_departmentId == null || !allowedIds.contains(_departmentId))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'You can only publish notices to your assigned department.',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final attachmentUrl = _attachmentController.text.trim();
    Navigator.of(context).pop(
      NoticeFormResult(
        title: _titleController.text.trim(),
        body: _bodyController.text.trim(),
        targetRole: _targetRole, // null == 'all'
        departmentId: _departmentId,
        attachmentUrl: attachmentUrl.isEmpty ? null : attachmentUrl,
        isPinned: _isPinned,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final scope = _resolveNoticeScope();
    final allowedDepartments = scope.allowedDepartments;
    final canPublishAll = scope.canPublishAllDepartments;

    final allowedIds = allowedDepartments.map((d) => d.id).toSet();
    final effectiveDeptId = canPublishAll
        ? ((_departmentId == null || allowedIds.contains(_departmentId))
            ? _departmentId
            : null)
        : (allowedIds.contains(_departmentId)
            ? _departmentId
            : allowedDepartments.firstOrNull?.id);
    if (effectiveDeptId != _departmentId) {
      _departmentId = effectiveDeptId;
    }

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: Row(
        children: [
          Icon(
            _isEditMode ? Icons.edit_note_rounded : Icons.campaign_rounded,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _isEditMode ? 'Edit Notice' : 'Publish Notice',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Title ──────────────────────────────────────────────────
                  TextFormField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: 'Title *',
                      prefixIcon: Icon(Icons.title_rounded),
                    ),
                    textCapitalization: TextCapitalization.sentences,
                    validator: (val) =>
                        val == null || val.trim().isEmpty ? 'Title is required' : null,
                  ),
                  const SizedBox(height: 14),

                  // ── Body ───────────────────────────────────────────────────
                  TextFormField(
                    controller: _bodyController,
                    decoration: const InputDecoration(
                      labelText: 'Notice Body *',
                      alignLabelWithHint: true,
                      prefixIcon: Padding(
                        padding: EdgeInsets.only(bottom: 48),
                        child: Icon(Icons.article_outlined),
                      ),
                    ),
                    minLines: 3,
                    maxLines: 6,
                    textCapitalization: TextCapitalization.sentences,
                    validator: (val) =>
                        val == null || val.trim().isEmpty ? 'Body is required' : null,
                  ),
                  const SizedBox(height: 14),

                  // ── Target Audience ────────────────────────────────────────
                  AppDropdownButtonFormField<String?>(
                    initialValue: _targetRole,
                    isExpanded: true,
                    labelText: 'Target Audience',
                    icon: const Icon(Icons.people_alt_outlined),
                    items: const [
                      DropdownMenuItem(
                        value: null,
                        child: Text('All', overflow: TextOverflow.ellipsis),
                      ),
                      DropdownMenuItem(
                        value: 'teacher',
                        child: Text('Teachers', overflow: TextOverflow.ellipsis),
                      ),
                      DropdownMenuItem(
                        value: 'student',
                        child: Text('Students', overflow: TextOverflow.ellipsis),
                      ),
                    ],
                    onChanged: (val) => setState(() => _targetRole = val),
                  ),
                  const SizedBox(height: 14),

                  // ── Department ─────────────────────────────────────────────
                  AppDropdownButtonFormField<String?>(
                    key: ValueKey('notice-dept-$effectiveDeptId-${canPublishAll ? "all" : "scoped"}'),
                    initialValue: effectiveDeptId,
                    isExpanded: true,
                    labelText: 'Department',
                    icon: const Icon(Icons.apartment_rounded),
                    items: [
                      if (canPublishAll)
                        const DropdownMenuItem(
                          value: null,
                          child: Text(
                            'All Departments',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ...allowedDepartments.map(
                        (d) => DropdownMenuItem(
                          value: d.id,
                          child: Text(d.name, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                    validator: (val) {
                      if (!canPublishAll &&
                          (val == null || !allowedIds.contains(val))) {
                        return 'Select an assigned department';
                      }
                      return null;
                    },
                    onChanged: (val) => setState(() => _departmentId = val),
                  ),
                  const SizedBox(height: 14),

                  // ── Attachment URL ─────────────────────────────────────────
                  TextFormField(
                    controller: _attachmentController,
                    decoration: const InputDecoration(
                      labelText: 'Attachment URL (optional)',
                      prefixIcon: Icon(Icons.attachment_rounded),
                      hintText: 'https://…',
                    ),
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 8),

                  // ── Pin to Top ─────────────────────────────────────────────
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    child: SwitchListTile(
                      value: _isPinned,
                      onChanged: (val) => setState(() => _isPinned = val),
                      title: const Text('Pin to Top'),
                      subtitle: const Text(
                        'Pinned notices appear above all others',
                      ),
                      secondary: Icon(
                        Icons.push_pin_rounded,
                        color: _isPinned ? colorScheme.primary : null,
                      ),
                      dense: true,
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: Icon(
            _isEditMode ? Icons.save_rounded : Icons.send_rounded,
            size: 18,
          ),
          label: Text(_isEditMode ? 'Save Changes' : 'Publish'),
        ),
      ],
    );
  }
}
