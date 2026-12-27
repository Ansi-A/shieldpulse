import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/activity/presentation/screens/activity_screen.dart';
import '../../features/auth/presentation/auth_controller.dart';
import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/privacy_onboarding_screen.dart';
import '../../features/auth/presentation/screens/profile_setup_screen.dart';
import '../../features/auth/presentation/screens/register_screen.dart';
import '../../features/auth/presentation/screens/splash_screen.dart';
import '../../features/auth/presentation/screens/welcome_screen.dart';
import '../../features/circles/presentation/screens/circle_detail_screen.dart';
import '../../features/circles/presentation/screens/circles_screen.dart';
import '../../features/dashboard/presentation/screens/dashboard_screen.dart';
import '../../features/dashboard/presentation/widgets/main_navigation_shell.dart';
import '../../features/maps/presentation/screens/encrypted_map_screen.dart';
import '../../features/safety/presentation/screens/safety_center_screen.dart';
import '../../features/you/presentation/screens/you_screen.dart';

/// Listenable bridge so [GoRouter] re-evaluates redirects when [AuthState] changes.
class _AuthRouterRefreshListenable extends ChangeNotifier {
  _AuthRouterRefreshListenable(Ref ref) {
    _sub = ref.listen<AuthState>(
      authControllerProvider,
      (_, __) => notifyListeners(),
    );
  }

  late final ProviderSubscription<AuthState> _sub;

  @override
  void dispose() {
    _sub.close();
    super.dispose();
  }
}

/// Smooth Quietpane glass-glide page transition for pushed and auth routes.
CustomTransitionPage<void> _quietpanePage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.07, 0.0),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
}

final pendingNotificationRouteProvider = StateProvider<String?>((ref) => null);

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _AuthRouterRefreshListenable(ref);
  ref.onDispose(refreshListenable.dispose);

  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final location = state.matchedLocation;

      if (authState.status == AuthStatus.checking) {
        return location == '/splash' ? null : '/splash';
      }

      final isPublicAuthRoute = location == '/welcome' ||
          location == '/login' ||
          location == '/register' ||
          location == '/splash';

      if (authState.status == AuthStatus.unauthenticated) {
        if (location == '/welcome' ||
            location == '/login' ||
            location == '/register') {
          return null;
        }
        return '/welcome';
      }

      // Authenticated
      if (isPublicAuthRoute) {
        final user = authState.user;
        if (user != null && !user.profileCompleted) {
          return '/profile-setup';
        }
        final pendingRoute = ref.read(pendingNotificationRouteProvider);
        if (pendingRoute != null && pendingRoute.startsWith('/')) {
          Future.microtask(
            () => ref.read(pendingNotificationRouteProvider.notifier).state =
                null,
          );
          return pendingRoute;
        }
        return '/dashboard';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/welcome',
        pageBuilder: (context, state) => _quietpanePage(
          key: state.pageKey,
          child: const WelcomeScreen(),
        ),
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => _quietpanePage(
          key: state.pageKey,
          child: const LoginScreen(),
        ),
      ),
      GoRoute(
        path: '/register',
        pageBuilder: (context, state) => _quietpanePage(
          key: state.pageKey,
          child: const RegisterScreen(),
        ),
      ),
      GoRoute(
        path: '/profile-setup',
        pageBuilder: (context, state) => _quietpanePage(
          key: state.pageKey,
          child: const ProfileSetupScreen(isOnboarding: true),
        ),
      ),
      GoRoute(
        path: '/privacy-onboarding',
        pageBuilder: (context, state) => _quietpanePage(
          key: state.pageKey,
          child: const PrivacyOnboardingScreen(),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainNavigationShell(navigationShell: navigationShell);
        },
        branches: [
          // 1. Home (Full-screen live map hub + pushed /safety)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (context, state) => const DashboardScreen(),
              ),
              GoRoute(
                path: '/safety',
                pageBuilder: (context, state) => _quietpanePage(
                  key: state.pageKey,
                  child: const SafetyCenterScreen(),
                ),
              ),
            ],
          ),
          // 2. Zones (Safe Zones & Trips encrypted map workspace)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/maps',
                builder: (context, state) => const EncryptedMapScreen(),
              ),
            ],
          ),
          // 3. Circle
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/circles',
                builder: (context, state) => const CirclesScreen(),
                routes: [
                  GoRoute(
                    path: ':circleId',
                    pageBuilder: (context, state) {
                      final circleId = state.pathParameters['circleId']!;
                      return _quietpanePage(
                        key: state.pageKey,
                        child: CircleDetailScreen(circleId: circleId),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
          // 3. Activity
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/activity',
                builder: (context, state) => const ActivityScreen(),
              ),
            ],
          ),
          // 4. Settings
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/you',
                builder: (context, state) => const YouScreen(),
              ),
              GoRoute(
                path: '/profile',
                pageBuilder: (context, state) => _quietpanePage(
                  key: state.pageKey,
                  child: const ProfileSetupScreen(isOnboarding: false),
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});
