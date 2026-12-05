import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import 'share_excel_file_web.dart'
    if (dart.library.io) 'share_excel_file_io.dart' as impl;

const excelMimeType =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// Crea el archivo Excel que se compartirá, con nombre y extensión completos.
Future<XFile> createShareExcelFile({
  required Uint8List bytes,
  required String fileName,
}) {
  return impl.createShareExcelFile(
    bytes: bytes,
    fileName: normalizeExcelFileName(fileName),
  );
}

/// Garantiza un nombre de archivo seguro que siempre termine en `.xlsx`.
String normalizeExcelFileName(String fileName) {
  var name = fileName.trim().replaceAll(RegExp(r'[\\/]+$'), '');
  name = name.split(RegExp(r'[\\/]')).last;
  if (name.isEmpty) name = 'cierre_kotemal';
  if (!name.toLowerCase().endsWith('.xlsx')) name = '$name.xlsx';
  return name;
}
