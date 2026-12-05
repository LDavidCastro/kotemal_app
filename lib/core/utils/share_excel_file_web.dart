import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

/// En Web el Excel se comparte/descarga desde memoria, sin usar `dart:io`.
Future<XFile> createShareExcelFile({
  required Uint8List bytes,
  required String fileName,
}) async {
  final safeName = fileName.toLowerCase().endsWith('.xlsx')
      ? fileName
      : '$fileName.xlsx';
  return XFile.fromData(
    bytes,
    name: safeName,
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );
}
