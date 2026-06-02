// Platform-specific photo file handling. On native (mobile/desktop) we copy the
// captured file into the app's documents dir and render it with Image.file; on
// web there's no filesystem, so we keep the picker's blob URL and render it with
// Image.network. The conditional export keeps `dart:io` out of the web build.
export 'photo_storage_io.dart' if (dart.library.html) 'photo_storage_web.dart';
