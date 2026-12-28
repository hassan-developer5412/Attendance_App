import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/utils/student_id_card_pdf_service.dart';

StudentIdCardData _card({
  String rollNumber = 'CIT-001',
  String fatherName = '',
  Uint8List? photoBytes,
  bool includeQrCode = false,
}) {
  final student = Student(
    name: 'Student Example',
    rollNumber: rollNumber,
    classId: 'class-id',
    fatherName: fatherName,
  );
  return StudentIdCardData(
    student: student,
    departmentCode: 'CIT',
    technologyLabel: 'CIT',
    classLabel: 'CIT - 3rd Year',
    yearLabel: '3rd Year',
    academicYear: '2026-27',
    issueDate: DateTime(2026, 8, 1),
    validDate: DateTime(2027, 6, 30),
    photoBytes: photoBytes,
    includeQrCode: includeQrCode,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StudentIdCardPdfService', () {
    test('builds a valid single card PDF without optional content', () async {
      final bytes = await StudentIdCardPdfService.buildSingleCardPdf(_card());

      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('builds a single card PDF with photo, father name, and QR', () async {
      final bytes = await StudentIdCardPdfService.buildSingleCardPdf(
        _card(
          fatherName: 'Father Example',
          photoBytes: Uint8List.fromList(
            img.encodePng(img.Image(width: 8, height: 10)),
          ),
          includeQrCode: true,
        ),
      );

      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    for (final count in <int>[1, 5, 11]) {
      test('builds batch A4 sheets for $count students', () async {
        final cards = List<StudentIdCardData>.generate(
          count,
          (index) => _card(rollNumber: 'CIT-${index + 1}'),
        );

        final bytes = await StudentIdCardPdfService.buildBatchA4Pdf(cards);

        expect(bytes, isNotEmpty);
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      });
    }
  });
}
