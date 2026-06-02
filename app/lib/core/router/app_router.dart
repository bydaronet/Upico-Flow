import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/tickets/presentation/mis_ots_screen.dart';
import '../../features/tickets/presentation/ot_detail_screen.dart';

/// Splash shown while auth state is `unknown` (loading tokens on boot).
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(Icons.electrical_services, size: 72, color: Color(0xFF0369A1)),
            SizedBox(height: 24),
            CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

/// Bridges a Riverpod provider to a [Listenable] so go_router re-evaluates its
/// redirect whenever auth state changes.
class _AuthRefreshNotifier extends ChangeNotifier {
  _AuthRefreshNotifier(this._ref) {
    _sub = _ref.listen<AuthState>(
      authControllerProvider,
      (_, __) => notifyListeners(),
    );
  }

  final Ref _ref;
  late final ProviderSubscription<AuthState> _sub;

  @override
  void dispose() {
    _sub.close();
    super.dispose();
  }
}

final goRouterProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefreshNotifier(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final location = state.matchedLocation;

      final isSplash = location == '/splash';
      final isLogin = location == '/login';

      switch (authState) {
        case AuthUnknown():
          // Still loading tokens → park on the splash.
          return isSplash ? null : '/splash';
        case AuthUnauthenticated():
          // Must log in. Leave the splash too.
          return isLogin ? null : '/login';
        case AuthAuthenticated():
          // Logged in: bounce away from login/splash to the OT list.
          if (isLogin || isSplash) return '/';
          return null;
      }
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/',
        builder: (context, state) => const MisOtsScreen(),
        routes: <RouteBase>[
          GoRoute(
            path: 'tickets/:id',
            builder: (context, state) =>
                OtDetailScreen(ticketId: state.pathParameters['id']!),
          ),
        ],
      ),
    ],
  );
});
