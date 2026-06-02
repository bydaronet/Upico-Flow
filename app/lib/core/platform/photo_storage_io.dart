import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Copies the captured file into the app documents dir (so it survives the
/// picker's temp cleanup) and returns the persistent path.
Future<String> persistCapturedPhoto(String sourcePath) async {
  final dir = await getApplicationDocumentsDirectory();
  final photosDir = Directory(p.join(dir.path, 'photos'));
  if (!photosDir.existsSync()) {
    photosDir.createSync(recursive: true);
  }
  final ext = p.extension(sourcePath).isNotEmpty ? p.extension(sourcePath) : '.jpg';
  final dest = p.join(photosDir.path, '${const Uuid().v4()}$ext');
  await File(sourcePath).copy(dest);
  return dest;
}

/// Renders a locally-stored (pending) photo thumbnail from the filesystem.
Widget localPhotoThumb(String path) => Image.file(File(path), fit: BoxFit.cover);
