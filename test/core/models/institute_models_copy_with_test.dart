import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/models/institute_models.dart';

void main() {
  test('Subject.copyWith clears nullable fields only when passed null', () {
    final subject = Subject(
      name: 'Math',
      code: 'MATH',
      teacherName: 'Teacher',
      classId: 'class-1',
      departmentId: 'department-1',
      academicSessionId: 'session-1',
      teacherId: 'teacher-1',
    );

    expect(subject.copyWith().teacherId, 'teacher-1');
    expect(subject.copyWith(teacherId: null).teacherId, isNull);
    expect(subject.copyWith(departmentId: null).departmentId, isNull);
    expect(subject.copyWith(academicSessionId: null).academicSessionId, isNull);
  });

  test('Teacher.copyWith clears nullable fields only when passed null', () {
    final teacher = Teacher(
      name: 'Teacher',
      subject: 'Math',
      classId: 'class-1',
      departmentId: 'department-1',
      employeeCode: 'FAC-1',
      userId: 'user-1',
    );

    expect(teacher.copyWith().classId, 'class-1');
    expect(teacher.copyWith().departmentId, 'department-1');
    final cleared = teacher.copyWith(
      departmentId: null,
      classId: null,
      employeeCode: null,
      userId: null,
    );
    expect(cleared.departmentId, isNull);
    expect(cleared.classId, isNull);
    expect(cleared.employeeCode, isNull);
    expect(cleared.userId, isNull);
  });

  test('Student.copyWith clears nullable fields only when passed null', () {
    final student = Student(
      name: 'Student',
      rollNumber: 'R-1',
      classId: 'class-1',
      userId: 'user-1',
      departmentId: 'department-1',
      academicSessionId: 'session-1',
      registrationNo: 'REG-1',
    );

    expect(student.copyWith().userId, 'user-1');
    final cleared = student.copyWith(
      userId: null,
      departmentId: null,
      academicSessionId: null,
      registrationNo: null,
    );
    expect(cleared.userId, isNull);
    expect(cleared.departmentId, isNull);
    expect(cleared.academicSessionId, isNull);
    expect(cleared.registrationNo, isNull);
  });
}
