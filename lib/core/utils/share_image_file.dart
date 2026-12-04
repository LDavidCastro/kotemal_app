import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import 'share_image_file_web.dart'
    if (dart.library.io) 'share_image_file_io.dart' as impl;

/// Crea el archivo que se compartirá con una imagen PNG.
///
/// En Android/iOS/desktop escribe el archivo en el directorio temporal.
/// En Web devuelve un [XFile] en memoria (sin tocar `dart:io`).
Future<XFile> createShareImageFile({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'image/png',
}) {
  return impl.createShareImageFile(
    bytes: bytes,
    fileName: normalizeShareFileName(fileName),
    mimeType: mimeType,
  );
}

/// Garantiza un nombre de archivo seguro que siempre termine en `.png`.
String normalizeShareFileName(String fileName) {
  var name = fileName.trim().replaceAll(RegExp(r'[\\/]+$'), '');
  name = name.split(RegExp(r'[\\/]')).last;
  if (name.isEmpty) name = 'estadisticas_kotemal';
  if (!name.toLowerCase().endsWith('.png')) name = '$name.png';
  return name;
}
