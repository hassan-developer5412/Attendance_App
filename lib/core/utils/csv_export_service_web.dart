// Web implementation of CSV export.
//
// Downloads the CSV via a `package:web` anchor click. Never touches `dart:io`,
// so it is safe to compile for browsers.
import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Saves [content] as a CSV file named [fileName] by triggering a browser
/// download. Returns `null` (no local path on Web).
Future<String?> saveCsvFile({
  required String fileName,
  required String content,
}) {
  final blob = web.Blob([content.toJS].toJS, web.BlobPropertyBag(type: 'text/csv;charset=utf-8'));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..setAttribute('download', fileName)
    ..style.display = 'none';

  final body = web.document.body;
  if (body == null) {
    web.URL.revokeObjectURL(url);
    throw StateError('CSV export failed: document.body is not available.');
  }

  body.append(anchor);
  anchor.click();
  anchor.remove();

  // Revoke the blob URL once the browser has started the download. Revoking
  // immediately after `click()` can cancel an in-flight download.
  Timer(const Duration(milliseconds: 100), () => web.URL.revokeObjectURL(url));

  return Future.value(null);
}