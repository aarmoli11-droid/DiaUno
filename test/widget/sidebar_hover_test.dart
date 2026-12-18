import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

BoxDecoration _renderedDecoration(WidgetTester tester, String key) {
  final surface = find.byKey(ValueKey(key));
  final box = find.descendant(of: surface, matching: find.byType(DecoratedBox));
  return tester.widget<DecoratedBox>(box.first).decoration as BoxDecoration;
}

Color _borderColor(BoxDecoration decoration) =>
    (decoration.border! as Border).top.color;

Color _invisibleBorder(Palette p) => p.primary.withValues(alpha: 0);

Color _selectedBackground(Palette p) =>
    Color.alphaBlend(p.primary.withValues(alpha: 0.12), p.surface);

List<BoxShadow> _shadows(BoxDecoration decoration) =>
    decoration.boxShadow ?? const <BoxShadow>[];

void _expectSingleVisualLayer(WidgetTester tester, String itemKey) {
  final ink = tester.widget<InkWell>(find.byKey(ValueKey(itemKey)));
  expect(ink.hoverColor, Colors.transparent);
  expect(ink.focusColor, Colors.transparent);
  expect(ink.splashColor, Colors.transparent);
  expect(ink.highlightColor, Colors.transparent);
  expect(ink.splashFactory, same(NoSplash.splashFactory));
  expect(
    find.descendant(
      of: find.byKey(ValueKey(itemKey)),
      matching: find.byType(ListTile),
    ),
    findsNothing,
  );
  final material = tester.widget<Material>(
    find
        .ancestor(
          of: find.byKey(ValueKey(itemKey)),
          matching: find.byType(Material),
        )
        .first,
  );
  expect(material.color, Colors.transparent);
}

FocusNode _focusNodeOf(WidgetTester tester, String itemKey) {
  final label = find
      .descendant(
        of: find.byKey(ValueKey(itemKey)),
        matching: find.byType(Text),
      )
      .first;
  return Focus.of(tester.element(label));
}

bool _semanticsSelected(WidgetTester tester, String itemKey) {
  final semantics = tester.widgetList<Semantics>(
    find.descendant(
      of: find.byKey(ValueKey(itemKey)),
      matching: find.byType(Semantics),
    ),
  );
  return semantics.any((widget) => widget.properties.selected == true);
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
      final surfaceFinder = find.byKey(
        const ValueKey('sidebar-surface-projects'),
      );
      final itemFinder = find.byKey(const ValueKey('sidebar-item-projects'));
      expect(surfaceFinder, findsOneWidget);

      final animated = tester.widget<AnimatedContainer>(surfaceFinder);
      expect(animated.duration, const Duration(milliseconds: 140));
      expect(animated.curve, Curves.easeOut);
      expect(animated.constraints, isNull);
      expect(animated.padding, isNull);
      expect(animated.margin, isNull);
      expect(animated.transform, isNull);
      _expectSingleVisualLayer(tester, 'sidebar-item-projects');

      final idle = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(idle.color, p.surface);
      expect(_borderColor(idle), _invisibleBorder(p));
      expect(_shadows(idle), isEmpty);

      final iconFinder = find.descendant(
        of: itemFinder,
        matching: find.byType(Icon),
      );
      final textFinder = find.descendant(
        of: itemFinder,
        matching: find.byType(Text),
      );
      final iconColor = tester.widget<Icon>(iconFinder).color;
      final textColor = tester.widget<Text>(textFinder).style?.color;
      expect(iconColor, p.textSecondary);
      expect(textColor, p.text);
      final rectBefore = tester.getRect(surfaceFinder);

      final mouse = await _startMouse(tester);
      await _moveMouse(tester, mouse, tester.getCenter(itemFinder));

      final hovered = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(hovered.color, p.surfaceMuted);
      expect(hovered.color, isNot(p.background));
      expect(hovered.color, isNot(p.surface));
      expect(_borderColor(hovered), _invisibleBorder(p));
      expect(_shadows(hovered), isEmpty);
      expect(tester.getRect(surfaceFinder), rectBefore);
      expect(tester.getSize(surfaceFinder), rectBefore.size);
      expect(tester.widget<Icon>(iconFinder).color, iconColor);
      expect(tester.widget<Text>(textFinder).style?.color, textColor);

      await _moveMouse(tester, mouse, const Offset(1100, 600));

      final exited = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(exited.color, p.surface);
      expect(_borderColor(exited), _invisibleBorder(p));
      expect(_shadows(exited), isEmpty);
      expect(tester.getRect(surfaceFinder), rectBefore);
    },
  );

  testWidgets(
    'la transición del hover interpola solo color opaco sin saltos ni capas',
    (tester) async {
      await _pumpShell(tester, size: const Size(1280, 900));
      final p = AppColors.light;
      final surfaceFinder = find.byKey(
        const ValueKey('sidebar-surface-projects'),
      );
      final itemFinder = find.byKey(const ValueKey('sidebar-item-projects'));
      final rectBefore = tester.getRect(surfaceFinder);
      final idleLum = p.surface.computeLuminance();
      final hoverLum = p.surfaceMuted.computeLuminance();
      final low = hoverLum < idleLum ? hoverLum : idleLum;
      final high = hoverLum > idleLum ? hoverLum : idleLum;

      final mouse = await _startMouse(tester);
      await mouse.moveTo(tester.getCenter(itemFinder));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));

      final entering = _renderedDecoration(tester, 'sidebar-surface-projects');
      final enteringColor = entering.color!;
      expect(enteringColor.a, 1.0);
      expect(
        enteringColor.computeLuminance(),
        greaterThanOrEqualTo(low - 0.0001),
      );
      expect(
        enteringColor.computeLuminance(),
        lessThanOrEqualTo(high + 0.0001),
      );
      expect(enteringColor, isNot(p.surface));
      expect(enteringColor, isNot(p.surfaceMuted));
      expect(_shadows(entering), isEmpty);
      expect(tester.getRect(surfaceFinder), rectBefore);

      await tester.pump(const Duration(milliseconds: 100));
      expect(
        _renderedDecoration(tester, 'sidebar-surface-projects').color,
        p.surfaceMuted,
      );

      await mouse.moveTo(const Offset(1100, 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));

      final exiting = _renderedDecoration(tester, 'sidebar-surface-projects');
      final exitingColor = exiting.color!;
      expect(exitingColor.a, 1.0);
      expect(
        exitingColor.computeLuminance(),
        greaterThanOrEqualTo(low - 0.0001),
      );
      expect(exitingColor.computeLuminance(), lessThanOrEqualTo(high + 0.0001));
      expect(exitingColor, isNot(p.surface));
      expect(exitingColor, isNot(p.surfaceMuted));
      expect(_shadows(exiting), isEmpty);
      expect(tester.getRect(surfaceFinder), rectBefore);
    },
  );

  testWidgets(
    'el elemento seleccionado tiene estilo propio y prevalece sobre el hover',
    (tester) async {
      await _pumpShell(tester, size: const Size(1280, 900));
      final p = AppColors.light;
      final homeSurface = find.byKey(const ValueKey('sidebar-surface-home'));
      final homeItem = find.byKey(const ValueKey('sidebar-item-home'));
      final projectsItem = find.byKey(const ValueKey('sidebar-item-projects'));

      expect(_semanticsSelected(tester, 'sidebar-item-home'), isTrue);
      expect(_semanticsSelected(tester, 'sidebar-item-projects'), isFalse);
      _expectSingleVisualLayer(tester, 'sidebar-item-home');
      _expectSingleVisualLayer(tester, 'sidebar-item-projects');

      final selected = _surfaceDecoration(tester, 'sidebar-surface-home');
      expect(selected.color, _selectedBackground(p));
      expect(_borderColor(selected), p.primary.withValues(alpha: 0.28));
      expect(_shadows(selected), isEmpty);
      final selectedRect = tester.getRect(homeSurface);
      final selectedIcon = tester
          .widget<Icon>(
            find.descendant(of: homeItem, matching: find.byType(Icon)),
          )
          .color;
      final selectedText = tester
          .widget<Text>(
            find.descendant(of: homeItem, matching: find.byType(Text)),
          )
          .style
          ?.color;
      expect(selectedIcon, p.primary);
      expect(selectedText, p.primary);

      final mouse = await _startMouse(tester);
      await _moveMouse(tester, mouse, tester.getCenter(homeItem));
      final selectedHovered = _surfaceDecoration(
        tester,
        'sidebar-surface-home',
      );
      expect(selectedHovered.color, _selectedBackground(p));
      expect(_borderColor(selectedHovered), p.primary.withValues(alpha: 0.28));
      expect(_shadows(selectedHovered), isEmpty);
      expect(tester.getRect(homeSurface), selectedRect);
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: homeItem, matching: find.byType(Icon)),
            )
            .color,
        selectedIcon,
      );

      await _moveMouse(tester, mouse, tester.getCenter(projectsItem));
      final hovered = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(hovered.color, p.surfaceMuted);
      expect(_borderColor(hovered), _invisibleBorder(p));
      expect(_shadows(hovered), isEmpty);
      expect(
        hovered.color,
        isNot(selectedHovered.color),
        reason: 'selección y hover deben distinguirse visualmente',
      );
      expect(_semanticsSelected(tester, 'sidebar-item-projects'), isFalse);
      expect(_semanticsSelected(tester, 'sidebar-item-home'), isTrue);
      expect(
        _shadows(_surfaceDecoration(tester, 'sidebar-surface-home')),
        isEmpty,
      );

      await _moveMouse(tester, mouse, const Offset(1100, 600));
      expect(
        _surfaceDecoration(tester, 'sidebar-surface-projects').color,
        p.surface,
      );
      expect(
        _surfaceDecoration(tester, 'sidebar-surface-home').color,
        _selectedBackground(p),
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
    expect(p.surfaceMuted, isNot(p.background));

    final selected = _surfaceDecoration(tester, 'sidebar-surface-home');
    expect(selected.color, _selectedBackground(p));
    expect(_borderColor(selected), p.primary.withValues(alpha: 0.28));
    expect(_shadows(selected), isEmpty);

    final mouse = await _startMouse(tester);
    final timeItem = find.byKey(const ValueKey('utility-item-time'));
    _expectSingleVisualLayer(tester, 'utility-item-time');
    final timeIcon = tester
        .widget<Icon>(
          find.descendant(of: timeItem, matching: find.byType(Icon)),
        )
        .color;
    final timeText = tester
        .widget<Text>(
          find.descendant(of: timeItem, matching: find.byType(Text)),
        )
        .style
        ?.color;
    expect(timeIcon, p.textSecondary);
    expect(timeText, p.textSecondary);
    final timeRect = tester.getRect(
      find.byKey(const ValueKey('utility-surface-time')),
    );

    await _moveMouse(tester, mouse, tester.getCenter(timeItem));
    final hovered = _surfaceDecoration(tester, 'utility-surface-time');
    expect(hovered.color, p.surfaceMuted);
    expect(_borderColor(hovered), _invisibleBorder(p));
    expect(_shadows(hovered), isEmpty);
    expect(
      tester.getRect(find.byKey(const ValueKey('utility-surface-time'))),
      timeRect,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: timeItem, matching: find.byType(Icon)),
          )
          .color,
      timeIcon,
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(of: timeItem, matching: find.byType(Text)),
          )
          .style
          ?.color,
      timeText,
    );

    // Las utilidades restantes existen sin sombras ni capas adicionales.
    for (final id in ['search', 'notifications', 'settings']) {
      expect(find.byKey(ValueKey('utility-surface-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('utility-item-$id')), findsOneWidget);
      _expectSingleVisualLayer(tester, 'utility-item-$id');
      expect(
        _shadows(_surfaceDecoration(tester, 'utility-surface-$id')),
        isEmpty,
      );
    }
    await _moveMouse(tester, mouse, const Offset(1100, 600));
    expect(_surfaceDecoration(tester, 'utility-surface-time').color, p.surface);
    expect(
      _surfaceDecoration(tester, 'utility-surface-time').color,
      isNot(p.surfaceMuted),
    );
  });

  testWidgets(
    'el foco de teclado se comunica con el borde y no añade relleno',
    (tester) async {
      await _pumpShell(tester, size: const Size(1280, 900));
      final p = AppColors.light;
      final projectsSurface = find.byKey(
        const ValueKey('sidebar-surface-projects'),
      );
      final homeSurface = find.byKey(const ValueKey('sidebar-surface-home'));
      final projectsRect = tester.getRect(projectsSurface);
      final homeRect = tester.getRect(homeSurface);

      final projectsNode = _focusNodeOf(tester, 'sidebar-item-projects');
      projectsNode.requestFocus();
      await tester.pumpAndSettle();
      expect(projectsNode.hasFocus, isTrue);
      _expectSingleVisualLayer(tester, 'sidebar-item-projects');

      final focused = _surfaceDecoration(tester, 'sidebar-surface-projects');
      expect(focused.color, p.surface);
      expect(
        _borderColor(focused),
        p.primary.withValues(alpha: 0.6),
        reason: 'el foco visible usa el borde primario',
      );
      expect(_shadows(focused), isEmpty);
      expect(tester.getRect(projectsSurface), projectsRect);

      final homeNode = _focusNodeOf(tester, 'sidebar-item-home');
      homeNode.requestFocus();
      await tester.pumpAndSettle();
      expect(homeNode.hasFocus, isTrue);
      expect(projectsNode.hasFocus, isFalse);
      final selectedFocused = _surfaceDecoration(
        tester,
        'sidebar-surface-home',
      );
      expect(selectedFocused.color, _selectedBackground(p));
      expect(_borderColor(selectedFocused), p.primary);
      expect(_shadows(selectedFocused), isEmpty);
      expect(tester.getRect(homeSurface), homeRect);
      expect(
        _surfaceDecoration(tester, 'sidebar-surface-projects').color,
        p.surface,
      );
      expect(
        _borderColor(_surfaceDecoration(tester, 'sidebar-surface-projects')),
        _invisibleBorder(p),
      );

      // Tab avanza al siguiente elemento del menú y mueve el foco visible.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(projectsNode.hasFocus, isTrue);
      expect(
        _borderColor(_surfaceDecoration(tester, 'sidebar-surface-projects')),
        p.primary.withValues(alpha: 0.6),
      );
      expect(
        _borderColor(_surfaceDecoration(tester, 'sidebar-surface-home')),
        p.primary.withValues(alpha: 0.28),
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(
        _borderColor(_surfaceDecoration(tester, 'sidebar-surface-projects')),
        _invisibleBorder(p),
      );
      expect(
        _borderColor(_surfaceDecoration(tester, 'sidebar-surface-home')),
        p.primary.withValues(alpha: 0.28),
      );
    },
  );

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
    expect(_semanticsSelected(tester, 'sidebar-item-projects'), isTrue);
    expect(_semanticsSelected(tester, 'sidebar-item-home'), isFalse);
    final projectsSelected = _surfaceDecoration(
      tester,
      'sidebar-surface-projects',
    );
    expect(projectsSelected.color, _selectedBackground(AppColors.light));
    expect(
      _borderColor(projectsSelected),
      AppColors.light.primary.withValues(alpha: 0.28),
    );
    expect(_shadows(projectsSelected), isEmpty);
    expect(
      _surfaceDecoration(tester, 'sidebar-surface-home').color,
      AppColors.light.surface,
    );

    await tester.tap(find.byKey(const ValueKey('sidebar-item-home')));
    await tester.pumpAndSettle();
    expect(shell.router.state.uri.path, '/home');
    expect(_semanticsSelected(tester, 'sidebar-item-home'), isTrue);
    expect(
      _surfaceDecoration(tester, 'sidebar-surface-home').color,
      _selectedBackground(AppColors.light),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'el acceso lateral a Tiempo conserva la ruta y muestra el mantenimiento',
    (tester) async {
      final shell = await _pumpShell(tester, size: const Size(1280, 900));

      await tester.tap(find.byKey(const ValueKey('utility-item-time')));
      await tester.pumpAndSettle();

      expect(shell.router.state.uri.path, '/time');
      expect(find.text('Tiempo'), findsOneWidget);
      expect(find.text('Temporizador'), findsOneWidget);
      expect(
        find.text(
          'El temporizador está temporalmente en mantenimiento. Estamos '
          'trabajando en esta funcionalidad para ofrecerte una mejor experiencia',
        ),
        findsOneWidget,
      );
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('en móvil no se muestra el menú lateral con hover', (
    tester,
  ) async {
    final shell = await _pumpShell(tester, size: const Size(390, 844));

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

    // En el Drawer también hay una sola superficie y desaparece al salir.
    final timeItem = find.byKey(const ValueKey('sidebar-item-time'));
    await tester.ensureVisible(timeItem);
    await tester.pumpAndSettle();
    _expectSingleVisualLayer(tester, 'sidebar-item-time');
    final surfaceFinder = find.byKey(const ValueKey('sidebar-surface-time'));
    final idleRect = tester.getRect(surfaceFinder);
    final idle = _surfaceDecoration(tester, 'sidebar-surface-time');
    expect(idle.color, AppColors.light.surface);
    expect(_shadows(idle), isEmpty);

    final mouse = await _startMouse(tester);
    await _moveMouse(tester, mouse, tester.getCenter(timeItem));
    final hovered = _surfaceDecoration(tester, 'sidebar-surface-time');
    expect(hovered.color, AppColors.light.surfaceMuted);
    expect(_borderColor(hovered), _invisibleBorder(AppColors.light));
    expect(_shadows(hovered), isEmpty);
    expect(tester.getRect(surfaceFinder), idleRect);

    await _moveMouse(tester, mouse, const Offset(4, 300));
    expect(
      _surfaceDecoration(tester, 'sidebar-surface-time').color,
      AppColors.light.surface,
    );
    expect(tester.takeException(), isNull);

    // El Drawer conserva el acceso a Tiempo en mantenimiento.
    await tester.tap(timeItem);
    await tester.pumpAndSettle();
    expect(shell.router.state.uri.path, '/time');
    expect(find.text('Temporizador'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
