import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/lab_inventory_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/classes_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/lab_inventory_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/leave_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/students_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/subjects_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/teachers_content.dart';

const _allowedDepartmentId = 'allowed-department';
const _outsideDepartmentId = 'outside-department';
const _hodPermissions = {
  PermissionCodes.classManage,
  PermissionCodes.studentEdit,
  PermissionCodes.studentCreate,
  PermissionCodes.studentDelete,
  PermissionCodes.teacherCreate,
  PermissionCodes.teacherEdit,
  PermissionCodes.teacherDelete,
  PermissionCodes.syllabusView,
  PermissionCodes.leaveApprove,
  PermissionCodes.labManage,
};

class _ScopedRBACStore extends RBACStore {
  _ScopedRBACStore();

  @override
  bool get isAuthenticated => true;

  @override
  bool get isLoaded => true;

  @override
  bool hasPermission(
    String permission, {
    String? userId,
    String? departmentId,
    String? classId,
    String? ownerUserId,
  }) =>
      _hodPermissions.contains(permission) &&
      (departmentId == null || departmentId == _allowedDepartmentId);
}

class _FixtureInstituteStore extends InstituteStore {
  _FixtureInstituteStore({
    required this.schoolClass,
    required this.student,
    required this.teacher,
    required this.subject,
    required this.departments,
  });

  final SchoolClass schoolClass;
  final Student student;
  final Teacher teacher;
  final Subject subject;
  @override
  final List<Department> departments;

  @override
  List<SchoolClass> get classes => [schoolClass];

  @override
  List<Student> get students => [student];

  @override
  List<Teacher> get teachers => [teacher];

  @override
  List<Subject> get subjects => [subject];

  @override
  List<Department> get activeDepartments => departments;

  @override
  Department? departmentById(String? id) =>
      departments.where((department) => department.id == id).firstOrNull;

  @override
  SchoolClass? classById(String? id) =>
      id == schoolClass.id ? schoolClass : null;

  @override
  String classLabel(String? classId) =>
      classId == schoolClass.id ? schoolClass.displayName : 'Unassigned';

  @override
  AcademicSession? academicSessionById(String? id) => null;

  @override
  List<Subject> subjectsForClass(String classId) =>
      classId == schoolClass.id ? [subject] : const [];

  @override
  List<Subject> subjectsForTeacher(String teacherId) =>
      teacherId == teacher.id ? [subject] : const [];
}

class _FixtureLeaveStore extends LeaveStore {
  _FixtureLeaveStore(this.request) : super();

  final LeaveRequest request;

  @override
  List<LeaveRequest> get requests => [request];

  @override
  String? departmentIdFor(LeaveRequest request) => _outsideDepartmentId;

  @override
  Future<void> loadAll({
    String? studentId,
    String? departmentId,
    bool silent = false,
  }) async {}
}

class _FixtureLabInventoryStore extends LabInventoryStore {
  _FixtureLabInventoryStore(this.item) : super();

  final LabInventory item;

  @override
  List<LabInventory> get items => [item];

  @override
  int get lowStockCount => 0;
}

void main() {
  late _FixtureInstituteStore instituteStore;
  late _FixtureLeaveStore leaveStore;
  late _FixtureLabInventoryStore labInventoryStore;
  late _ScopedRBACStore rbacStore;
  late SyllabusStore syllabusStore;
  late UserStore userStore;
  late SchoolClass outsideClass;
  late Student outsideStudent;
  late Teacher outsideTeacher;
  late Subject outsideSubject;
  late LabInventory outsideLabItem;

  setUp(() {
    PermissionService.instance.reset();
    final hodRole = Role(id: 'module-ui-hod', name: 'HOD', code: 'hod');
    PermissionService.instance.loadRoles([hodRole]);
    for (final permission in _hodPermissions) {
      PermissionService.instance.grantPermissionToRole(hodRole.id, permission);
    }
    PermissionService.instance.assignRoleToUser('module-ui-user', hodRole.id);
    PermissionService.instance.setUserDepartments('module-ui-user', [
      _allowedDepartmentId,
    ]);
    PermissionService.instance.currentUserId = 'module-ui-user';

    outsideClass = SchoolClass(
      id: 'outside-class',
      name: 'Outside Class',
      section: 'A',
      room: '101',
      departmentId: _outsideDepartmentId,
    );
    outsideStudent = Student(
      id: 'outside-student',
      name: 'Outside Student',
      rollNumber: 'OUT-1',
      classId: outsideClass.id,
    );
    outsideTeacher = Teacher(
      id: 'outside-teacher',
      name: 'Outside Teacher',
      subject: 'Outside Subject',
      departmentId: _outsideDepartmentId,
    );
    outsideSubject = Subject(
      id: 'outside-subject',
      name: 'Outside Subject',
      code: 'OUT-101',
      teacherName: outsideTeacher.name,
      teacherId: outsideTeacher.id,
      classId: outsideClass.id,
      departmentId: _outsideDepartmentId,
    );
    outsideLabItem = LabInventory(
      id: 'outside-lab-item',
      itemName: 'Outside Lab Item',
      departmentId: _outsideDepartmentId,
      category: InventoryCategory.hardwareEquipment,
      currentStock: 5,
      unit: 'pcs',
      reorderLevel: 1,
    );

    final departments = [
      Department(
        id: _allowedDepartmentId,
        name: 'Allowed Department',
        code: 'ALW',
      ),
      Department(
        id: _outsideDepartmentId,
        name: 'Outside Department',
        code: 'OUT',
      ),
    ];
    instituteStore = _FixtureInstituteStore(
      schoolClass: outsideClass,
      student: outsideStudent,
      teacher: outsideTeacher,
      subject: outsideSubject,
      departments: departments,
    );
    leaveStore = _FixtureLeaveStore(
      LeaveRequest(
        id: 'outside-leave',
        requesterName: 'Outside Student',
        leaveType: 'Sick',
        startDate: DateTime(2026, 12, 30),
        endDate: DateTime(2026, 12, 30),
        reason: 'Not feeling well',
        studentId: outsideStudent.id,
      ),
    );
    labInventoryStore = _FixtureLabInventoryStore(outsideLabItem);
    rbacStore = _ScopedRBACStore();
    syllabusStore = SyllabusStore();
    userStore = UserStore();
  });

  tearDown(() {
    PermissionService.instance.reset();
  });

  Widget app(Widget page) => MultiProvider(
    providers: [
      ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
      ChangeNotifierProvider<UserStore>.value(value: userStore),
      ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
      ChangeNotifierProvider<LabInventoryStore>.value(value: labInventoryStore),
      ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
      ChangeNotifierProvider<SyllabusStore>.value(value: syllabusStore),
    ],
    child: MaterialApp(home: page),
  );

  testWidgets('HOD cannot manage another department class', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: ClassesContent())));
    await tester.pumpAndSettle();

    expect(find.text('Outside Class — A'), findsOneWidget);
    expect(find.byTooltip('Delete class'), findsNothing);
  });

  testWidgets(
    'HOD cannot edit, promote, or delete another department student',
    (tester) async {
      await tester.pumpWidget(app(const Scaffold(body: StudentsContent())));
      await tester.pumpAndSettle();

      expect(find.text('Outside Student'), findsOneWidget);
      expect(find.byTooltip('Edit student'), findsNothing);
      expect(find.byTooltip('Promote / Change Year'), findsNothing);
      expect(find.byTooltip('Delete student'), findsNothing);
    },
  );

  testWidgets('HOD cannot edit or delete another department teacher', (
    tester,
  ) async {
    await tester.pumpWidget(app(const Scaffold(body: TeachersContent())));
    await tester.pumpAndSettle();

    expect(find.text('Outside Teacher'), findsOneWidget);
    expect(find.byTooltip('Edit teacher'), findsNothing);
    expect(find.byTooltip('Delete teacher'), findsNothing);
  });

  testWidgets('HOD cannot view another department syllabus', (tester) async {
    await tester.pumpWidget(app(SubjectsContent(schoolClass: outsideClass)));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Course Outline'), findsNothing);
  });

  testWidgets('HOD cannot approve another department leave request', (
    tester,
  ) async {
    await tester.pumpWidget(app(const Scaffold(body: LeaveContent())));
    await tester.pumpAndSettle();

    expect(find.text('Outside Student'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Reject'), findsNothing);
  });

  testWidgets('HOD cannot edit or delete another department lab item', (
    tester,
  ) async {
    await tester.pumpWidget(app(const Scaffold(body: LabInventoryContent())));
    await tester.pumpAndSettle();

    expect(find.text('Outside Lab Item'), findsOneWidget);
    expect(
      find.byKey(const Key('labInventoryEditoutside-lab-item')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('labInventoryDeleteoutside-lab-item')),
      findsNothing,
    );
  });
}
