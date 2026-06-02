import 'package:flutter/widgets.dart';

/// On web there's no filesystem: the picker gives a `blob:` URL we keep as-is.
Future<String> persistCapturedPhoto(String sourcePath) async => sourcePath;

/// Renders a locally-picked (pending) photo from its blob URL.
Widget localPhotoThumb(String path) => Image.network(path, fit: BoxFit.cover);
