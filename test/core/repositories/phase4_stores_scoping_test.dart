import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/lab_inventory_repository.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/lab_inventory_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';

class _RecordingLeaveRepository extends LeaveRepository {
  _RecordingLeaveRepository(DatabaseHelper dbHelper) : super(dbHelper: dbHelper);

  String? lastUpdateDepartmentId;
  bool updateCalled = false;

  @override
  Future<void> updateStatus(
    String id,
    LeaveStatus newStatus, {
    String? remarks,
    String? requestingUserId,
    String? departmentId,
  }) async {
    updateCalled = true;
    lastUpdateDepartmentId = departmentId;
    await super.updateStatus(
      id,
      newStatus,
      remarks: remarks,
      requestingUserId: requestingUserId,
      departmentId: departmentId,
    );
  }
}

void main() {
  late Database db;
  late DatabaseHelper dbHelper;

  const instId = AppConstants.defaultInstituteId;
  const deptA = 'dept_a';
  const deptB = 'dept_b';
  const classA = 'class_a';
  const classB = 'class_b';
  const stuA = 'stu_a';
  const stuAFallback = 'stu_a_fallback';
  const stuB = 'stu_b';
  const stuBFallback = 'stu_b_fallback';
  const userAdmin = 'u_admin';
  const userHodA = 'u_hod_a';
  const userHodNone = 'u_hod_none';
  const userTeacherLinked = 'u_teacher_linked';
  const userTeacherUnlinked = 'u_teacher_unlinked';
  const userStuA = 'u_stu_a';
  const userStuB = 'u_stu_b';
  const userParent = 'u_parent';

  final now = DateTime.now().toUtc().toIso8601String();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final onlineConnectivity = ConnectivityService.forTesting(
      checkConnectivity: () async => <ConnectivityResult>[
        ConnectivityResult.wifi,
      ],
      onConnectivityChanged: const Stream<List<ConnectivityResult>>.empty(),
      reachabilityProbe: () async => true,
      debounceDuration: Duration.zero,
    );
    await onlineConnectivity.start();
    SyncService.instance.setConnectivityServiceForTesting(
      onlineConnectivity,
      bypassEnabledCheck: true,
    );
    addTearDown(() {
      onlineConnectivity.dispose();
      SyncService.instance.setConnectivityServiceForTesting(
        ConnectivityService.instance,
        bypassEnabledCheck: false,
      );
    });

    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);

    for (final d in [
      (deptA, 'CS', 'Computer Science'),
      (deptB, 'EE', 'Electrical Engineering'),
    ]) {
      await db.insert('departments', {
        'id': d.$1,
        'code': d.$2,
        'name': d.$3,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    for (final c in [(classA, 'CS-1', deptA), (classB, 'EE-1', deptB)]) {
      await db.insert('classes', {
        'id': c.$1,
        'name': c.$2,
        'section': 'A',
        'room': '101',
        'department_id': c.$3,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    for (final u in [
      (userAdmin, 'admin', 'Admin User', 'admin'),
      (userHodA, 'hoda', 'HOD CS', 'hod'),
      (userHodNone, 'hodnone', 'HOD None', 'hod'),
      (userTeacherLinked, 'tlinked', 'Prof Linked', 'teacher'),
      (userTeacherUnlinked, 'tunlinked', 'Prof Unlinked', 'teacher'),
      (userStuA, 'stua', 'Ali CS', 'student'),
      (userStuB, 'stub', 'Sara EE', 'student'),
      (userParent, 'parent1', 'Parent One', 'parent'),
    ]) {
      await db.insert('users', {
        'id': u.$1,
        'username': u.$2,
        'password_hash': 'hash',
        'display_name': u.$3,
        'email': '${u.$2}@gilt.edu',
        'role': u.$4,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    await db.insert('teachers', {
      'id': 't_linked',
      'user_id': userTeacherLinked,
      'name': 'Prof Linked',
      'subject': 'Algorithms',
      'department_id': deptA,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('teachers', {
      'id': 't_b',
      'user_id': null,
      'name': 'Prof Electrical',
      'subject': 'Circuits',
      'department_id': deptB,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    await db.insert('students', {
      'id': stuA,
      'user_id': userStuA,
      'name': 'Ali CS',
      'roll_number': 'CS-01',
      'class_id': classA,
      'department_id': deptA,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('students', {
      'id': stuAFallback,
      'user_id': null,
      'name': 'Amina CS',
      'roll_number': 'CS-02',
      'class_id': classA,
      'department_id': null, // resolved via classA.department_id
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('students', {
      'id': stuB,
      'user_id': userStuB,
      'name': 'Sara EE',
      'roll_number': 'EE-01',
      'class_id': classB,
      'department_id': deptB,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('students', {
      'id': stuBFallback,
      'user_id': null,
      'name': 'Bilal EE',
      'roll_number': 'EE-02',
      'class_id': classB,
      'department_id': null, // resolved via classB.department_id
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    await db.insert('subjects', {
      'id': 'sub_a',
      'name': 'Algorithms',
      'code': 'CS-101',
      'teacher_name': 'Prof Linked',
      'teacher_id': 't_linked',
      'class_id': classA,
      'department_id': deptA,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('subjects', {
      'id': 'sub_b',
      'name': 'Circuits',
      'code': 'EE-101',
      'teacher_name': 'Prof Electrical',
      'teacher_id': 't_b',
      'class_id': classB,
      'department_id': deptB,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    await db.insert('lab_inventory', {
      'id': 'lab_a1',
      'item_name': 'Router',
      'department_id': deptA,
      'category': InventoryCategory.hardwareEquipment.code,
      'current_stock': 5,
      'unit': 'pcs',
      'reorder_level': 2,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('lab_inventory', {
      'id': 'lab_b1',
      'item_name': 'Oscilloscope',
      'department_id': deptB,
      'category': InventoryCategory.hardwareEquipment.code,
      'current_stock': 3,
      'unit': 'pcs',
      'reorder_level': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('lab_inventory', {
      'id': 'lab_b2',
      'item_name': 'Multimeter',
      'department_id': deptB,
      'category': InventoryCategory.hardwareEquipment.code,
      'current_stock': 10,
      'unit': 'pcs',
      'reorder_level': 3,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    PermissionService.instance
      ..reset()
      ..loadRoles([
        Role(id: 'r_admin', name: 'Admin', code: 'admin', isInstituteWide: true),
        Role(id: 'r_hod', name: 'HOD', code: 'hod', isInstituteWide: false),
        Role(id: 'r_teacher', name: 'Teacher', code: 'teacher', isInstituteWide: false),
        Role(id: 'r_student', name: 'Student', code: 'student', isInstituteWide: false),
      ])
      ..loadRolePermissions({
        'r_admin': [
          PermissionCodes.leaveView,
          PermissionCodes.leaveApprove,
          PermissionCodes.noticeManage,
          PermissionCodes.noticeView,
          PermissionCodes.studentEdit,
        ],
        'r_hod': [
          PermissionCodes.leaveView,
          PermissionCodes.leaveApprove,
          PermissionCodes.noticeManage,
          PermissionCodes.noticeView,
          PermissionCodes.studentEdit,
        ],
        'r_teacher': [
          PermissionCodes.leaveView,
          PermissionCodes.noticeView,
        ],
        'r_student': [
          PermissionCodes.leaveView,
          PermissionCodes.noticeView,
        ],
      })
      ..assignRoleToUser(userAdmin, 'r_admin')
      ..assignRoleToUser(userHodA, 'r_hod')
      ..setUserDepartments(userHodA, {deptA})
      ..assignRoleToUser(userHodNone, 'r_hod')
      ..assignRoleToUser(userTeacherLinked, 'r_teacher')
      ..setUserDepartments(userTeacherLinked, {deptA})
      ..assignRoleToUser(userTeacherUnlinked, 'r_teacher')
      ..assignRoleToUser(userStuA, 'r_student')
      ..assignRoleToUser(userStuB, 'r_student');
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('Phase 4: Scoped counts in InstituteStore & LabInventoryStore', () {
    test('count getters match scoped lists for HOD, unallocated HOD, and Admin',
        () async {
      final instituteStore = InstituteStore(
        classRepository: ClassRepository(dbHelper: dbHelper),
        facultyRepository: FacultyRepository(dbHelper: dbHelper),
        studentRepository: StudentRepository(dbHelper: dbHelper),
        parentLinkRepository: ParentLinkRepository(dbHelper: dbHelper),
        subjectRepository: SubjectRepository(dbHelper: dbHelper),
        departmentRepository: DepartmentRepository(dbHelper: dbHelper),
        databaseHelper: dbHelper,
      );
      final labStore = LabInventoryStore(
        repository: LabInventoryRepository(dbHelper: dbHelper),
      );

      await instituteStore.init();
      await labStore.init();

      // HOD of Dept A sees only Dept A counts
      PermissionService.instance.currentUserId = userHodA;
      expect(instituteStore.departmentCount, instituteStore.departments.length);
      expect(instituteStore.departmentCount, 1);
      expect(instituteStore.activeDepartmentCount, 1);
      expect(instituteStore.teacherCount, instituteStore.teachers.length);
      expect(instituteStore.teacherCount, 1);
      expect(instituteStore.activeTeacherCount, 1);
      expect(instituteStore.studentCount, instituteStore.students.length);
      expect(instituteStore.studentCount, 1);
      expect(instituteStore.activeStudentCount, 1);
      expect(instituteStore.classCount, instituteStore.classes.length);
      expect(instituteStore.classCount, 1);
      expect(instituteStore.subjectCount, instituteStore.subjects.length);
      expect(instituteStore.subjectCount, 1);
      expect(labStore.itemCount, labStore.items.length);
      expect(labStore.itemCount, 1);

      // HOD with 0 assigned departments sees 0 across all counts
      PermissionService.instance.currentUserId = userHodNone;
      expect(instituteStore.departmentCount, 0);
      expect(instituteStore.activeDepartmentCount, 0);
      expect(instituteStore.teacherCount, 0);
      expect(instituteStore.activeTeacherCount, 0);
      expect(instituteStore.studentCount, 0);
      expect(instituteStore.activeStudentCount, 0);
      expect(instituteStore.classCount, 0);
      expect(instituteStore.subjectCount, 0);
      expect(labStore.itemCount, 0);

      // Admin (institute-wide) sees all counts (4 seeded canonical depts + 2 test depts)
      PermissionService.instance.currentUserId = userAdmin;
      expect(instituteStore.departmentCount, instituteStore.departments.length);
      expect(instituteStore.departmentCount, 6);
      expect(instituteStore.teacherCount, 2);
      expect(instituteStore.studentCount, 4);
      expect(instituteStore.classCount, 2);
      expect(instituteStore.subjectCount, 2);
      expect(labStore.itemCount, 3);
    });
  });

  group('Phase 4: LeaveStore & LeaveRepository scoping and ownership', () {
    late _RecordingLeaveRepository leaveRepo;
    late LeaveStore leaveStore;

    setUp(() async {
      leaveRepo = _RecordingLeaveRepository(dbHelper);
      leaveStore = LeaveStore(repository: leaveRepo);

      final start = DateTime.utc(2026, 12, 30);
      final end = DateTime.utc(2026, 12, 31);
      Future<void> seedLeave(
        String id, {
        required String requesterName,
        String? studentId,
        LeaveStatus status = LeaveStatus.pending,
      }) {
        return db.insert('leave_requests', {
          'id': id,
          'requester_name': requesterName,
          'leave_type': 'Casual',
          'start_date': start.toIso8601String(),
          'end_date': end.toIso8601String(),
          'reason': 'Reason $id',
          'status': status.value,
          'student_id': studentId,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'institute_id': instId,
        });
      }

      await seedLeave('lv_stu_a', requesterName: 'Ali CS', studentId: stuA);
      await seedLeave('lv_stu_b', requesterName: 'Sara EE', studentId: stuB);
      await seedLeave(
        'lv_teacher_linked',
        requesterName: 'Prof Linked',
        studentId: null,
      );
      await seedLeave(
        'lv_teacher_unlinked',
        requesterName: 'Prof Unlinked',
        studentId: null,
      );
      await seedLeave(
        'lv_hod_own',
        requesterName: 'HOD CS',
        studentId: userHodA,
        status: LeaveStatus.approved,
      );
      await seedLeave(
        'lv_staff_b',
        requesterName: 'Prof Electrical',
        studentId: null,
        status: LeaveStatus.rejected,
      );
    });

    test('Admin sees all, HOD sees own + assigned department only, teachers see own only (linked and unlinked)',
        () async {
      // Institute-wide Admin sees all 6
      PermissionService.instance.currentUserId = userAdmin;
      await leaveStore.loadAll();
      expect(leaveStore.requests.length, 6);

      // HOD of Dept A sees: lv_stu_a, lv_teacher_linked, lv_hod_own (NOT lv_stu_b, lv_staff_b, lv_teacher_unlinked)
      PermissionService.instance.currentUserId = userHodA;
      await leaveStore.loadAll();
      expect(
        leaveStore.requests.map((r) => r.id).toSet(),
        equals({'lv_stu_a', 'lv_teacher_linked', 'lv_hod_own'}),
      );
      expect(leaveStore.pendingCount, 2);
      expect(leaveStore.approvedCount, 1);
      expect(leaveStore.rejectedCount, 0);

      // Linked teacher sees ONLY their own submitted leave
      PermissionService.instance.currentUserId = userTeacherLinked;
      await leaveStore.loadAll();
      expect(
        leaveStore.requests.map((r) => r.id).toSet(),
        equals({'lv_teacher_linked'}),
      );

      // Unlinked teacher (0 departments, no teachers row) STILL sees their own leave
      PermissionService.instance.currentUserId = userTeacherUnlinked;
      await leaveStore.loadAll();
      expect(
        leaveStore.requests.map((r) => r.id).toSet(),
        equals({'lv_teacher_unlinked'}),
      );

      // HOD with 0 departments sees none of the other departments' requests
      PermissionService.instance.currentUserId = userHodNone;
      await leaveStore.loadAll();
      expect(leaveStore.requests, isEmpty);
    });

    test('LeaveRepository._isOwner resolves via students.user_id and blocks cross-student access & self-approval',
        () async {
      // Linked student (student_id = stuA, students.user_id = userStuA)
      // Remove leave.view temporarily to verify pure ownership access
      PermissionService.instance.revokePermissionFromRole(
        'r_student',
        PermissionCodes.leaveView,
      );
      PermissionService.instance.currentUserId = userStuA;

      final own = await leaveRepo.getById('lv_stu_a');
      expect(own, isNotNull);
      expect(own!.id, 'lv_stu_a');

      final ownList = await leaveRepo.getAll(studentId: stuA);
      expect(ownList.map((r) => r.id), ['lv_stu_a']);

      // Cannot read or delete another student's leave
      await expectLater(
        () => leaveRepo.getById('lv_stu_b'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => leaveRepo.getAll(studentId: stuB),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => leaveRepo.softDelete('lv_stu_b'),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Cannot submit impersonating stuB, CAN submit for own stuA
      await expectLater(
        () => leaveRepo.insert(LeaveRequest(
          id: 'lv_spoof_b',
          requesterName: 'Sara EE',
          leaveType: 'Sick',
          startDate: DateTime.utc(2026, 12, 30),
          endDate: DateTime.utc(2026, 12, 30),
          reason: 'Spoof',
          studentId: stuB,
        )),
        throwsA(isA<PermissionDeniedException>()),
      );
      final inserted = await leaveRepo.insert(LeaveRequest(
        id: 'lv_own_new',
        requesterName: 'Ali CS',
        leaveType: 'Sick',
        startDate: DateTime.utc(2026, 12, 30),
        endDate: DateTime.utc(2026, 12, 30),
        reason: 'Fever',
        studentId: stuA,
      ));
      expect(inserted.id, 'lv_own_new');

      // Can delete own leave request
      await leaveRepo.softDelete('lv_own_new');
      expect(await leaveRepo.getById('lv_own_new'), isNull);

      // Self-approval blocked even if student were granted leave.approve
      PermissionService.instance.grantPermissionToRole(
        'r_student',
        PermissionCodes.leaveApprove,
      );
      await expectLater(
        () => leaveRepo.updateStatus('lv_stu_a', LeaveStatus.approved),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('LeaveStore.updateStatus forwards departmentId and HOD cannot approve cross-department leaves',
        () async {
      PermissionService.instance.currentUserId = userHodA;
      await leaveStore.loadAll();

      // Approving Dept A leave forwards deptA and succeeds
      await leaveStore.updateStatus('lv_stu_a', LeaveStatus.approved);
      expect(leaveRepo.updateCalled, isTrue);
      expect(leaveRepo.lastUpdateDepartmentId, deptA);

      // Approving Dept B leave is rejected even if caller passes no departmentId or deptA
      await expectLater(
        () => leaveRepo.updateStatus('lv_stu_b', LeaveStatus.approved),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => leaveRepo.updateStatus(
          'lv_stu_b',
          LeaveStatus.approved,
          departmentId: deptA,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
    });
  });

  group('Phase 4: NoticeRepository & NoticeStore department scoping', () {
    late NoticeRepository noticeRepo;
    late NoticeStore noticeStore;

    setUp(() async {
      noticeRepo = NoticeRepository(dbHelper: dbHelper);
      noticeStore = NoticeStore(repository: noticeRepo);

      // Seed as Admin
      PermissionService.instance.currentUserId = userAdmin;
      await noticeRepo.insert(Notice(
        id: 'n_global',
        instituteId: instId,
        title: 'Global Holiday',
        body: 'Closed tomorrow',
        publishedBy: userAdmin,
        isPinned: true,
      ));
      await noticeRepo.insert(Notice(
        id: 'n_dept_a',
        instituteId: instId,
        title: 'CS Lab Maintenance',
        body: 'Lab A closed',
        departmentId: deptA,
        publishedBy: userAdmin,
      ));
      await noticeRepo.insert(Notice(
        id: 'n_dept_b',
        instituteId: instId,
        title: 'EE Exam Schedule',
        body: 'Circuits Friday',
        departmentId: deptB,
        publishedBy: userAdmin,
        isPinned: true,
      ));
      await noticeStore.init();
    });

    test('NoticeStore hides unrelated department notices from HOD', () {
      // Admin sees all 3
      PermissionService.instance.currentUserId = userAdmin;
      expect(noticeStore.notices.map((n) => n.id).toSet(),
          {'n_global', 'n_dept_a', 'n_dept_b'});
      expect(noticeStore.pinnedNotices.map((n) => n.id).toSet(),
          {'n_global', 'n_dept_b'});

      // HOD of Dept A sees global + Dept A ONLY
      PermissionService.instance.currentUserId = userHodA;
      expect(noticeStore.notices.map((n) => n.id).toSet(),
          {'n_global', 'n_dept_a'});
      expect(noticeStore.pinnedNotices.map((n) => n.id).toSet(), {'n_global'});
      expect(
        noticeStore.noticesForUser(departmentId: deptB),
        hasLength(1), // Only global notice; Dept B notice still hidden!
      );
      expect(
        noticeStore.noticesForUser(departmentId: deptB).single.id,
        'n_global',
      );

      // HOD with 0 departments sees ONLY global notice
      PermissionService.instance.currentUserId = userHodNone;
      expect(noticeStore.notices.map((n) => n.id).toSet(), {'n_global'});
    });

    test('NoticeRepository rejects cross-department insert, update, and softDelete for HOD',
        () async {
      PermissionService.instance.currentUserId = userHodA;

      // Allowed in Dept A
      final own = await noticeRepo.insert(Notice(
        id: 'n_hod_a_ok',
        instituteId: instId,
        title: 'CS Seminar',
        body: 'Room 101',
        departmentId: deptA,
        publishedBy: userHodA,
      ));
      await noticeRepo.update(own.copyWith(title: 'CS Seminar Updated'));
      await noticeRepo.softDelete(own.id);

      // Blocked insert in Dept B
      await expectLater(
        () => noticeRepo.insert(Notice(
          id: 'n_hod_a_bad',
          instituteId: instId,
          title: 'Hijacked EE Notice',
          body: 'Nope',
          departmentId: deptB,
          publishedBy: userHodA,
        )),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Blocked update on existing Dept B notice (even if trying to re-tag to Dept A)
      final deptBNotice = (await noticeRepo.getById('n_dept_b'))!;
      await expectLater(
        () => noticeRepo.update(deptBNotice.copyWith(departmentId: deptA)),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Blocked moving Dept A notice into Dept B
      final deptANotice = (await noticeRepo.getById('n_dept_a'))!;
      await expectLater(
        () => noticeRepo.update(deptANotice.copyWith(departmentId: deptB)),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Blocked softDelete on Dept B notice
      await expectLater(
        () => noticeRepo.softDelete('n_dept_b'),
        throwsA(isA<PermissionDeniedException>()),
      );
    });
  });

  group('Phase 4: ParentLinkRepository department scoping', () {
    late ParentLinkRepository parentLinkRepo;

    setUp(() {
      parentLinkRepo = ParentLinkRepository(dbHelper: dbHelper);
    });

    test('HOD can manage parent links in own department (direct or via class) and is rejected cross-department',
        () async {
      PermissionService.instance.currentUserId = userHodA;

      // Allowed for Dept A student (direct department_id)
      await parentLinkRepo.upsertLink(
        userId: userParent,
        studentId: stuA,
        instituteId: instId,
      );
      // Allowed for Dept A student (resolved via class.department_id fallback)
      await parentLinkRepo.upsertLink(
        userId: userParent,
        studentId: stuAFallback,
        instituteId: instId,
      );
      await parentLinkRepo.softDeleteLink(
        userId: userParent,
        studentId: stuAFallback,
      );

      // Blocked for Dept B student (direct department_id)
      await expectLater(
        () => parentLinkRepo.upsertLink(
          userId: userParent,
          studentId: stuB,
          instituteId: instId,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      // Blocked for Dept B student (resolved via class.department_id fallback)
      await expectLater(
        () => parentLinkRepo.upsertLink(
          userId: userParent,
          studentId: stuBFallback,
          instituteId: instId,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Seed a Dept B link as Admin, then verify HOD A cannot softDelete it
      PermissionService.instance.currentUserId = userAdmin;
      await parentLinkRepo.upsertLink(
        userId: userParent,
        studentId: stuB,
        instituteId: instId,
      );

      PermissionService.instance.currentUserId = userHodA;
      await expectLater(
        () => parentLinkRepo.softDeleteLink(
          userId: userParent,
          studentId: stuB,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // replaceLinksForParent attempting to remove Dept B link or add Dept B link fails atomically
      await expectLater(
        () => parentLinkRepo.replaceLinksForParent(
          userId: userParent,
          desired: const [
            (studentId: stuAFallback, relationship: 'Mother'),
            (studentId: stuBFallback, relationship: 'Guardian'),
          ],
          instituteId: instId,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      // Verify stuAFallback was NOT mutated before the exception
      final currentIds = await parentLinkRepo.studentIdsForParent(userParent);
      expect(currentIds.toSet(), equals({stuA, stuB}));
    });
  });
}
