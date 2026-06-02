// Opens the app's SQLite database, choosing the platform implementation at
// compile time: native (sqflite + path_provider) on mobile/desktop, or the
// wasm/IndexedDB web build on Flutter Web. The conditional export keeps web-only
// and io-only imports out of each other's compile path.
export 'db_factory_io.dart' if (dart.library.html) 'db_factory_web.dart';
