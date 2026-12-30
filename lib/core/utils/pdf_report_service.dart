import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

String sanitizePdfText(String input) {
  return input
      .replaceAll('\u2014', '-')
      .replaceAll('\u2013', '-')
      .replaceAll('\u2022', '|')
      .replaceAll('\u00B7', '|')
      .replaceAll('\u2018', "'")
      .replaceAll('\u2019', "'")
      .replaceAll('\u201C', '"')
      .replaceAll('\u201D', '"')
      .replaceAll('\u2026', '...')
      .replaceAll('\u00A0', ' ')
      .replaceAll(RegExp(r'[^\x00-\x7F]'), '');
}

/// A single KPI metric displayed in the summary strip at the top of page 1.
class PdfKpiItem {
  const PdfKpiItem({
    required this.label,
    required this.value,
    this.valueColor,
    this.backgroundColor,
  });

  final String label;
  final String value;
  final PdfColor? valueColor;
  final PdfColor? backgroundColor;
}

/// Unified, cross-platform (Web, Windows, Android, iOS) branded PDF report
/// generator for Government Institute of Leather Technology, Gujranwala
/// (TEVTA Punjab).
///
/// Intentionally contains **zero** `dart:io` imports so it compiles cleanly on
/// Flutter Web and native targets alike.
class PdfReportService {
  PdfReportService._();

  // Exact case-sensitive asset paths on disk.
  static const String tevtaLogoAsset = 'assets/images/tevta_logo.png';
  static const String giltLogoAsset =
      'assets/images/header_logo_horizontal_brown_transparent.png';

  // Institutional palette matching the GILT Gujranwala brand identity.
  static final PdfColor brandPrimary = PdfColor.fromHex('#5B3716');
  static final PdfColor brandAccent = PdfColor.fromHex('#8A5A2B');
  static final PdfColor surfaceTint = PdfColor.fromHex('#FAF6F2');
  static final PdfColor stripeTint = PdfColor.fromHex('#F7F5F2');
  static final PdfColor borderColor = PdfColor.fromHex('#DDD5CC');
  static final PdfColor dividerColor = PdfColor.fromHex('#C8BEB3');
  static final PdfColor textPrimary = PdfColor.fromHex('#1F1B16');
  static final PdfColor textMuted = PdfColor.fromHex('#665E55');
  static final PdfColor dangerText = PdfColor.fromHex('#B42318');
  static final PdfColor dangerTint = PdfColor.fromHex('#FDECEC');
  static final PdfColor successText = PdfColor.fromHex('#166534');
  static final PdfColor successTint = PdfColor.fromHex('#ECFDF3');

  /// Loads an image asset via [rootBundle.load] safely. Returns `null` if the
  /// asset is missing or cannot be decoded so report export never crashes.
  static Future<pw.MemoryImage?> _loadLogo(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (bytes.isEmpty) return null;
      return pw.MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Sanitizes a file name to end in `.pdf` with safe characters.
  static String _normalizePdfFileName(String fileName) {
    final trimmed = fileName.trim();
    final cleaned = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (cleaned.isEmpty) return 'gilt_attendance_report.pdf';
    if (cleaned.toLowerCase().endsWith('.pdf')) return cleaned;
    return '$cleaned.pdf';
  }

  /// Builds the shared A4 branded institutional header featuring equal-height
  /// TEVTA (left) and GILT Gujranwala (right) logos, title, optional subtitle,
  /// and generated timestamp.
  static pw.Widget buildBrandedHeader({
    required String reportTitle,
    required DateTime generatedAt,
    String? subtitle,
    pw.MemoryImage? tevtaLogo,
    pw.MemoryImage? giltLogo,
  }) {
    final timestamp = DateFormat('dd MMM yyyy, hh:mm a').format(generatedAt);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerLeft,
                child: tevtaLogo != null
                    ? pw.Image(tevtaLogo, height: 44, fit: pw.BoxFit.contain)
                    : pw.Text(
                        sanitizePdfText('TEVTA PUNJAB'),
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
              ),
            ),
            pw.Container(
              width: 0.8,
              height: 40,
              color: dividerColor,
              margin: const pw.EdgeInsets.symmetric(horizontal: 14),
            ),
            pw.Expanded(
              child: pw.Align(
                alignment: pw.Alignment.centerRight,
                child: giltLogo != null
                    ? pw.Image(giltLogo, height: 44, fit: pw.BoxFit.contain)
                    : pw.Text(
                        sanitizePdfText('GILT GUJRANWALA'),
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: brandPrimary,
                        ),
                      ),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Center(
          child: pw.Text(
            sanitizePdfText(
              'Government Institute of Leather Technology, Gujranwala',
            ),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
              color: textPrimary,
            ),
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            sanitizePdfText('TEVTA Punjab'),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: brandAccent,
              letterSpacing: 0.6,
            ),
          ),
        ),
        pw.SizedBox(height: 8),
        pw.Container(height: 1.2, color: brandPrimary),
        pw.SizedBox(height: 6),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    sanitizePdfText(reportTitle),
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                      color: brandPrimary,
                    ),
                  ),
                  if (subtitle != null && subtitle.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Text(
                      sanitizePdfText(subtitle.trim()),
                      style: pw.TextStyle(fontSize: 8.5, color: textMuted),
                    ),
                  ],
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Text(
              sanitizePdfText('Generated: $timestamp'),
              style: pw.TextStyle(fontSize: 8, color: textMuted),
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Container(height: 0.6, color: borderColor),
        pw.SizedBox(height: 10),
      ],
    );
  }

  /// Builds the summary KPI strip shown at the top of page 1.
  static pw.Widget _buildKpiStrip(List<PdfKpiItem> kpis) {
    if (kpis.isEmpty) return pw.SizedBox.shrink();

    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 12),
      child: pw.Row(
        children: [
          for (var i = 0; i < kpis.length; i++) ...[
            if (i > 0) pw.SizedBox(width: 8),
            pw.Expanded(
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: pw.BoxDecoration(
                  color: kpis[i].backgroundColor ?? surfaceTint,
                  borderRadius: pw.BorderRadius.circular(4),
                  border: pw.Border.all(color: borderColor, width: 0.6),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      sanitizePdfText(kpis[i].label).toUpperCase(),
                      style: pw.TextStyle(
                        fontSize: 6.5,
                        fontWeight: pw.FontWeight.bold,
                        color: textMuted,
                        letterSpacing: 0.4,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      sanitizePdfText(kpis[i].value),
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                        color: kpis[i].valueColor ?? brandPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Builds the institutional signature block rendered at the end of the last
  /// page.
  static pw.Widget _buildSignatureBlock() {
    pw.Widget signatureLine(String label) {
      return pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.SizedBox(height: 34),
            pw.Container(height: 0.7, width: 125, color: textMuted),
            pw.SizedBox(height: 4),
            pw.Text(
              sanitizePdfText(label),
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: textPrimary,
              ),
            ),
          ],
        ),
      );
    }

    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 18),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          signatureLine('Prepared By'),
          pw.SizedBox(width: 16),
          signatureLine('Head of Department'),
          pw.SizedBox(width: 16),
          signatureLine('Principal'),
        ],
      ),
    );
  }

  /// Detects whether a row represents a defaulter (`<75%`) based on explicit
  /// [defaulterRowIndices] or text in the `Status` column.
  static bool _isDefaulterRow({
    required int rowIndex,
    required List<String> row,
    required Set<int>? defaulterRowIndices,
    required int? statusColumnIndex,
  }) {
    if (defaulterRowIndices != null && defaulterRowIndices.contains(rowIndex)) {
      return true;
    }
    if (statusColumnIndex != null &&
        statusColumnIndex >= 0 &&
        statusColumnIndex < row.length) {
      final status = row[statusColumnIndex].toLowerCase();
      return status.contains('defaulter') || status.contains('<75');
    }
    return false;
  }

  /// Generates styled, multi-page A4 PDF bytes for any tabular report.
  ///
  /// Both `reports_content.dart` and `live_overview_report_drawer.dart` reuse
  /// this generator so every exported report shares the same TEVTA + GILT
  /// branding, table styling, repeating headers, page footers, and signatures.
  static Future<Uint8List> generateTablePdfBytes({
    required String reportTitle,
    String? subtitle,
    List<PdfKpiItem> kpis = const [],
    required List<String> headers,
    required List<List<String>> rows,
    Set<int>? defaulterRowIndices,
    Set<int>? rightAlignedColumns,
    Map<int, pw.TableColumnWidth>? columnWidths,
    int? statusColumnIndex,
    bool includeSignatures = true,
    DateTime? generatedAt,
    PdfPageFormat pageFormat = PdfPageFormat.a4,
  }) async {
    final now = generatedAt ?? DateTime.now();
    final tevtaLogo = await _loadLogo(tevtaLogoAsset);
    final giltLogo = await _loadLogo(giltLogoAsset);

    final resolvedStatusCol =
        statusColumnIndex ??
        headers.indexWhere((h) => h.trim().toLowerCase() == 'status');
    final numericCols = rightAlignedColumns ?? <int>{};

    final tableHeaderRow = pw.TableRow(
      repeat: true,
      decoration: pw.BoxDecoration(color: brandPrimary),
      children: [
        for (var c = 0; c < headers.length; c++)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
            child: pw.Align(
              alignment: numericCols.contains(c)
                  ? pw.Alignment.centerRight
                  : pw.Alignment.centerLeft,
              child: pw.Text(
                sanitizePdfText(headers[c]),
                style: pw.TextStyle(
                  fontSize: 7.2,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                ),
              ),
            ),
          ),
      ],
    );

    final tableDataRows = <pw.TableRow>[];
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final isDefaulter = _isDefaulterRow(
        rowIndex: r,
        row: row,
        defaulterRowIndices: defaulterRowIndices,
        statusColumnIndex: resolvedStatusCol >= 0 ? resolvedStatusCol : null,
      );
      final bgColor = isDefaulter
          ? dangerTint
          : (r.isOdd ? stripeTint : PdfColors.white);

      tableDataRows.add(
        pw.TableRow(
          decoration: pw.BoxDecoration(color: bgColor),
          children: [
            for (var c = 0; c < headers.length; c++)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 4.5,
                ),
                child: pw.Align(
                  alignment: numericCols.contains(c)
                      ? pw.Alignment.centerRight
                      : pw.Alignment.centerLeft,
                  child: pw.Text(
                    sanitizePdfText(c < row.length ? row[c] : ''),
                    style: pw.TextStyle(
                      fontSize: 7,
                      fontWeight: (isDefaulter && c == resolvedStatusCol)
                          ? pw.FontWeight.bold
                          : pw.FontWeight.normal,
                      color: isDefaulter ? dangerText : textPrimary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final doc = pw.Document(
      title: sanitizePdfText(reportTitle),
      author: 'GILT Gujranwala - TEVTA Punjab',
      creator: 'GILT Management System',
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.fromLTRB(26, 26, 26, 24),
        maxPages: 200,
        header: (context) => buildBrandedHeader(
          reportTitle: reportTitle,
          subtitle: subtitle,
          generatedAt: now,
          tevtaLogo: tevtaLogo,
          giltLogo: giltLogo,
        ),
        footer: (context) => pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Container(height: 0.6, color: borderColor),
            pw.SizedBox(height: 4),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  sanitizePdfText('Generated by GILT Management System'),
                  style: pw.TextStyle(fontSize: 7.5, color: textMuted),
                ),
                pw.Text(
                  sanitizePdfText(
                    'Page ${context.pageNumber} of ${context.pagesCount}',
                  ),
                  style: pw.TextStyle(fontSize: 7.5, color: textMuted),
                ),
              ],
            ),
          ],
        ),
        build: (context) => [
          _buildKpiStrip(kpis),
          if (rows.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                color: surfaceTint,
                border: pw.Border.all(color: borderColor, width: 0.6),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Center(
                child: pw.Text(
                  sanitizePdfText('No records available for this report.'),
                  style: pw.TextStyle(fontSize: 9, color: textMuted),
                ),
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder(
                horizontalInside: pw.BorderSide(color: borderColor, width: 0.4),
                top: pw.BorderSide(color: brandPrimary, width: 0.8),
                bottom: pw.BorderSide(color: brandPrimary, width: 0.8),
                left: pw.BorderSide(color: borderColor, width: 0.4),
                right: pw.BorderSide(color: borderColor, width: 0.4),
              ),
              columnWidths: columnWidths,
              children: [tableHeaderRow, ...tableDataRows],
            ),
          if (includeSignatures) _buildSignatureBlock(),
        ],
      ),
    );

    return doc.save();
  }

  /// Convenience generator for the standard institutional Student Attendance
  /// Summary PDF report using `getAllStudentsAttendanceSummary()` rows.
  static Future<Uint8List> generateAttendanceSummaryPdfBytes({
    required List<Map<String, dynamic>> summaryRows,
    String reportTitle = 'Student Attendance Summary Report',
    String? subtitle,
    DateTime? generatedAt,
  }) {
    final headers = const [
      'Roll No',
      'Student Name',
      'Class',
      'Dept',
      'Year',
      'Total',
      'Attended',
      'Absent',
      'Rate %',
      'Status',
    ];

    final rows = <List<String>>[];
    final defaulterIndices = <int>{};
    var okCount = 0;
    var defaulterCount = 0;
    var rateSum = 0.0;
    var studentsWithData = 0;

    for (var i = 0; i < summaryRows.length; i++) {
      final row = summaryRows[i];
      final rollNo = row['roll_number'] as String? ?? '-';
      final name = row['name'] as String? ?? '';
      final className = row['className'] as String? ?? '-';
      final deptCode = row['departmentCode'] as String? ?? '-';
      final year = row['current_year'] as String? ?? '-';
      final totalSessions = row['totalSessions'] as int? ?? 0;
      final attendedSessions = row['attendedSessions'] as int? ?? 0;
      final absentSessions = totalSessions - attendedSessions;
      final rate = totalSessions > 0
          ? ((row['attendanceRate'] as num?)?.toDouble() ?? 0.0)
          : 0.0;
      final isDefaulter = rate < 75 && totalSessions > 0;
      final status = isDefaulter
          ? 'Defaulter (<75%)'
          : (totalSessions > 0 ? 'OK' : 'No data');

      if (totalSessions > 0) {
        studentsWithData++;
        rateSum += rate;
        if (isDefaulter) {
          defaulterCount++;
          defaulterIndices.add(i);
        } else {
          okCount++;
        }
      }

      rows.add([
        rollNo,
        name,
        className,
        deptCode,
        year,
        '$totalSessions',
        '$attendedSessions',
        '$absentSessions',
        '${rate.toStringAsFixed(1)}%',
        status,
      ]);
    }

    final avgRate = studentsWithData > 0 ? rateSum / studentsWithData : 0.0;

    final kpis = [
      PdfKpiItem(label: 'Total Students', value: '${summaryRows.length}'),
      PdfKpiItem(
        label: 'Avg Attendance',
        value: '${avgRate.toStringAsFixed(1)}%',
        valueColor: avgRate >= 75 ? successText : dangerText,
        backgroundColor: avgRate >= 75 ? successTint : dangerTint,
      ),
      PdfKpiItem(
        label: 'OK (>=75%)',
        value: '$okCount',
        valueColor: successText,
        backgroundColor: successTint,
      ),
      PdfKpiItem(
        label: 'Defaulters (<75%)',
        value: '$defaulterCount',
        valueColor: defaulterCount > 0 ? dangerText : textPrimary,
        backgroundColor: defaulterCount > 0 ? dangerTint : surfaceTint,
      ),
    ];

    return generateTablePdfBytes(
      reportTitle: reportTitle,
      subtitle: subtitle,
      kpis: kpis,
      headers: headers,
      rows: rows,
      defaulterRowIndices: defaulterIndices,
      rightAlignedColumns: const {5, 6, 7, 8},
      statusColumnIndex: 9,
      columnWidths: const {
        0: pw.FlexColumnWidth(1.15),
        1: pw.FlexColumnWidth(2.15),
        2: pw.FlexColumnWidth(1.35),
        3: pw.FlexColumnWidth(0.75),
        4: pw.FlexColumnWidth(0.95),
        5: pw.FlexColumnWidth(0.65),
        6: pw.FlexColumnWidth(0.85),
        7: pw.FlexColumnWidth(0.75),
        8: pw.FlexColumnWidth(0.85),
        9: pw.FlexColumnWidth(1.45),
      },
      generatedAt: generatedAt,
    );
  }

  /// Cross-platform export via [Printing.layoutPdf]:
  /// - Web: native browser print / Save as PDF / download
  /// - Windows: print / Save as PDF preview
  /// - Android / iOS: native Print / Save / Share sheet
  static Future<void> exportTablePdf({
    required String fileName,
    required String reportTitle,
    String? subtitle,
    List<PdfKpiItem> kpis = const [],
    required List<String> headers,
    required List<List<String>> rows,
    Set<int>? defaulterRowIndices,
    Set<int>? rightAlignedColumns,
    Map<int, pw.TableColumnWidth>? columnWidths,
    int? statusColumnIndex,
    bool includeSignatures = true,
    DateTime? generatedAt,
    PdfPageFormat pageFormat = PdfPageFormat.a4,
  }) async {
    final safeName = _normalizePdfFileName(fileName);
    final bytes = await generateTablePdfBytes(
      reportTitle: reportTitle,
      subtitle: subtitle,
      kpis: kpis,
      headers: headers,
      rows: rows,
      defaulterRowIndices: defaulterRowIndices,
      rightAlignedColumns: rightAlignedColumns,
      columnWidths: columnWidths,
      statusColumnIndex: statusColumnIndex,
      includeSignatures: includeSignatures,
      generatedAt: generatedAt,
      pageFormat: pageFormat,
    );

    await Printing.layoutPdf(
      name: safeName,
      format: pageFormat,
      onLayout: (_) async => bytes,
    );
  }

  /// Cross-platform export for the Student Attendance Summary PDF report.
  static Future<void> exportAttendanceSummaryPdf({
    required String fileName,
    required List<Map<String, dynamic>> summaryRows,
    String reportTitle = 'Student Attendance Summary Report',
    String? subtitle,
    DateTime? generatedAt,
  }) async {
    final safeName = _normalizePdfFileName(fileName);
    final bytes = await generateAttendanceSummaryPdfBytes(
      summaryRows: summaryRows,
      reportTitle: reportTitle,
      subtitle: subtitle,
      generatedAt: generatedAt,
    );

    await Printing.layoutPdf(
      name: safeName,
      format: PdfPageFormat.a4,
      onLayout: (_) async => bytes,
    );
  }
}
