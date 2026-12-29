import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/utils/student_id_card_pdf_service.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/portal_switcher_menu.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/student_id_card_export_dialog.dart';
import 'package:attendance_app/features/auth/presentation/login_screen.dart';
import 'package:attendance_app/features/auth/presentation/password_change_screen.dart';
import 'package:attendance_app/features/student_view/presentation/widgets/portal_shared_widgets.dart';

export 'package:attendance_app/core/widgets/portal_switcher_menu.dart'
    show ActivePortal;

/// Self-Service portal for students.
///
/// Provides:
/// 1. Class Schedule & Enrolled Subjects
/// 2. Personal Attendance History & Statistics
/// 3. Self-Service Leave Applications with Supabase Storage attachments & offline queuing
class StudentSelfViewContent extends StatefulWidget {
  final int initialTab;
  final String? studentId;
  final List<ActivePortal>? availablePortals;
  final ActivePortal? activePortal;
  final ValueChanged<ActivePortal>? onSwitchPortal;
  final String? staffRoleLabel;

  const StudentSelfViewContent({
    super.key,
    this.initialTab = 0,
    this.studentId,
    this.availablePortals,
    this.activePortal,
    this.onSwitchPortal,
    this.staffRoleLabel,
  });

  @override
  State<StudentSelfViewContent> createState() => _StudentSelfViewContentState();
}

class _StudentSelfViewContentState extends State<StudentSelfViewContent>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  bool _isLoading = true;
  Student? _student;
  SchoolClass? _studentClass;
  Department? _department;
  List<Subject> _enrolledSubjects = [];
  List<Map<String, dynamic>> _detailedAttendanceLogs = [];

  // Leave filtering
  String _leaveFilterStatus = 'All';

  // Resolved identity
  String _resolvedStudentId = '';
  String _resolvedStudentName = '';
  bool _isAuthenticatedStudentLink = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 5,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 4),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAllData());
  }

  @override
  void didUpdateWidget(covariant StudentSelfViewContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _tabController.animateTo(widget.initialTab.clamp(0, 4));
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  LeaveStore? _getLeaveStore() {
    try {
      return Provider.of<LeaveStore>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadAllData() async {
    if (_student == null && _resolvedStudentId.isEmpty) {
      setState(() => _isLoading = true);
    }

    try {
      AuthStore? authStore;
      InstituteStore? instituteStore;
      AttendanceStore? attendanceStore;
      TimetableStore? timetableStore;
      NoticeStore? noticeStore;

      try {
        authStore = Provider.of<AuthStore>(context, listen: false);
      } catch (_) {}
      try {
        instituteStore = Provider.of<InstituteStore>(context, listen: false);
      } catch (_) {}
      try {
        attendanceStore = Provider.of<AttendanceStore>(context, listen: false);
      } catch (_) {}
      try {
        timetableStore = Provider.of<TimetableStore>(context, listen: false);
      } catch (_) {}
      try {
        noticeStore = Provider.of<NoticeStore>(context, listen: false);
      } catch (_) {}

      final user = authStore?.currentUser;
      final studentRepo = StudentRepository();

      // 1. Resolve Student Record strictly via students.user_id when signed in
      // (mirrors ParentViewContent). Explicit preview IDs remain supported only
      // when no signed-in user exists.
      Student? student;
      if (user != null) {
        if (instituteStore != null) {
          student = instituteStore.students
              .where((s) => s.userId == user.id && s.isActive && !s.isDeleted)
              .firstOrNull;
        }
        if (student == null) {
          try {
            student = await studentRepo
                .getByUserId(user.id)
                .timeout(
                  const Duration(milliseconds: 500),
                  onTimeout: () => null,
                );
          } catch (_) {}
        }
      } else if (widget.studentId != null && widget.studentId!.isNotEmpty) {
        try {
          student = await studentRepo
              .getById(widget.studentId!)
              .timeout(
                const Duration(milliseconds: 500),
                onTimeout: () => null,
              );
        } catch (_) {}
        if (student == null && instituteStore != null) {
          student = instituteStore.students
              .where((s) => s.id == widget.studentId)
              .firstOrNull;
        }
      }

      _student = student;
      _isAuthenticatedStudentLink = user != null && student?.userId == user.id;
      _resolvedStudentId =
          student?.id ?? (user == null ? widget.studentId : null) ?? '';
      _resolvedStudentName = student?.name ?? user?.displayName ?? '';

      // 2. Resolve Class and Subjects
      if (student != null && instituteStore != null) {
        _studentClass = instituteStore.classById(student.classId);
        _department = instituteStore.departmentById(student.departmentId);
        _enrolledSubjects = instituteStore.subjectsForClassAndYear(
          student.classId,
          student.currentYear,
        );
        if (_enrolledSubjects.isEmpty) {
          _enrolledSubjects = instituteStore.subjectsForClass(student.classId);
        }
      } else {
        _studentClass = null;
        _department = null;
        _enrolledSubjects = [];
      }

      // 3. Ensure TimetableStore & NoticeStore are initialized if empty
      if (timetableStore != null && timetableStore.slots.isEmpty) {
        try {
          await timetableStore.init().timeout(
            const Duration(milliseconds: 500),
            onTimeout: () {},
          );
        } catch (_) {}
      }
      if (noticeStore != null && noticeStore.notices.isEmpty) {
        try {
          await noticeStore.init().timeout(
            const Duration(milliseconds: 500),
            onTimeout: () {},
          );
        } catch (_) {}
      }

      // 3. Resolve Attendance Logs
      if (attendanceStore != null && _resolvedStudentId.isNotEmpty) {
        try {
          _detailedAttendanceLogs = await attendanceStore
              .getDetailedAttendanceForStudent(_resolvedStudentId)
              .timeout(
                const Duration(milliseconds: 500),
                onTimeout: () => const [],
              );
        } catch (_) {
          // Fallback to AttendanceRepository if AttendanceStore fails
          try {
            _detailedAttendanceLogs = await AttendanceRepository()
                .getDetailedAttendanceForStudent(_resolvedStudentId)
                .timeout(
                  const Duration(milliseconds: 500),
                  onTimeout: () => const [],
                );
          } catch (_) {}
        }
      } else {
        _detailedAttendanceLogs = [];
      }

      // 4. Resolve Leaves using LeaveStore / LeaveRepository
      final leaveStore = _getLeaveStore();
      if (leaveStore != null && _resolvedStudentId.isNotEmpty) {
        try {
          await leaveStore
              .loadAll(studentId: _resolvedStudentId)
              .timeout(const Duration(milliseconds: 500), onTimeout: () {});
        } catch (_) {}
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _showApplyLeaveModal() async {
    final result = await showModalBottomSheet<_LeaveApplicationFormData>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ApplyLeaveBottomSheet(
        studentName: _resolvedStudentName,
        studentId: _resolvedStudentId,
      ),
    );

    if (result == null || !mounted) return;

    // Apply leave through LeaveStore
    final leaveStore = _getLeaveStore();
    if (leaveStore != null) {
      await leaveStore.applyLeave(
        requesterName: result.studentName,
        leaveType: result.leaveType,
        startDate: result.startDate,
        endDate: result.endDate,
        reason: result.reason,
        studentId: result.studentId,
        attachmentUrl: result.attachmentUrl,
      );
    } else {
      // Fallback directly to repository if store is not in scope
      final repo = LeaveRepository();
      await repo.insert(
        LeaveRequest(
          requesterName: result.studentName,
          leaveType: result.leaveType,
          startDate: result.startDate,
          endDate: result.endDate,
          reason: result.reason,
          studentId: result.studentId,
          attachmentUrl: result.attachmentUrl,
        ),
      );
      setState(() {});
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.attachmentUrl != null &&
                    result.attachmentUrl!.startsWith('offline_queued://')
                ? 'Leave request submitted! Document queued for upload once online.'
                : 'Leave request submitted successfully!',
          ),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      setState(() {});
    }
  }

  Future<void> _downloadMyIdCard() async {
    final student = _student;
    if (student == null || !_isAuthenticatedStudentLink) return;
    final store = Provider.of<InstituteStore?>(context, listen: false);
    final cls = store?.classById(student.classId) ?? _studentClass;
    final department =
        store?.departmentById(student.departmentId ?? cls?.departmentId) ??
        _department;
    final session = store?.academicSessionById(
      student.academicSessionId ?? cls?.academicSessionId,
    );
    final authUser = Provider.of<AuthStore?>(
      context,
      listen: false,
    )?.currentUser;
    final photoBytes = await ProfilePhotoService.instance.getPhotoBytes(
      authUser?.photoPath ?? student.photoPath,
    );
    if (!mounted) return;

    final options = await StudentIdCardExportDialog.show(
      context: context,
      students: [student],
      initialSession: session ?? store?.currentAcademicSession,
      studentsMissingPhotos: photoBytes == null ? {student.id} : const {},
    );
    if (options == null || !mounted) return;

    final now = DateTime.now();
    final academicYear =
        session?.name ??
        store?.currentAcademicSession?.name ??
        '${now.year}-${(now.year + 1).toString().substring(2)}';
    final className = cls?.className.trim().isNotEmpty == true
        ? cls!.className.trim()
        : cls?.displayName ?? '-';
    final data = StudentIdCardData(
      student: student,
      departmentCode: department?.code ?? '-',
      technologyLabel: department?.code ?? department?.name ?? '-',
      classLabel: '$className - ${student.currentYear}',
      yearLabel: student.currentYear,
      academicYear: academicYear,
      issueDate: options.issueDate,
      validDate: options.validDate,
      photoBytes: photoBytes,
      includeQrCode: options.includeQrCode,
    );
    try {
      final bytes = await StudentIdCardPdfService.buildSingleCardPdf(data);
      if (options.sharePdf) {
        await StudentIdCardPdfService.sharePdf(
          bytes,
          fileName: 'student_id_${student.rollNumber}.pdf',
        );
      } else {
        await StudentIdCardPdfService.printPdf(
          bytes,
          fileName: 'student_id_${student.rollNumber}.pdf',
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not export ID card: $error'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmLogout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Logout'),
        content: const Text(
          'Are you sure you want to log out of your account?',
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
            child: const Text('Logout'),
          ),
        ],
      ),
    );

    if (shouldLogout == true && mounted) {
      try {
        final authStore = Provider.of<AuthStore>(context, listen: false);
        await authStore
            .logout(clearSecure: true)
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('Logout failed in StudentSelfViewContent: $e');
      }
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  /// Opens the voluntary password-change screen for the logged-in student.
  Future<void> _showChangePassword() async {
    final authStore = Provider.of<AuthStore>(context, listen: false);
    if (authStore.currentUser == null) return;

    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PasswordChangeScreen(isMandatory: false),
      ),
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Password changed successfully. Please use your new password to sign in.',
        ),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 3),
      ),
    );
  }

  Widget _buildPortalTitle(ThemeData theme, ColorScheme colorScheme) {
    final titleText = Text(
      'Student Portal — ${_resolvedStudentName.isNotEmpty ? _resolvedStudentName : "Self Service"}',
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      overflow: TextOverflow.ellipsis,
    );

    final portals = widget.availablePortals;
    final onSwitch = widget.onSwitchPortal;
    if (portals == null || portals.length < 2 || onSwitch == null) {
      return titleText;
    }

    final currentPortal = widget.activePortal ?? ActivePortal.student;
    final staffLabel = widget.staffRoleLabel?.trim().isNotEmpty == true
        ? widget.staffRoleLabel!.trim()
        : 'Staff';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        titleText,
        PortalSwitcherMenu(
          key: const ValueKey('portal-switcher-student'),
          label: 'Student Portal',
          staffRoleLabel: staffLabel,
          eligiblePortals: portals,
          activePortal: currentPortal,
          onSelected: onSwitch,
          alignmentOffset: const Offset(0, 6),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: _buildPortalTitle(theme, colorScheme),
        actions: [
          IconButton(
            icon: const Icon(Icons.lock_outline_rounded),
            tooltip: 'Change Password',
            onPressed: _showChangePassword,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Logout',
            onPressed: _confirmLogout,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: const [
            Tab(icon: Icon(Icons.schedule_rounded), text: 'Schedule'),
            Tab(icon: Icon(Icons.fact_check_rounded), text: 'Attendance'),
            Tab(icon: Icon(Icons.event_busy_rounded), text: 'My Leaves'),
            Tab(icon: Icon(Icons.campaign_rounded), text: 'Notices'),
            Tab(icon: Icon(Icons.event_note_rounded), text: 'Tests & Exams'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Loading student portal...'),
                ],
              ),
            )
          : TabBarView(
              controller: _tabController,
              children: [
                guardPortalSection(
                  context,
                  permission: PermissionCodes.timetableView,
                  sectionName: 'Schedule & Timetable',
                  child: _buildScheduleTab(theme, colorScheme),
                ),
                guardPortalSection(
                  context,
                  permission: PermissionCodes.attendanceView,
                  sectionName: 'Attendance',
                  child: PortalAttendanceView(
                    logs: _detailedAttendanceLogs,
                    isLinked:
                        _student != null || _detailedAttendanceLogs.isNotEmpty,
                    unlinkedMessage:
                        'Your account is not linked to a student record yet. '
                        'Attendance records will appear once linked or synced.',
                    onRefresh: _loadAllData,
                  ),
                ),
                guardPortalSection(
                  context,
                  permission: PermissionCodes.leaveView,
                  sectionName: 'Leave Applications',
                  child: _buildLeavesTab(theme, colorScheme),
                ),
                guardPortalSection(
                  context,
                  permission: PermissionCodes.noticeView,
                  sectionName: 'Notices',
                  child: PortalNoticesView(
                    audienceRole:
                        PermissionService.instance.hasPermission(
                          PermissionCodes.noticeManage,
                        )
                        ? null
                        : 'student',
                    departmentId: _department?.id ?? _student?.departmentId,
                    onRefresh: _loadAllData,
                  ),
                ),
                guardPortalSection(
                  context,
                  permission: PermissionCodes.testView,
                  sectionName: 'Tests & Exams',
                  child: PortalTestsAndExamsView(
                    classId: _student?.classId,
                    academicSessionId: _student?.academicSessionId,
                    studentId: _resolvedStudentId,
                    isParentView: false,
                  ),
                ),
              ],
            ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 0: Class Schedule & Weekly Timetable
  // ---------------------------------------------------------------------------
  Widget _buildScheduleTab(ThemeData theme, ColorScheme colorScheme) {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PortalStudentInfoCard(
              displayName: _resolvedStudentName,
              student: _student,
              studentClass: _studentClass,
              department: _department,
            ),
            if (_isAuthenticatedStudentLink) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _downloadMyIdCard,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download My ID Card'),
                ),
              ),
            ],
            const SizedBox(height: 20),
            UpcomingTestsSummaryCard(
              classId: _student?.classId,
              academicSessionId: _student?.academicSessionId,
              onViewAll: () => _tabController.animateTo(4),
            ),
            const SizedBox(height: 20),
            Text(
              'Weekly Class & Lab Timetable',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            PortalWeeklyTimetableSection(
              key: ValueKey('student-timetable-$_resolvedStudentId'),
              classId: _student?.classId,
              studentId: _resolvedStudentId,
              isLinked: _student != null,
              unlinkedMessage:
                  'Your account is not linked to a class yet. '
                  'Your weekly timetable will appear once linked.',
            ),
            const SizedBox(height: 20),
            Text(
              'Enrolled Subjects & Classes',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            if (_enrolledSubjects.isEmpty)
              const PortalEmptyStateCard(
                icon: Icons.menu_book_outlined,
                title: 'No Enrolled Subjects',
                message: 'No enrolled subjects found for this session.',
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _enrolledSubjects.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (ctx, index) {
                  final sub = _enrolledSubjects[index];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: colorScheme.primaryContainer,
                        child: Text(
                          sub.code.isNotEmpty ? sub.code[0] : 'S',
                          style: TextStyle(
                            color: colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        sub.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text('${sub.code} • ${sub.subjectType.label}'),
                      trailing: Chip(
                        label: Text(sub.year.isNotEmpty ? sub.year : 'General'),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: My Leaves
  // ---------------------------------------------------------------------------
  Widget _buildLeavesTab(ThemeData theme, ColorScheme colorScheme) {
    LeaveStore? leaveStore;
    try {
      leaveStore = Provider.of<LeaveStore>(context, listen: true);
    } catch (_) {
      leaveStore = null;
    }

    final studentLeaves = _resolvedStudentId.isNotEmpty
        ? (leaveStore?.requestsForStudent(_resolvedStudentId) ?? [])
        : <LeaveRequest>[];

    final filtered = studentLeaves.where((r) {
      if (_leaveFilterStatus == 'All') return true;
      return r.status.displayName.toLowerCase() ==
          _leaveFilterStatus.toLowerCase();
    }).toList();

    final pendingCount = studentLeaves
        .where((r) => r.status == LeaveStatus.pending)
        .length;
    final approvedCount = studentLeaves
        .where((r) => r.status == LeaveStatus.approved)
        .length;
    final rejectedCount = studentLeaves
        .where((r) => r.status == LeaveStatus.rejected)
        .length;

    return RefreshIndicator(
      onRefresh: () async {
        if (leaveStore != null) {
          await leaveStore.loadAll(studentId: _resolvedStudentId);
        }
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top action bar
            ResponsivePageHeader(
              title: Text(
                'My Leave Applications',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                'Submit and track your leave status and teacher remarks',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              actions: [
                FilledButton.icon(
                  onPressed: _showApplyLeaveModal,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Apply for Leave'),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Stat chips
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _leaveStatChip('Pending', pendingCount, Colors.orange),
                _leaveStatChip('Approved', approvedCount, Colors.green),
                _leaveStatChip('Rejected', rejectedCount, Colors.red),
              ],
            ),
            const SizedBox(height: 16),

            // Filter chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: ['All', 'Pending', 'Approved', 'Rejected'].map((
                  status,
                ) {
                  final isSelected = _leaveFilterStatus == status;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(status),
                      selected: isSelected,
                      onSelected: (selected) {
                        setState(
                          () => _leaveFilterStatus = selected ? status : 'All',
                        );
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 16),

            // Leaves list
            if (filtered.isEmpty)
              const PortalEmptyStateCard(
                icon: Icons.event_available_rounded,
                title: 'No leave requests found',
                message: 'Need time off? Click "Apply for Leave" above to submit an application.',
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (ctx, index) {
                  return PortalLeaveRequestCard(item: filtered[index]);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _leaveStatChip(String label, int count, Color color) {
    return Chip(
      avatar: CircleAvatar(backgroundColor: color, radius: 5),
      label: Text('$label: $count'),
      visualDensity: VisualDensity.compact,
    );
  }
}

// ---------------------------------------------------------------------------
// Apply Leave Bottom Sheet / Dialog
// ---------------------------------------------------------------------------

class _LeaveApplicationFormData {
  final String studentName;
  final String studentId;
  final String leaveType;
  final DateTime startDate;
  final DateTime endDate;
  final String reason;
  final String? attachmentUrl;

  _LeaveApplicationFormData({
    required this.studentName,
    required this.studentId,
    required this.leaveType,
    required this.startDate,
    required this.endDate,
    required this.reason,
    this.attachmentUrl,
  });
}

class _ApplyLeaveBottomSheet extends StatefulWidget {
  final String studentName;
  final String studentId;

  const _ApplyLeaveBottomSheet({
    required this.studentName,
    required this.studentId,
  });

  @override
  State<_ApplyLeaveBottomSheet> createState() => _ApplyLeaveBottomSheetState();
}

class _ApplyLeaveBottomSheetState extends State<_ApplyLeaveBottomSheet> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _subjectController;
  late final TextEditingController _reasonController;

  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now();

  // Attachment state
  String? _attachedFileName;
  Uint8List? _attachedFileBytes;
  bool _isUploadingAttachment = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.studentName);
    _subjectController = TextEditingController();
    _reasonController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _subjectController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _startDate : _endDate,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate.isBefore(_startDate)) _endDate = _startDate;
      } else {
        _endDate = picked;
      }
    });
  }

  static const _allowedImageExtensions = {'jpg', 'jpeg', 'png', 'webp'};

  Future<void> _pickImageAttachment() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked == null) return;

    final name = picked.name;
    final dotIndex = name.lastIndexOf('.');
    final ext =
        (picked.extension ??
                (dotIndex >= 0 ? name.substring(dotIndex + 1) : ''))
            .toLowerCase();
    if (!_allowedImageExtensions.contains(ext)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a JPG, JPEG, PNG, or WEBP image.'),
        ),
      );
      return;
    }

    Uint8List bytes = await picked.readAsBytes();
    if (bytes.isEmpty && picked.path != null) {
      bytes = await File(picked.path!).readAsBytes();
    }
    if (bytes.isEmpty) return;

    if (!mounted) return;
    setState(() {
      _attachedFileName = name;
      _attachedFileBytes = bytes;
    });
  }

  String _imageContentType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  void _clearAttachment() {
    setState(() {
      _attachedFileName = null;
      _attachedFileBytes = null;
    });
  }

  Future<void> _submit() async {
    if (!OnlineActionGuard.ensureOnline(context)) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isUploadingAttachment = true);

    String? attachmentUrl;
    if (_attachedFileName != null && _attachedFileBytes != null) {
      try {
        attachmentUrl = await SyncService.instance.uploadAttachment(
          fileName: _attachedFileName!,
          bytes: _attachedFileBytes!,
          contentType: _imageContentType(_attachedFileName!),
        );
      } on OfflineWriteException catch (e) {
        if (!mounted) return;
        setState(() => _isUploadingAttachment = false);
        OnlineActionGuard.showOfflineSnackBar(context, e.message);
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() => _isUploadingAttachment = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Attachment upload failed: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    if (!mounted) return;
    setState(() => _isUploadingAttachment = false);

    Navigator.of(context).pop(
      _LeaveApplicationFormData(
        studentName: _nameController.text.trim(),
        studentId: widget.studentId,
        leaveType: _subjectController.text.trim(),
        startDate: _startDate,
        endDate: _endDate,
        reason: _reasonController.text.trim(),
        attachmentUrl: attachmentUrl,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);

    return Container(
      constraints: BoxConstraints(maxHeight: mediaQuery.size.height * 0.85),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        20,
        24,
        mediaQuery.viewInsets.bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              Text(
                'Apply for Leave',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Submit your leave dates, reason, and supporting medical documents',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),

              // Student Name
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Student Name',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
                validator: (val) =>
                    val == null || val.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 14),

              // Leave Subject
              TextFormField(
                controller: _subjectController,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Leave Subject',
                  hintText: 'e.g., Medical emergency, Family function',
                  prefixIcon: Icon(Icons.subject_rounded),
                ),
                validator: (val) =>
                    val == null || val.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 14),

              // Dates Picker
              ResponsiveFormRow(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: true),
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                      'From: ${DateFormat('d MMM yyyy').format(_startDate)}',
                      softWrap: false,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: false),
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                      'To: ${DateFormat('d MMM yyyy').format(_endDate)}',
                      softWrap: false,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Reason
              TextFormField(
                controller: _reasonController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Reason for Leave',
                  alignLabelWithHint: true,
                  hintText: 'e.g. Fever and flu, advised complete bed rest by doctor...',
                ),
                validator: (val) => val == null || val.trim().isEmpty
                    ? 'Please enter a reason'
                    : null,
              ),
              const SizedBox(height: 16),

              // Supporting Document / Attachment
              Text(
                'Supporting Document (Optional)',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Attach a doctor note or medical certificate (uploaded to Supabase Storage with offline sync):',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),

              if (_attachedFileName == null) ...[
                OutlinedButton.icon(
                  onPressed: _pickImageAttachment,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 18,
                  ),
                  label: const Text('Attach Image (JPG, PNG, WEBP)'),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      if (_attachedFileBytes != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(
                            _attachedFileBytes!,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.image_not_supported_outlined,
                              color: colorScheme.primary,
                            ),
                          ),
                        )
                      else
                        Icon(Icons.image_rounded, color: colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _attachedFileName!,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${_attachedFileBytes?.lengthInBytes ?? 0} bytes • Supabase Storage Ready',
                              style: TextStyle(
                                fontSize: 11,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _clearAttachment,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: 'Remove attachment',
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // Actions
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton.icon(
                    onPressed: _isUploadingAttachment ? null : _submit,
                    icon: _isUploadingAttachment
                        ? const Icon(Icons.hourglass_top_rounded, size: 18)
                        : const Icon(Icons.send_rounded, size: 18),
                    label: Text(
                      _isUploadingAttachment
                          ? 'Submitting...'
                          : 'Submit Leave Request',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
