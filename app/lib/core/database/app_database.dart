import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Owns the on-device SQLite database that powers the offline-first engine.
///
/// We use raw SQL via `sqflite` (no codegen) so the project builds without a
/// `build_runner` step. The schema is versioned; [_onCreate] builds the latest
/// schema on a fresh install and [_onUpgrade] walks the numbered migrations so
/// an upgrade from any prior version lands on the same shape.
///
/// Schema versions:
///   1 — Sprint 1: tickets cache, comments cache, outbox.
///   2 — Sprint 2: ticket_photos, ticket_materials (+ outbox already generic).
///   3 — Sprint 3: jornadas, geo_pings.
class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const int _schemaVersion = 3;
  static const String _fileName = 'upico_flow.db';

  /// Opens (creating/migrating as needed) the database. Call once at startup.
  static Future<AppDatabase> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, _fileName);
    final db = await openDatabase(
      path,
      version: _schemaVersion,
      onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
      onCreate: (d, version) async {
        // Build every migration in order so a fresh DB equals an upgraded one.
        for (var v = 1; v <= version; v++) {
          await _migrations[v]!(d);
        }
      },
      onUpgrade: (d, from, to) async {
        for (var v = from + 1; v <= to; v++) {
          await _migrations[v]!(d);
        }
      },
    );
    return AppDatabase._(db);
  }

  Future<void> close() => db.close();

  /// Numbered, forward-only migrations. Never edit an applied one — add a new.
  static final Map<int, Future<void> Function(Database)> _migrations = {
    1: _v1,
    2: _v2,
    3: _v3,
  };

  // Sprint 1 — offline tickets + outbox.
  static Future<void> _v1(Database d) async {
    await d.execute('''
      CREATE TABLE tickets (
        id              TEXT PRIMARY KEY,
        title           TEXT NOT NULL DEFAULT '',
        description     TEXT NOT NULL DEFAULT '',
        status          TEXT NOT NULL DEFAULT '',
        category        TEXT NOT NULL DEFAULT '',
        priority        TEXT NOT NULL DEFAULT '',
        customer_id     TEXT NOT NULL DEFAULT '',
        customer_name   TEXT,
        service_id      TEXT NOT NULL DEFAULT '',
        scheduled_date  TEXT,
        resolved_at     TEXT,
        assigned_to     TEXT NOT NULL DEFAULT '',
        created_at      TEXT,
        cached_at       INTEGER NOT NULL DEFAULT 0,
        detail_cached_at INTEGER NOT NULL DEFAULT 0,
        has_pending     INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await d.execute('''
      CREATE TABLE comments (
        local_id    INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id   TEXT,
        ticket_id   TEXT NOT NULL,
        body        TEXT NOT NULL,
        is_internal INTEGER NOT NULL DEFAULT 0,
        author_name TEXT,
        created_at  TEXT,
        pending     INTEGER NOT NULL DEFAULT 0,
        outbox_id   TEXT
      )
    ''');
    await d.execute('CREATE INDEX idx_comments_ticket ON comments (ticket_id)');

    // The outbox: the single source of truth for "things to push to the BFF".
    // Generic by design (kind + JSON payload) so Sprints 2–3 enqueue here too.
    await d.execute('''
      CREATE TABLE outbox (
        id              TEXT PRIMARY KEY,
        ticket_id       TEXT,
        kind            TEXT NOT NULL,
        payload         TEXT NOT NULL,
        idempotency_key TEXT NOT NULL,
        created_at      INTEGER NOT NULL,
        attempts        INTEGER NOT NULL DEFAULT 0,
        last_error      TEXT,
        status          TEXT NOT NULL DEFAULT 'pending'
      )
    ''');
    await d.execute(
        'CREATE INDEX idx_outbox_status ON outbox (status, created_at)');
  }

  // Sprint 2 — photos + materials (live on the BFF, linked by ticket_id).
  static Future<void> _v2(Database d) async {
    await d.execute('''
      CREATE TABLE ticket_photos (
        local_id    INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id   TEXT,
        ticket_id   TEXT NOT NULL,
        local_path  TEXT,
        url         TEXT,
        caption     TEXT,
        kind        TEXT,
        created_at  TEXT,
        pending     INTEGER NOT NULL DEFAULT 0,
        outbox_id   TEXT
      )
    ''');
    await d.execute('CREATE INDEX idx_photos_ticket ON ticket_photos (ticket_id)');

    await d.execute('''
      CREATE TABLE ticket_materials (
        local_id    INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id   TEXT,
        ticket_id   TEXT NOT NULL,
        sku         TEXT,
        name        TEXT NOT NULL,
        quantity    REAL NOT NULL DEFAULT 1,
        unit        TEXT,
        created_at  TEXT,
        pending     INTEGER NOT NULL DEFAULT 0,
        outbox_id   TEXT
      )
    ''');
    await d.execute(
        'CREATE INDEX idx_materials_ticket ON ticket_materials (ticket_id)');
  }

  // Sprint 3 — jornada (work shift) + geo pings.
  static Future<void> _v3(Database d) async {
    await d.execute('''
      CREATE TABLE jornadas (
        id          TEXT PRIMARY KEY,
        server_id   TEXT,
        started_at  TEXT NOT NULL,
        ended_at    TEXT,
        status      TEXT NOT NULL DEFAULT 'open',
        pending     INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await d.execute('''
      CREATE TABLE geo_pings (
        local_id    INTEGER PRIMARY KEY AUTOINCREMENT,
        jornada_id  TEXT NOT NULL,
        lat         REAL NOT NULL,
        lng         REAL NOT NULL,
        accuracy    REAL,
        captured_at TEXT NOT NULL,
        pending     INTEGER NOT NULL DEFAULT 1,
        outbox_id   TEXT
      )
    ''');
    await d.execute('CREATE INDEX idx_pings_jornada ON geo_pings (jornada_id)');
  }
}
