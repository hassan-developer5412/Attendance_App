/// Web implementation of CSV export.
///
/// Downloads the CSV via a `package:web` anchor click. Never touches `dart:io`,
/// so it is safe to compile for browsers.
library;

import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Saves [content] as a CSV file named [fileName] by triggering a browser
/// download. Returns `null` (no local path on Web).
Future<String?> saveCsvFile({
  required String fileName,
  required String content,
}) async {
  final bytes = web.Blob(
    [content.toJS].toJS,
    web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(bytes);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..setAttribute('download', fileName)
    ..style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
  return null;
}