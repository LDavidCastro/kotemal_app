import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

/// En Web no se usa `dart:io`: se comparte la imagen desde memoria.
Future<XFile> createShareImageFile({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'image/png',
}) async {
  final safeName = fileName.toLowerCase().endsWith('.png')
      ? fileName
      : '$fileName.png';

  return XFile.fromData(bytes, name: safeName, mimeType: mimeType);
}
