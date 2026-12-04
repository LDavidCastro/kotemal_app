import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

/// En Web el PDF se comparte/descarga desde memoria, sin usar `dart:io`.
Future<XFile> createSharePdfFile({
  required Uint8List bytes,
  required String fileName,
}) async {
  final safeName = fileName.toLowerCase().endsWith('.pdf')
      ? fileName
      : '$fileName.pdf';
  return XFile.fromData(bytes, name: safeName, mimeType: 'application/pdf');
}
