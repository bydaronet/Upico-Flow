import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/database/app_database.dart';
import 'core/database/database_provider.dart';
import 'core/router/app_router.dart';
import 'core/sync/sync_controller.dart';
import 'shared/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Open the offline database before the app runs. If it fails (e.g. a broken
  // local SQLite environment), show a clear error instead of a blank screen.
  final AppDatabase database;
  try {
    database = await AppDatabase.open();
  } catch (e) {
    runApp(_StartupError(message: '$e'));
    return;
  }

  runApp(
    ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(database),
      ],
      child: const UpicoFlowApp(),
    ),
  );
}

/// Minimal fallback shown when the local database can't be opened at startup.
class _StartupError extends StatelessWidget {
  const _StartupError({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.storage_rounded, size: 56, color: Color(0xFFB91C1C)),
                const SizedBox(height: 16),
                const Text(
                  'No se pudo iniciar el almacenamiento local',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class UpicoFlowApp extends ConsumerWidget {
  const UpicoFlowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(goRouterProvider);

    // Eagerly start the sync engine so it begins listening to connectivity and
    // drains any outbox left over from a previous session.
    ref.watch(syncControllerProvider);

    return MaterialApp.router(
      title: 'Upico-Flow',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: router,
    );
  }
}
