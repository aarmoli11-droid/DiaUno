import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/data/local_store.dart';
import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/router/app_router.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/theme/tokens.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/auth/data/auth_repository.dart';
import 'package:diauno/features/home/application/home_controller.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/settings/application/settings_controller.dart';
import 'package:diauno/features/settings/data/profile_repository.dart';

class _FakeAuthRepository extends AuthRepository {
  _FakeAuthRepository()
    : _session = Session.fromJson({
        'access_token': 'test-access-token',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'test-refresh-token',
        'user': {
          'id': 'test-user-id',
          'aud': 'authenticated',
          'role': 'authenticated',
          'email': 'prueba@diauno.test',
          'user_metadata': {'display_name': 'Prueba'},
          'created_at': '2026-01-01T00:00:00Z',
        },
      })!,
      super(
        SupabaseClient(
          'http://127.0.0.1:54321',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  final Session _session;
  final StreamController<AuthState> _events =
      StreamController<AuthState>.broadcast();

  @override
  Session? get currentSession => _session;

  @override
  User? get currentUser => _session.user;

  @override
  Stream<AuthState> get authState => _events.stream;

  @override
  Future<void> signOut() async {}

  Future<void> dispose() => _events.close();
}

class _FakeProfileRepository extends ProfileRepository {
  _FakeProfileRepository()
    : super(
        SupabaseClient(
          'http://127.0.0.1:54321',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  @override
  Future<UserProfile?> getProfile() async => const UserProfile(
    id: 'test-user-id',
    displayName: 'Prueba',
    email: 'prueba@diauno.test',
    themeMode: 'system',
    onboardingCompleted: true,
  );
}

Future<({ProviderContainer container, GoRouter router})> _pumpShell(
  WidgetTester tester, {
  required Size size,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.devicePixelRatio = 1;
  });

  final auth = _FakeAuthRepository();
  addTearDown(auth.dispose);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      profileRepositoryProvider.overrideWithValue(_FakeProfileRepository()),
      profileProvider.overrideWith(
        (ref) async => const UserProfile(
          id: 'test-user-id',
          displayName: 'Prueba',
          email: 'prueba@diauno.test',
          themeMode: 'system',
          onboardingCompleted: true,
        ),
      ),
      connectivityProvider.overrideWith((ref) async* {
        yield true;
      }),
      localStoreProvider.overrideWith((ref) async => LocalStore()),
      homeDataProvider.overrideWith(
        (ref) async => const HomeData(
          projects: [],
          todayTasks: [],
          upcomingTasks: [],
          events: [],
          upcomingPayments: [],
          gardenEvents: [],
        ),
      ),
      projectsProvider.overrideWith((ref) async => []),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(container.listen(authEventProvider, (_, _) {}).close);
  addTearDown(container.listen(authSessionProvider, (_, _) {}).close);

  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: theme ?? AppTheme.light(),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, router: router);
}

Future<TestGesture> _startMouse(WidgetTester tester) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: const Offset(1180, 100));
  addTearDown(gesture.removePointer);
  await tester.pump();
  return gesture;
}

Future<void> _moveMouse(
  WidgetTester tester,
  TestGesture gesture,
  Offset at,
) async {
  await gesture.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

BoxDecoration _surfaceDecoration(WidgetTester tester, String key) {
  final widget = tester.widget<AnimatedContainer>(find.byKey(ValueKey(key)));
  return widget.decoration! as BoxDecoration;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    await initializeDateFormatting('es', null);
  });

  testWidgets(
    'hover suave en el menú lateral aparece al entrar y desaparece al salir',
    (tester) async {
      await _pumpShell(tester, size: const Size(1280, 900));
      final p = AppColors.light;
      final surface = find.byKey(const ValueKey('sidebar-surface-projects'));
      expect(surface, findsOneWidget);

      final animated = tester.widget<AnimatedContainer>(surface);
      expect(animated.duration, const Duration(milliseconds: 140));
      expect(animated.curve, Curves.easeOut);

      final idle = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(idle.color, Colors.transparent);
      expect(idle.boxShadow, isEmpty);

      final mouse = await _startMouse(tester);
      await _moveMouse(
        tester,
        mouse,
        tester.getCenter(find.byKey(const ValueKey('sidebar-item-projects'))),
      );

      final hovered = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(hovered.color, p.surfaceMuted);
      expect(hovered.boxShadow, hasLength(1));
      expect(hovered.boxShadow!.single.color, p.scrim.withValues(alpha: 0.12));
      expect(hovered.boxShadow!.single.blurRadius, 10);
      expect(hovered.boxShadow!.single.offset, const Offset(0, 2));

      await _moveMouse(tester, mouse, const Offset(1100, 600));

      final exited = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(exited.color, Colors.transparent);
      expect(exited.boxShadow, isEmpty);
    },
  );

  testWidgets(
    'el elemento seleccionado tiene estilo propio y prevalece sobre el hover',
    (tester) async {
      await _pumpShell(tester, size: const Size(1280, 900));
      final p = AppColors.light;

      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('sidebar-item-home')))
            .selected,
        isTrue,
      );
      final selected = _surfaceDecoration(tester, 'sidebar-surface-home');
      expect(selected.color, p.primary.withValues(alpha: 0.12));
      expect(
        (selected.border! as Border).top.color,
        p.primary.withValues(alpha: 0.28),
      );
      expect(selected.boxShadow, isEmpty);

      final mouse = await _startMouse(tester);
      await _moveMouse(
        tester,
        mouse,
        tester.getCenter(find.byKey(const ValueKey('sidebar-item-home'))),
      );
      final selectedHovered = _surfaceDecoration(
        tester,
        'sidebar-surface-home',
      );
      expect(selectedHovered.color, p.primary.withValues(alpha: 0.12));
      expect(selectedHovered.boxShadow, isEmpty);

      await _moveMouse(
        tester,
        mouse,
        tester.getCenter(find.byKey(const ValueKey('sidebar-item-projects'))),
      );
      final hovered = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(hovered.color, p.surfaceMuted);
      expect(hovered.boxShadow, hasLength(1));
      expect(
        hovered.color,
        isNot(selectedHovered.color),
        reason: 'selección y hover deben distinguirse visualmente',
      );
      expect(
        tester
            .widget<ListTile>(
              find.byKey(const ValueKey('sidebar-item-projects')),
            )
            .selected,
        isFalse,
      );
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('sidebar-item-home')))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets('hover y selección usan los tokens del tema oscuro', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      size: const Size(1280, 900),
      theme: AppTheme.dark(),
    );
    final p = AppColors.dark;
    expect(p.surfaceMuted, isNot(AppColors.light.surfaceMuted));

    final selected = _surfaceDecoration(tester, 'sidebar-surface-home');
    expect(selected.color, p.primary.withValues(alpha: 0.12));
    expect(
      (selected.border! as Border).top.color,
      p.primary.withValues(alpha: 0.28),
    );

    final mouse = await _startMouse(tester);
    await _moveMouse(
      tester,
      mouse,
      tester.getCenter(find.byKey(const ValueKey('utility-item-time'))),
    );
    final hovered = _surfaceDecoration(tester, 'utility-surface-time');
    expect(hovered.color, p.surfaceMuted);
    expect(hovered.boxShadow, hasLength(1));
    expect(hovered.boxShadow!.single.color, p.scrim.withValues(alpha: 0.12));

    // Las utilidades restantes existen y salen del hover al retirar el ratón.
    for (final id in ['search', 'notifications', 'settings']) {
      expect(find.byKey(ValueKey('utility-surface-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('utility-item-$id')), findsOneWidget);
    }
    await _moveMouse(tester, mouse, const Offset(1100, 600));
    expect(
      _surfaceDecoration(tester, 'utility-surface-time').color,
      Colors.transparent,
    );
  });

  testWidgets('el hover no intercepta la navegación normal del menú lateral', (
    tester,
  ) async {
    final shell = await _pumpShell(tester, size: const Size(1280, 900));
    expect(shell.router.state.uri.path, '/home');

    final mouse = await _startMouse(tester);
    await _moveMouse(
      tester,
      mouse,
      tester.getCenter(find.byKey(const ValueKey('sidebar-item-projects'))),
    );

    await tester.tap(find.byKey(const ValueKey('sidebar-item-projects')));
    await tester.pumpAndSettle();

    expect(shell.router.state.uri.path, '/projects');
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('sidebar-item-projects')))
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('sidebar-item-home')))
          .selected,
      isFalse,
    );
    expect(
      _surfaceDecoration(tester, 'sidebar-surface-projects').color,
      AppColors.light.primary.withValues(alpha: 0.12),
    );

    await tester.tap(find.byKey(const ValueKey('sidebar-item-home')));
    await tester.pumpAndSettle();
    expect(shell.router.state.uri.path, '/home');
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('sidebar-item-home')))
          .selected,
      isTrue,
    );
  });

  testWidgets('en móvil no se muestra el menú lateral con hover', (
    tester,
  ) async {
    await _pumpShell(tester, size: const Size(390, 844));

    expect(find.byKey(const ValueKey('mobile-nav-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-surface-home')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-item-projects')), findsNothing);
    expect(find.byKey(const ValueKey('utility-surface-search')), findsNothing);

    await tester.tap(find.byTooltip('Abrir menú'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-item-agenda')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sidebar-item-agenda')).evaluate().length,
      1,
    );
  });
}
