import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// Holds the singleton [AppDatabase]. Opened asynchronously in `main()` and
/// injected via a `ProviderScope` override, so the rest of the app reads it
/// synchronously without juggling a `FutureProvider` everywhere.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError(
    'appDatabaseProvider must be overridden in main() with the opened database',
  );
});
