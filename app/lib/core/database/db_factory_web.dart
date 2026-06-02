import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Web database open: SQLite compiled to wasm, persisted in IndexedDB. Needs the
/// `sqlite3.wasm` + `sqflite_sw.js` assets in `web/` (placed by
/// `dart run sqflite_common_ffi_web:setup`) and a cross-origin-isolated page
/// (the server must send COOP: same-origin + COEP: require-corp so the shared
/// worker can use SharedArrayBuffer). The web-demo nginx config sets those.
Future<Database> openAppDatabase({
  required String fileName,
  required int version,
  required Future<void> Function(Database db) onConfigure,
  required Future<void> Function(Database db, int version) onCreate,
  required Future<void> Function(Database db, int from, int to) onUpgrade,
}) async {
  return databaseFactoryFfiWebNoWebWorker.openDatabase(
    fileName,
    options: OpenDatabaseOptions(
      version: version,
      onConfigure: onConfigure,
      onCreate: onCreate,
      onUpgrade: onUpgrade,
    ),
  );
}
