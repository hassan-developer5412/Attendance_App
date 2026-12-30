import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/constants/app_constants.dart';

void main() {
  test('User round-trips nullable phone and WhatsApp values', () {
    final user = User(
      id: 'user-contact-1',
      username: 'sana',
      displayName: 'Sana',
      email: 'sana@example.test',
      role: UserRole.teacher,
      phone: '03001234567',
      whatsapp: '+923001234567',
    );

    final restored = User.fromMap(user.toMap());
    expect(restored.phone, user.phone);
    expect(restored.whatsapp, user.whatsapp);
    expect(restored.copyWith(phone: null).phone, isNull);
    expect(
      User.fromMap(user.copyWith(phone: null, whatsapp: null).toMap()).phone,
      isNull,
    );
  });

  test('Student round-trips all four nullable contacts', () {
    final student = Student(
      id: 'student-contact-1',
      name: 'Ali',
      rollNumber: 'R-1',
      classId: 'class-1',
      studentPhone: '03001234567',
      studentWhatsapp: '923001234567',
      parentPhone: '03007654321',
      parentWhatsapp: '923007654321',
    );

    final restored = Student.fromMap(student.toMap());
    expect(restored.studentPhone, student.studentPhone);
    expect(restored.studentWhatsapp, student.studentWhatsapp);
    expect(restored.parentPhone, student.parentPhone);
    expect(restored.parentWhatsapp, student.parentWhatsapp);
  });

  test('Teacher round-trips nullable phone and WhatsApp values', () {
    final teacher = Teacher(
      id: 'teacher-contact-1',
      name: 'Ms. Khan',
      subject: 'Math',
      phone: '03001234567',
      whatsapp: '923001234567',
    );

    final restored = Teacher.fromMap(teacher.toMap());
    expect(restored.phone, teacher.phone);
    expect(restored.whatsapp, teacher.whatsapp);
    expect(restored.copyWith(whatsapp: null).whatsapp, isNull);
  });
}
