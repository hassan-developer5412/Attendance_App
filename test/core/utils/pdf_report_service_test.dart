import 'dart:convert';

import 'package:attendance_app/core/utils/pdf_report_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sanitizes Unicode punctuation for built-in PDF fonts', () {
    expect(
      sanitizePdfText(
        'A\u2014B\u2013C\u2022D\u00B7E\u2018F\u2019G\u201CH\u201DI\u2026J\u00A0K\u2603',
      ),
      "A-B-C|D|E'F'G\"H\"I...J K",
    );
  });

  group('PdfReportService', () {
    test(
      'generates valid attendance summary PDF bytes with defaulters',
      () async {
        final bytes = await PdfReportService.generateAttendanceSummaryPdfBytes(
          summaryRows: [
            {
              'roll_number': 'LT-001',
              'name': 'Ali Raza',
              'className': 'DAE Leather Year 1',
              'departmentCode': 'LT',
              'current_year': '1st Year',
              'totalSessions': 20,
              'attendedSessions': 18,
              'attendanceRate': 90.0,
            },
            {
              'roll_number': 'LT-002',
              'name': 'Bilal Ahmed',
              'className': 'DAE Leather Year 1',
              'departmentCode': 'LT',
              'current_year': '1st Year',
              'totalSessions': 20,
              'attendedSessions': 10,
              'attendanceRate': 50.0,
            },
          ],
          subtitle: 'Unit test report',
          generatedAt: DateTime(2026, 12, 28, 10, 30),
        );

        expect(bytes, isNotEmpty);
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
      },
    );

    test('generates valid multi-page generic table PDF bytes', () async {
      final rows = List.generate(
        80,
        (i) => [
          'LT-${(i + 1).toString().padLeft(3, '0')}',
          'Student ${i + 1}',
          'DAE Year 1',
          i % 4 == 0 ? 'Defaulter (<75%)' : 'OK',
        ],
      );

      final bytes = await PdfReportService.generateTablePdfBytes(
        reportTitle: 'Multi-page Test Report',
        subtitle: 'All Departments',
        kpis: const [
          PdfKpiItem(label: 'Total Records', value: '80'),
          PdfKpiItem(label: 'Defaulters (<75%)', value: '20'),
        ],
        headers: const ['Roll No', 'Student', 'Class', 'Status'],
        rows: rows,
        generatedAt: DateTime(2026, 12, 28, 10, 30),
      );

      expect(bytes, isNotEmpty);
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('handles empty row list without throwing', () async {
      final bytes = await PdfReportService.generateTablePdfBytes(
        reportTitle: 'Empty Report',
        headers: const ['Col A', 'Col B'],
        rows: const [],
        generatedAt: DateTime(2026, 12, 28, 10, 30),
      );

      expect(bytes, isNotEmpty);
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });
  });
}
