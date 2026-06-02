import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Native (mobile/desktop) database open: a real file under the app's documents
/// directory.
Future<Database> openAppDatabase({
  required String fileName,
  required int version,
  required Future<void> Function(Database db) onConfigure,
  required Future<void> Function(Database db, int version) onCreate,
  required Future<void> Function(Database db, int from, int to) onUpgrade,
}) async {
  final dir = await getApplicationDocumentsDirectory();
  final path = p.join(dir.path, fileName);
  return openDatabase(
    path,
    version: version,
    onConfigure: onConfigure,
    onCreate: onCreate,
    onUpgrade: onUpgrade,
  );
}
