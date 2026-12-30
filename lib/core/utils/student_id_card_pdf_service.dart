import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/utils/pdf_report_service.dart';

class StudentIdCardData {
  const StudentIdCardData({
    required this.student,
    required this.departmentCode,
    required this.technologyLabel,
    required this.classLabel,
    required this.yearLabel,
    required this.academicYear,
    required this.issueDate,
    required this.validDate,
    this.photoBytes,
    this.signatureBytes,
    this.includeQrCode = false,
  });

  final Student student;
  final String departmentCode;
  final String technologyLabel;
  final String classLabel;
  final String yearLabel;
  final String academicYear;
  final DateTime issueDate;
  final DateTime validDate;
  final Uint8List? photoBytes;
  final Uint8List? signatureBytes;
  final bool includeQrCode;
}

/// Builds print-ready single CR80 cards and mirrored A4 duplex sheets.
class StudentIdCardPdfService {
  StudentIdCardPdfService._();

  static const String giltLogoAsset = 'assets/images/GILT_Original.png';
  static const String giltBackLogoAsset = 'assets/images/GILT_Original.png';
  static const String tevtaLogoAsset = 'assets/images/TEVTA_Logo.png';
  static const String signatureAsset = 'assets/images/director_signature.png';

  static const String returnNote =
      'This card is not transferable. This card is property of GILT. '
      'If found, please return to the address below.';
  static const String contactAddress = 'G. T. Road, Gujranwala';
  static const String contactPhone = 'Ph: 055-9230056';
  static const String contactEmail = 'Email: iltgrw@gmail.com';

  static final PdfPageFormat cardFormat = PdfPageFormat(
    85.6 * PdfPageFormat.mm,
    53.98 * PdfPageFormat.mm,
  );
  static const int _cardsPerPage = 6;

  static Future<Uint8List> buildSingleCardPdf(StudentIdCardData data) async {
    final giltLogo = await _loadAsset(giltLogoAsset);
    final giltBackLogo = await _loadAsset(giltBackLogoAsset);
    final tevtaLogo = await _loadAsset(
      tevtaLogoAsset,
      fallbackAsset: 'assets/images/tevta_logo_light.png',
    );
    final signature = data.signatureBytes == null
        ? await _loadAsset(signatureAsset)
        : pw.MemoryImage(data.signatureBytes!);
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: cardFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => _front(data, giltLogo, tevtaLogo, signature),
      ),
    );
    document.addPage(
      pw.Page(
        pageFormat: cardFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => _back(data, giltBackLogo),
      ),
    );
    return document.save();
  }

  static Future<Uint8List> buildBatchA4Pdf(
    List<StudentIdCardData> students,
  ) async {
    if (students.isEmpty) {
      throw ArgumentError.value(students, 'students', 'Must not be empty.');
    }

    final giltLogo = await _loadAsset(giltLogoAsset);
    final giltBackLogo = await _loadAsset(giltBackLogoAsset);
    final tevtaLogo = await _loadAsset(
      tevtaLogoAsset,
      fallbackAsset: 'assets/images/tevta_logo_light.png',
    );
    final signature = await _loadAsset(signatureAsset);
    final document = pw.Document();
    final pageCount = (students.length + _cardsPerPage - 1) ~/ _cardsPerPage;

    for (var pageIndex = 0; pageIndex < pageCount; pageIndex++) {
      final start = pageIndex * _cardsPerPage;
      final end = (start + _cardsPerPage).clamp(0, students.length);
      final pageStudents = students.sublist(start, end);

      document.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 24),
          build: (_) => _sheet(
            pageStudents,
            isBack: false,
            giltLogo: giltLogo,
            giltBackLogo: giltBackLogo,
            tevtaLogo: tevtaLogo,
            signature: signature,
          ),
        ),
      );
    }

    for (var pageIndex = 0; pageIndex < pageCount; pageIndex++) {
      final start = pageIndex * _cardsPerPage;
      final end = (start + _cardsPerPage).clamp(0, students.length);
      final pageStudents = students.sublist(start, end);

      document.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 24),
          build: (_) => _sheet(
            pageStudents,
            isBack: true,
            giltLogo: giltLogo,
            giltBackLogo: giltBackLogo,
            tevtaLogo: tevtaLogo,
            signature: signature,
          ),
        ),
      );
    }
    return document.save();
  }

  static Future<void> printPdf(Uint8List bytes, {required String fileName}) {
    return Printing.layoutPdf(name: fileName, onLayout: (_) async => bytes);
  }

  static Future<void> sharePdf(Uint8List bytes, {required String fileName}) {
    return Printing.sharePdf(bytes: bytes, filename: fileName);
  }

  static Future<pw.MemoryImage?> _loadAsset(
    String assetPath, {
    String? fallbackAsset,
  }) async {
    try {
      final data = await rootBundle.load(assetPath);
      return pw.MemoryImage(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (_) {
      if (fallbackAsset == null) return null;
      try {
        final data = await rootBundle.load(fallbackAsset);
        return pw.MemoryImage(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } catch (_) {
        return null;
      }
    }
  }

  static pw.Widget _front(
    StudentIdCardData data,
    pw.MemoryImage? giltLogo,
    pw.MemoryImage? tevtaLogo,
    pw.MemoryImage? signature,
  ) {
    final photo = data.photoBytes == null
        ? null
        : pw.MemoryImage(data.photoBytes!);
    final fatherName = data.student.fatherName.trim();
    final green = PdfColor.fromHex('#1B6B3A');
    final navy = PdfColor.fromHex('#0F2942');

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#F7FAF8'),
        border: pw.Border.all(color: PdfColor.fromHex('#D1D5DB'), width: 0.6),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        children: [
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(7, 5, 7, 3),
              child: pw.Column(
                children: [
                  pw.SizedBox(
                    height: 31,
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        _logo(giltLogo, width: 50, height: 50),
                        pw.SizedBox(width: 3),
                        pw.Expanded(
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            children: [
                              pw.Container(
                                width: double.infinity,
                                padding: const pw.EdgeInsets.symmetric(
                                  vertical: 2.5,
                                ),
                                decoration: pw.BoxDecoration(
                                  color: green,
                                  borderRadius: pw.BorderRadius.circular(4),
                                ),
                                child: pw.Text(
                                  sanitizePdfText('GOVERNMENT OF THE PUNJAB'),
                                  textAlign: pw.TextAlign.center,
                                  style: pw.TextStyle(
                                    color: PdfColors.white,
                                    fontSize: 6.4,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ),
                              pw.SizedBox(height: 1.5),
                              pw.Text(
                                sanitizePdfText(
                                  'TECHNICAL EDUCATION & VOCATIONAL TRAINING AUTHORITY',
                                ),
                                textAlign: pw.TextAlign.center,
                                maxLines: 1,
                                style: pw.TextStyle(
                                  fontSize: 4.2,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColor.fromHex('#374151'),
                                ),
                              ),
                              pw.Text(
                                sanitizePdfText(
                                  'GOVT. INSTITUTE OF LEATHER TECHNOLOGY',
                                ),
                                textAlign: pw.TextAlign.center,
                                maxLines: 1,
                                style: pw.TextStyle(
                                  fontSize: 5.4,
                                  fontWeight: pw.FontWeight.bold,
                                  color: navy,
                                ),
                              ),
                              pw.Text(
                                sanitizePdfText('G.T. ROAD, GUJRANWALA.'),
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(
                                  fontSize: 4.3,
                                  color: PdfColor.fromHex('#374151'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        pw.SizedBox(width: 3),
                        _logo(tevtaLogo, width: 30, height: 28),
                      ],
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Container(
                    height: 12,
                    width: double.infinity,
                    alignment: pw.Alignment.center,
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromHex('#9E2A2B'),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Text(
                      sanitizePdfText('STUDENT I.D CARD'),
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 7,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.SizedBox(
                    height: 8,
                    child: pw.Center(
                      child: pw.Text(
                        sanitizePdfText('Academic Year: ${data.academicYear}'),
                        style: pw.TextStyle(
                          color: navy,
                          fontSize: 5.8,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Expanded(
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        pw.Expanded(
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.end,
                            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                            children: [
                              _detailRow(
                                'Technology:',
                                data.technologyLabel.isNotEmpty
                                    ? data.technologyLabel
                                    : data.departmentCode,
                                green,
                              ),
                              _detailRow('Class:', data.classLabel, green),
                              _detailRow(
                                'Roll No.:',
                                data.student.rollNumber,
                                green,
                              ),
                              pw.SizedBox(height: 3.5),
                              pw.Container(
                                height: 0.5,
                                color: PdfColor.fromHex('#E2E8F0'),
                              ),
                              pw.SizedBox(height: 3),
                              pw.Text(
                                sanitizePdfText(data.student.name),
                                textAlign: pw.TextAlign.left,
                                maxLines: 2,
                                style: pw.TextStyle(
                                  color: navy,
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                              if (fatherName.isNotEmpty) ...[
                                pw.SizedBox(height: 1),
                                pw.Text(
                                  sanitizePdfText('S/O $fatherName'),
                                  textAlign: pw.TextAlign.left,
                                  maxLines: 2,
                                  style: pw.TextStyle(
                                    color: PdfColor.fromHex('#475569'),
                                    fontSize: 8.2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        pw.SizedBox(width: 9),
                        pw.SizedBox(
                          width: 57,
                          child: pw.Column(
                            children: [
                              pw.Container(
                                width: 52,
                                height: 62,
                                padding: const pw.EdgeInsets.all(1),
                                decoration: pw.BoxDecoration(
                                  color: PdfColors.white,
                                  border: pw.Border.all(
                                    color: PdfColor.fromHex('#CBD5E1'),
                                    width: 0.7,
                                  ),
                                  borderRadius: pw.BorderRadius.circular(3),
                                ),
                                child: photo == null
                                    ? pw.Center(
                                        child: pw.Text(
                                          sanitizePdfText('PHOTO'),
                                          style: pw.TextStyle(
                                            color: PdfColor.fromHex('#64748B'),
                                            fontSize: 6.5,
                                            fontWeight: pw.FontWeight.bold,
                                          ),
                                        ),
                                      )
                                    : pw.ClipRRect(
                                        horizontalRadius: 2,
                                        verticalRadius: 2,
                                        child: pw.Image(
                                          photo,
                                          fit: pw.BoxFit.cover,
                                        ),
                                      ),
                              ),
                              pw.Spacer(),
                              if (signature != null)
                                pw.SizedBox(
                                  height: 8,
                                  width: 48,
                                  child: pw.Image(
                                    signature,
                                    fit: pw.BoxFit.contain,
                                  ),
                                )
                              else
                                pw.SizedBox(height: 8),
                              pw.Container(
                                width: 48,
                                height: 0.5,
                                color: PdfColor.fromHex('#64748B'),
                              ),
                              pw.SizedBox(height: 1),
                              pw.Text(
                                sanitizePdfText('Issuing Authority Signature'),
                                textAlign: pw.TextAlign.center,
                                maxLines: 1,
                                style: pw.TextStyle(color: navy, fontSize: 3.7),
                              ),
                              pw.Text(
                                sanitizePdfText('Project Director'),
                                textAlign: pw.TextAlign.center,
                                style: pw.TextStyle(
                                  color: navy,
                                  fontSize: 4.3,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          pw.Container(
            height: 3,
            width: double.infinity,
            decoration: pw.BoxDecoration(
              color: green,
              borderRadius: pw.BorderRadius.only(
                bottomLeft: pw.Radius.circular(6),
                bottomRight: pw.Radius.circular(6),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _detailRow(String label, String value, PdfColor green) {
    final navy = PdfColor.fromHex('#0F2942');
    return pw.Container(
      height: 11.5,
      margin: const pw.EdgeInsets.only(bottom: 1),
      padding: const pw.EdgeInsets.only(right: 4),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#ECF3EE'),
        borderRadius: pw.BorderRadius.circular(3),
      ),
      child: pw.Row(
        children: [
          pw.Container(
            width: 2.5,
            height: 11.5,
            decoration: pw.BoxDecoration(
              color: green,
              borderRadius: pw.BorderRadius.circular(1.2),
            ),
          ),
          pw.SizedBox(width: 4),
          pw.SizedBox(
            width: 39,
            child: pw.Text(
              sanitizePdfText(label),
              maxLines: 1,
              style: pw.TextStyle(
                color: PdfColor.fromHex('#334155'),
                fontSize: 5.5,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Center(
              child: pw.Text(
                sanitizePdfText(value),
                textAlign: pw.TextAlign.center,
                maxLines: 1,
                style: pw.TextStyle(
                  color: navy,
                  fontSize: 5.8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _back(StudentIdCardData data, pw.MemoryImage? giltLogo) {
    final dateFormat = DateFormat('dd-MM-yyyy');
    final dark = PdfColor.fromHex('#0F2942');
    final green = PdfColor.fromHex('#1B6B3A');
    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#F7FAF8'),
        border: pw.Border.all(color: PdfColor.fromHex('#D1D5DB'), width: 0.6),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        children: [
          pw.Container(
            height: 3,
            decoration: pw.BoxDecoration(
              color: green,
              borderRadius: pw.BorderRadius.only(
                topLeft: pw.Radius.circular(6),
                topRight: pw.Radius.circular(6),
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 5,
              ),
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    sanitizePdfText('GOVT. INSTITUTE OF LEATHER TECHNOLOGY'),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: dark,
                      fontSize: 8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  _logo(giltLogo, width: 42, height: 42),
                  pw.Text(
                    sanitizePdfText(
                      'Growing "Leather & Footwear Industries Through \'ILTIANS\'"',
                    ),
                    textAlign: pw.TextAlign.center,
                    maxLines: 1,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#9E2A2B'),
                      fontSize: 5.6,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0.1,
                    ),
                  ),
                  pw.Container(
                    width: double.infinity,
                    padding: const pw.EdgeInsets.symmetric(
                      vertical: 3,
                      horizontal: 5,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromHex('#F1F5F3'),
                      border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1')),
                      borderRadius: pw.BorderRadius.circular(3),
                    ),
                    child: pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                      children: [
                        pw.Text(
                          sanitizePdfText(
                            'Issue Date: ${dateFormat.format(data.issueDate)}',
                          ),
                          style: pw.TextStyle(
                            color: dark,
                            fontSize: 6,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Container(width: 0.5, height: 9, color: green),
                        pw.Text(
                          sanitizePdfText(
                            'Valid Date: ${dateFormat.format(data.validDate)}',
                          ),
                          style: pw.TextStyle(
                            color: dark,
                            fontSize: 6,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.Text(
                    sanitizePdfText(returnNote),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#374151'),
                      fontSize: 5.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 5),
            decoration: pw.BoxDecoration(
              color: green,
              borderRadius: pw.BorderRadius.only(
                bottomLeft: pw.Radius.circular(6),
                bottomRight: pw.Radius.circular(6),
              ),
            ),
            child: data.includeQrCode
                ? pw.Row(
                    children: [
                      pw.Expanded(
                        child: _contactLine(
                          color: PdfColors.white,
                          fontSize: 4.2,
                        ),
                      ),
                      pw.SizedBox(width: 4),
                      pw.BarcodeWidget(
                        barcode: pw.Barcode.qrCode(),
                        data: data.student.rollNumber.isNotEmpty
                            ? data.student.rollNumber
                            : data.student.id,
                        width: 18,
                        height: 18,
                      ),
                    ],
                  )
                : _contactLine(color: PdfColors.white, fontSize: 5),
          ),
        ],
      ),
    );
  }

  static pw.Widget _contactLine({
    required PdfColor color,
    required double fontSize,
  }) {
    final style = pw.TextStyle(color: color, fontSize: fontSize);
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      children: [
        pw.Text(sanitizePdfText(contactAddress), style: style),
        pw.SizedBox(width: 3),
        _footerDot(color),
        pw.SizedBox(width: 3),
        pw.Text(sanitizePdfText(contactPhone), style: style),
        pw.SizedBox(width: 3),
        _footerDot(color),
        pw.SizedBox(width: 3),
        pw.Text(sanitizePdfText(contactEmail), style: style),
      ],
    );
  }

  static pw.Widget _footerDot(PdfColor color) {
    return pw.Container(
      width: 1.5,
      height: 1.5,
      decoration: pw.BoxDecoration(color: color, shape: pw.BoxShape.circle),
    );
  }

  static pw.Widget _logo(
    pw.MemoryImage? image, {
    required double width,
    required double height,
  }) {
    if (image == null) {
      return pw.SizedBox(width: width, height: height);
    }
    return pw.SizedBox(
      width: width,
      height: height,
      child: pw.Image(image, fit: pw.BoxFit.contain),
    );
  }

  static pw.Widget _sheet(
    List<StudentIdCardData> students, {
    required bool isBack,
    required pw.MemoryImage? giltLogo,
    required pw.MemoryImage? giltBackLogo,
    required pw.MemoryImage? tevtaLogo,
    required pw.MemoryImage? signature,
  }) {
    const cardWidth = 85.6 * PdfPageFormat.mm;
    const cardHeight = 53.98 * PdfPageFormat.mm;
    final cropGuide = pw.BoxDecoration(
      border: pw.Border.all(
        color: PdfColor.fromHex('#AAB0AC'),
        width: 0.45,
        style: pw.BorderStyle.dashed,
      ),
    );
    final rows = <pw.Widget>[];
    for (var index = 0; index < _cardsPerPage; index += 2) {
      final row = <StudentIdCardData?>[
        index < students.length ? students[index] : null,
        index + 1 < students.length ? students[index + 1] : null,
      ];
      if (isBack) {
        final first = row[0];
        row[0] = row[1];
        row[1] = first;
      }
      rows.add(
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: row.map((data) {
            return pw.SizedBox(
              width: cardWidth,
              height: cardHeight,
              child: data == null
                  ? pw.Container(decoration: cropGuide)
                  : pw.Stack(
                      children: [
                        isBack
                            ? _back(data, giltBackLogo)
                            : _front(
                                data,
                                giltLogo,
                                tevtaLogo,
                                data.signatureBytes == null
                                    ? signature
                                    : pw.MemoryImage(data.signatureBytes!),
                              ),
                        pw.Positioned.fill(
                          child: pw.Container(decoration: cropGuide),
                        ),
                      ],
                    ),
            );
          }).toList(),
        ),
      );
      if (index < _cardsPerPage - 2) {
        rows.add(pw.SizedBox(height: 11));
      }
    }
    return pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      children: rows,
    );
  }
}
