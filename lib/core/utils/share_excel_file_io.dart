import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Guarda el Excel en el directorio temporal y devuelve su archivo compartible.
Future<XFile> createShareExcelFile({
  required Uint8List bytes,
  required String fileName,
}) async {
  final safeName = fileName.toLowerCase().endsWith('.xlsx')
      ? fileName
      : '$fileName.xlsx';
  final tempDir = await getTemporaryDirectory();
  await tempDir.create(recursive: true);

  final filePath = '${tempDir.path}${Platform.pathSeparator}$safeName';
  final entityType = await FileSystemEntity.type(filePath);
  if (entityType == FileSystemEntityType.directory) {
    await Directory(filePath).delete(recursive: true);
  }

  final file = File(filePath);
  await file.writeAsBytes(bytes, flush: true);
  return XFile(
    file.path,
    mimeType:
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    name: safeName,
  );
}
