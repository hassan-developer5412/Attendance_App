/// A caller's effective read boundary for attendance dashboards and reports.
///
/// Repositories intersect this requested scope with the authenticated user's
/// own permissions, so callers can narrow access but cannot broaden it.
class AttendanceReadScope {
  const AttendanceReadScope({
    this.isInstituteWide = false,
    this.isDenied = false,
    this.isTeacherScoped = false,
    this.teacherId,
    this.departmentIds = const {},
    this.classIds = const {},
    this.subjectIds = const {},
  });

  final bool isInstituteWide;
  final bool isDenied;
  final bool isTeacherScoped;
  final String? teacherId;
  final Set<String> departmentIds;
  final Set<String> classIds;
  final Set<String> subjectIds;

  static const denied = AttendanceReadScope(isDenied: true);
  static const instituteWide = AttendanceReadScope(isInstituteWide: true);
}
