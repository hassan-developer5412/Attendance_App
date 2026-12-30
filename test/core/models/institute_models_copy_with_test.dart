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
      studentPhone: null,
      studentWhatsapp: null,
      parentPhone: null,
      parentWhatsapp: null,
    );
    expect(cleared.userId, isNull);
    expect(cleared.departmentId, isNull);
    expect(cleared.academicSessionId, isNull);
    expect(cleared.registrationNo, isNull);
    expect(cleared.studentPhone, isNull);
    expect(cleared.studentWhatsapp, isNull);
    expect(cleared.parentPhone, isNull);
    expect(cleared.parentWhatsapp, isNull);
  });

  test('Student contact fields round-trip through SQLite map keys', () {
    final student = Student(
      id: 'student-1',
      name: 'Ali Khan',
      rollNumber: 'R-1',
      classId: 'class-1',
      studentPhone: '0300-1234567',
      studentWhatsapp: '+92 300 1234567',
      parentPhone: null,
      parentWhatsapp: '0092 301 7654321',
    );

    final row = student.toMap();
    final restored = Student.fromMap(row);

    expect(row['student_phone'], '0300-1234567');
    expect(row['student_whatsapp'], '+92 300 1234567');
    expect(row['parent_phone'], isNull);
    expect(row['parent_whatsapp'], '0092 301 7654321');
    expect(restored.studentPhone, student.studentPhone);
    expect(restored.studentWhatsapp, student.studentWhatsapp);
    expect(restored.parentPhone, student.parentPhone);
    expect(restored.parentWhatsapp, student.parentWhatsapp);
  });
}
