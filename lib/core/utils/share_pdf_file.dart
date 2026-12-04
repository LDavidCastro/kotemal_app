import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import 'share_pdf_file_web.dart'
    if (dart.library.io) 'share_pdf_file_io.dart' as impl;

/// Crea el archivo PDF que se compartirá, con nombre y extensión completos.
Future<XFile> createSharePdfFile({
  required Uint8List bytes,
  required String fileName,
}) {
  return impl.createSharePdfFile(
    bytes: bytes,
    fileName: normalizePdfFileName(fileName),
  );
}

/// Garantiza un nombre de archivo seguro que siempre termine en `.pdf`.
String normalizePdfFileName(String fileName) {
  var name = fileName.trim().replaceAll(RegExp(r'[\\/]+$'), '');
  name = name.split(RegExp(r'[\\/]')).last;
  if (name.isEmpty) name = 'reporte_kotemal';
  if (!name.toLowerCase().endsWith('.pdf')) name = '$name.pdf';
  return name;
}
