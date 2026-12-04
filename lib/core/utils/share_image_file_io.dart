import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Guarda el PNG en el directorio temporal y devuelve un [XFile] con su ruta.
Future<XFile> createShareImageFile({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'image/png',
}) async {
  final safeName = fileName.toLowerCase().endsWith('.png')
      ? fileName
      : '$fileName.png';

  final tempDir = await getTemporaryDirectory();
  await tempDir.create(recursive: true);

  // Construir la ruta completa incluyendo el nombre del archivo.
  final filePath = '${tempDir.path}${Platform.pathSeparator}$safeName';

  // Defensa ante un directorio previo con el mismo nombre (errno 21).
  final entityType = await FileSystemEntity.type(filePath);
  if (entityType == FileSystemEntityType.directory) {
    await Directory(filePath).delete(recursive: true);
  }

  final file = File(filePath);
  await file.writeAsBytes(bytes, flush: true);

  return XFile(file.path, mimeType: mimeType, name: safeName);
}
