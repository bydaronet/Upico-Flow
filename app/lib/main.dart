import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/database/app_database.dart';
import 'core/database/database_provider.dart';
import 'core/router/app_router.dart';
import 'core/sync/sync_controller.dart';
import 'shared/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Open the offline database before the app runs, then inject it so the rest
  // of the tree reads it synchronously.
  final database = await AppDatabase.open();

  runApp(
    ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(database),
      ],
      child: const UpicoFlowApp(),
    ),
  );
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
