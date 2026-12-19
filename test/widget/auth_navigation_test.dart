import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/data/local_store.dart';
import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/router/app_router.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/auth/data/auth_repository.dart';
import 'package:diauno/features/finance/application/finance_controller.dart';
import 'package:diauno/features/finance/domain/finance.dart';
import 'package:diauno/features/finance/presentation/finance_screens.dart';
import 'package:diauno/features/home/application/home_controller.dart';

/// Repositorio falso: nunca toca la red. Mantiene coherentes el getter de
/// sesión que lee el router y el stream que alimenta los providers de Riverpod.
class FakeAuthRepository extends AuthRepository {
  FakeAuthRepository()
    : _testSession = Session.fromJson({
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
      // El repo falso anula todos los miembros que usan el cliente. El
      // `autoRefreshToken: false` evita el temporizador periódico de GoTrue.
      super(
        SupabaseClient(
          'http://127.0.0.1:54321',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  final Session _testSession;
  final StreamController<AuthState> _authController =
      StreamController<AuthState>.broadcast();

  Session? _session;
  Future<User> Function()? _signInOverride;
  Future<void> Function()? _signOutOverride;

  int signInCalls = 0;
  int signUpCalls = 0;
  int signOutCalls = 0;
  int resetCalls = 0;
  int updateCalls = 0;
  String? lastSignInPassword;
  String? lastSignUpPassword;
  String? lastUpdatedPassword;

  @override
  Session? get currentSession => _session;

  @override
  User? get currentUser => _session?.user;

  @override
  Stream<AuthState> get authState => _authController.stream;

  User get testUser => _testSession.user;

  void emit(AuthState state) => _authController.add(state);

  set signedIn(bool value) {
    _session = value ? _testSession : null;
    emit(
      AuthState(
        value ? AuthChangeEvent.signedIn : AuthChangeEvent.signedOut,
        _session,
      ),
    );
  }

  void holdSignInWith(Future<User> Function() callback) =>
      _signInOverride = callback;

  void holdSignOutWith(Future<void> Function() callback) =>
      _signOutOverride = callback;

  @override
  Future<User> signIn({required String email, required String password}) {
    signInCalls++;
    lastSignInPassword = password;
    final override = _signInOverride;
    if (override != null) return override();
    signedIn = true;
    return Future.value(testUser);
  }

  @override
  Future<User?> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    signUpCalls++;
    lastSignUpPassword = password;
    return testUser;
  }

  @override
  Future<void> signOut() {
    signOutCalls++;
    final override = _signOutOverride;
    if (override != null) return override();
    signedIn = false;
    return Future.value();
  }

  @override
  Future<void> resetPassword(String email) async {
    resetCalls++;
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    updateCalls++;
    lastUpdatedPassword = newPassword;
    // El SDK real emite `userUpdated` al guardar la contraseña; el router lo
    // usa para abandonar el estado de recuperación.
    emit(const AuthState(AuthChangeEvent.userUpdated, null));
  }

  Future<void> dispose() => _authController.close();
}

class _Harness {
  _Harness(this.container, this.router, this.repo);

  final ProviderContainer container;
  final GoRouter router;
  final FakeAuthRepository repo;
}

Future<_Harness> _pumpApp(
  WidgetTester tester, {
  FakeAuthRepository? repository,
  List<Override> overrides = const [],
}) async {
  final repo = repository ?? FakeAuthRepository();
  addTearDown(repo.dispose);

  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
      connectivityProvider.overrideWith((ref) async* {
        yield true;
      }),
      localStoreProvider.overrideWith((ref) async => LocalStore()),
      homeDataProvider.overrideWith(
        (ref) async => HomeData(
          projects: const [],
          todayTasks: const [],
          upcomingTasks: const [],
          events: const [],
          upcomingPayments: const [],
          gardenEvents: const [],
        ),
      ),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);

  // Equivale a los `ref.watch` de DiaUnoApp: sin una suscripción real los
  // StreamProvider de Riverpod 3 permanecen en AsyncLoading y no propagan
  // eventos al router.
  addTearDown(container.listen(authEventProvider, (_, _) {}).close);
  addTearDown(container.listen(authSessionProvider, (_, _) {}).close);

  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();

  // Fuerza la suscripción del controlador sticky antes de emitir eventos.
  container.read(passwordRecoveryProvider);
  return _Harness(container, router, repo);
}

Future<void> _enterCredentials(
  WidgetTester tester, {
  String email = 'prueba@diauno.test',
  String password = 'clave123456',
}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), email);
  await tester.enterText(fields.at(1), password);
  await tester.pump();
}

EditableText _editableTextIn(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );

Finder _eyeButtonIn(Finder field) =>
    find.descendant(of: field, matching: find.byType(IconButton));

Icon _eyeIconIn(WidgetTester tester, Finder field) => tester.widget<Icon>(
  find.descendant(of: _eyeButtonIn(field), matching: find.byType(Icon)),
);

void _expectEyeInsideField(WidgetTester tester, Finder field) {
  final fieldRect = tester.getRect(field);
  final editableRect = tester.getRect(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
  final buttonFinder = _eyeButtonIn(field);
  expect(buttonFinder, findsOneWidget);
  final buttonRect = tester.getRect(buttonFinder);
  expect(buttonRect.left, greaterThanOrEqualTo(fieldRect.left - 0.01));
  expect(buttonRect.right, lessThanOrEqualTo(fieldRect.right + 0.01));
  expect(buttonRect.top, greaterThanOrEqualTo(fieldRect.top - 0.01));
  expect(buttonRect.bottom, lessThanOrEqualTo(fieldRect.bottom + 0.01));
  expect(
    buttonRect.left,
    greaterThan(editableRect.center.dx),
    reason: 'el ojo debe quedar a la derecha del área de texto',
  );
  expect(
    buttonRect.center.dy,
    closeTo(fieldRect.center.dy, 1),
    reason: 'el ojo debe quedar centrado verticalmente dentro del campo',
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
  });

  testWidgets('1. el botón Iniciar sesión abre el formulario de acceso', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    expect(find.text('Iniciar sesión'), findsOneWidget);

    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/login');
    expect(find.text('Bienvenido de nuevo'), findsOneWidget);
    expect(find.text('Olvidé mi contraseña'), findsOneWidget);
  });

  testWidgets('2. el botón Crear cuenta abre el formulario de registro', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    expect(find.text('Crear cuenta'), findsOneWidget);

    await tester.tap(find.text('Crear cuenta'));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/register');
    expect(find.text('Crea tu espacio'), findsOneWidget);
    expect(find.text('Nombre visible'), findsOneWidget);
  });

  testWidgets('3. desde el login se vuelve a la bienvenida', (tester) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/welcome');
    expect(
      find.text('Organiza tus proyectos, tu tiempo y tu día.'),
      findsOneWidget,
    );
  });

  testWidgets('4. desde el registro se vuelve a la bienvenida', (tester) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Crear cuenta'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/welcome');
    expect(find.text('Crear cuenta'), findsOneWidget);
  });

  testWidgets('5. desde el login se abre el registro', (tester) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Crear una cuenta'));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/register');
    expect(find.text('Crea tu espacio'), findsOneWidget);
  });

  testWidgets('6. desde el registro se abre el login', (tester) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Crear cuenta'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ya tengo cuenta'));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/login');
    expect(find.text('Bienvenido de nuevo'), findsOneWidget);
  });

  testWidgets('7. los campos vacíos muestran validación y no envían', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Introduce un correo válido'), findsOneWidget);
    expect(find.text('Mínimo 6 caracteres'), findsOneWidget);
    expect(h.repo.signInCalls, 0);
  });

  testWidgets('8. un correo sin formato válido bloquea el envío', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    await _enterCredentials(tester, email: 'correo-sin-arroba');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Introduce un correo válido'), findsOneWidget);
    expect(h.repo.signInCalls, 0);
  });

  testWidgets('9. contraseñas distintas muestran el error en recuperación', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    h.repo.emit(const AuthState(AuthChangeEvent.passwordRecovery, null));
    await tester.pumpAndSettle();
    expect(h.router.state.uri.path, '/auth/new-password');

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'clave123456');
    await tester.enterText(fields.at(1), 'clave654321');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Las contraseñas no coinciden'), findsOneWidget);
    expect(h.repo.updateCalls, 0);
  });

  testWidgets('10. Olvidé mi contraseña abre el formulario de recuperación', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Olvidé mi contraseña'));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/reset');
    expect(find.text('Recuperar acceso'), findsOneWidget);
  });

  testWidgets(
    '11. el estado de carga deshabilita Continuar y evita duplicados',
    (tester) async {
      final completer = Completer<User>();
      final repo = FakeAuthRepository();
      repo.holdSignInWith(() async {
        await completer.future;
        repo.signedIn = true;
        return repo.testUser;
      });
      final h = await _pumpApp(tester, repository: repo);
      await tester.tap(find.text('Iniciar sesión'));
      await tester.pumpAndSettle();
      await _enterCredentials(tester);

      await tester.tap(find.text('Continuar'));
      await tester.pump();

      expect(repo.signInCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final button = find.byType(FilledButton);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);

      await tester.tap(button);
      await tester.pump();
      expect(repo.signInCalls, 1);

      completer.complete(repo.testUser);
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/home');
    },
  );

  testWidgets('12. un inicio de sesión correcto lleva al inicio protegido', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    await tester.tap(find.text('Iniciar sesión'));
    await tester.pumpAndSettle();
    await _enterCredentials(tester);

    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(h.repo.signInCalls, 1);
    expect(h.router.state.uri.path, '/home');
    expect(find.text('Hola, Prueba'), findsOneWidget);
  });

  testWidgets('13. cerrar sesión devuelve a una pantalla pública', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    h.repo.signedIn = true;
    await tester.pumpAndSettle();
    expect(h.router.state.uri.path, '/home');

    await h.container.read(authActionsProvider.notifier).signOut();
    await tester.pumpAndSettle();

    expect(h.repo.signOutCalls, 1);
    expect(h.router.state.uri.path, '/auth/welcome');
    expect(find.text('Iniciar sesión'), findsOneWidget);
  });

  testWidgets(
    '17. la ruta de nueva suscripción no se confunde con la de edición',
    (tester) async {
      final h = await _pumpApp(
        tester,
        overrides: [
          subscriptionsProvider.overrideWith(
            (ref) async => const <Subscription>[],
          ),
        ],
      );
      h.repo.signedIn = true;
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/home');

      h.router.go('/shared/subscriptions/new');
      await tester.pumpAndSettle();

      expect(h.router.state.uri.path, '/shared/subscriptions/new');
      expect(find.text('Nueva suscripción'), findsOneWidget);
      expect(find.text('Editar suscripción'), findsNothing);
      final screen = tester.widget<SubscriptionFormScreen>(
        find.byType(SubscriptionFormScreen),
      );
      expect(screen.subscriptionId, isNull);
    },
  );

  testWidgets('14. la recuperación conserva su ruta especial', (tester) async {
    final h = await _pumpApp(tester);
    h.repo.emit(const AuthState(AuthChangeEvent.passwordRecovery, null));
    await tester.pumpAndSettle();

    expect(h.router.state.uri.path, '/auth/new-password');
    expect(
      find.text(
        'El enlace de recuperación es válido. Elige una contraseña nueva.',
      ),
      findsOneWidget,
    );
    expect(find.text('Repite la contraseña'), findsOneWidget);

    // Un evento posterior de sesión no debe sacar al usuario del formulario.
    h.repo.signedIn = true;
    await tester.pumpAndSettle();
    expect(h.router.state.uri.path, '/auth/new-password');
  });

  testWidgets(
    '15. la recuperación no confirma que el correo se haya entregado',
    (tester) async {
      final h = await _pumpApp(tester);
      await tester.tap(find.text('Iniciar sesión'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Olvidé mi contraseña'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), 'prueba@diauno.test');
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();

      expect(h.repo.resetCalls, 1);
      expect(
        find.text(
          'Si el correo está registrado, recibirás un enlace para elegir '
          'una contraseña nueva.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Enlace enviado'), findsNothing);
    },
  );

  testWidgets('16. el flujo móvil de recuperación guarda la nueva contraseña', (
    tester,
  ) async {
    final h = await _pumpApp(tester);
    h.repo.emit(const AuthState(AuthChangeEvent.passwordRecovery, null));
    await tester.pumpAndSettle();
    expect(h.router.state.uri.path, '/auth/new-password');

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'clave123456');
    await tester.enterText(fields.at(1), 'clave123456');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();

    expect(h.repo.updateCalls, 1);
    expect(h.repo.signOutCalls, 1);
    expect(h.router.state.uri.path, '/auth/login');
  });

  group('visibilidad de contraseña en autenticación', () {
    Future<void> verifyLoginToggle(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final semantics = tester.ensureSemantics();

      final h = await _pumpApp(tester);
      await tester.tap(find.text('Iniciar sesión'));
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/auth/login');

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(2));
      final emailField = fields.at(0);
      final passwordField = fields.at(1);

      expect(_editableTextIn(tester, emailField).obscureText, isFalse);
      expect(_editableTextIn(tester, passwordField).obscureText, isTrue);
      expect(
        find.descendant(of: emailField, matching: find.byType(IconButton)),
        findsNothing,
        reason: 'el correo no debe recibir icono de visibilidad',
      );
      expect(
        find.descendant(
          of: emailField,
          matching: find.byIcon(Icons.visibility),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: emailField,
          matching: find.byIcon(Icons.visibility_off),
        ),
        findsNothing,
      );
      expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
      expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);
      expect(_eyeIconIn(tester, passwordField).icon, Icons.visibility);
      expect(
        _eyeIconIn(tester, passwordField).semanticLabel,
        'Mostrar contraseña',
      );
      expect(
        tester.widget<IconButton>(_eyeButtonIn(passwordField)).tooltip,
        'Mostrar contraseña',
      );
      _expectEyeInsideField(tester, passwordField);
      expect(
        tester.getRect(passwordField).size,
        tester.getRect(emailField).size,
        reason: 'la contraseña conserva la altura y el ancho del formulario',
      );

      const secret = 'clave123456';
      await tester.enterText(passwordField, secret);
      await tester.pump();
      expect(_editableTextIn(tester, passwordField).controller.text, secret);
      expect(_editableTextIn(tester, passwordField).obscureText, isTrue);

      final fieldRect = tester.getRect(passwordField);
      final editableFinder = find.descendant(
        of: passwordField,
        matching: find.byType(EditableText),
      );
      final editableRect = tester.getRect(editableFinder);
      final eyeRect = tester.getRect(_eyeButtonIn(passwordField));

      await tester.tap(_eyeButtonIn(passwordField));
      await tester.pumpAndSettle();
      expect(_editableTextIn(tester, passwordField).obscureText, isFalse);
      expect(_eyeIconIn(tester, passwordField).icon, Icons.visibility_off);
      expect(
        _eyeIconIn(tester, passwordField).semanticLabel,
        'Ocultar contraseña',
      );
      expect(
        tester.widget<IconButton>(_eyeButtonIn(passwordField)).tooltip,
        'Ocultar contraseña',
      );
      expect(find.bySemanticsLabel('Ocultar contraseña'), findsOneWidget);
      expect(find.bySemanticsLabel('Mostrar contraseña'), findsNothing);
      expect(_editableTextIn(tester, passwordField).controller.text, secret);
      expect(
        tester.getRect(passwordField),
        fieldRect,
        reason: 'mostrar la contraseña no cambia el tamaño del campo',
      );
      expect(
        tester.getRect(editableFinder),
        editableRect,
        reason: 'mostrar la contraseña no desplaza el texto',
      );
      expect(tester.getRect(_eyeButtonIn(passwordField)), eyeRect);
      _expectEyeInsideField(tester, passwordField);

      await tester.tap(_eyeButtonIn(passwordField));
      await tester.pumpAndSettle();
      expect(_editableTextIn(tester, passwordField).obscureText, isTrue);
      expect(_eyeIconIn(tester, passwordField).icon, Icons.visibility);
      expect(
        _eyeIconIn(tester, passwordField).semanticLabel,
        'Mostrar contraseña',
      );
      expect(
        tester.widget<IconButton>(_eyeButtonIn(passwordField)).tooltip,
        'Mostrar contraseña',
      );
      expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
      expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);
      expect(_editableTextIn(tester, passwordField).controller.text, secret);
      expect(tester.getRect(passwordField), fieldRect);
      expect(tester.getRect(editableFinder), editableRect);
      expect(tester.getRect(_eyeButtonIn(passwordField)), eyeRect);

      await tester.enterText(emailField, 'correo-sin-arroba');
      await tester.enterText(passwordField, '123');
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(find.text('Introduce un correo válido'), findsOneWidget);
      expect(find.text('Mínimo 6 caracteres'), findsOneWidget);
      expect(h.repo.signInCalls, 0);

      await tester.enterText(emailField, 'prueba@diauno.test');
      await tester.enterText(passwordField, secret);
      await tester.tap(_eyeButtonIn(passwordField));
      await tester.pump();
      expect(_editableTextIn(tester, passwordField).obscureText, isFalse);
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(h.repo.signInCalls, 1);
      expect(h.repo.lastSignInPassword, secret);
      expect(h.router.state.uri.path, '/home');
      expect(tester.takeException(), isNull);
      semantics.dispose();
    }

    testWidgets(
      'login en móvil: inicia oculta, muestra, oculta y conserva texto y layout',
      (tester) async {
        await verifyLoginToggle(tester, const Size(390, 844));
      },
    );

    testWidgets(
      'login en escritorio: inicia oculta, muestra, oculta y conserva texto y layout',
      (tester) async {
        await verifyLoginToggle(tester, const Size(1200, 900));
      },
    );

    testWidgets(
      'registro: el ojo solo está en contraseña, alterna y la validación sigue activa',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await _pumpApp(tester);
        await tester.tap(find.text('Crear cuenta'));
        await tester.pumpAndSettle();
        expect(h.router.state.uri.path, '/auth/register');

        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(3));
        final nameField = fields.at(0);
        final emailField = fields.at(1);
        final passwordField = fields.at(2);

        for (final other in [nameField, emailField]) {
          expect(
            find.descendant(of: other, matching: find.byType(IconButton)),
            findsNothing,
          );
          expect(
            find.descendant(of: other, matching: find.byIcon(Icons.visibility)),
            findsNothing,
          );
          expect(
            find.descendant(
              of: other,
              matching: find.byIcon(Icons.visibility_off),
            ),
            findsNothing,
          );
        }
        expect(_editableTextIn(tester, passwordField).obscureText, isTrue);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);
        _expectEyeInsideField(tester, passwordField);
        expect(
          tester.getRect(passwordField).size,
          tester.getRect(emailField).size,
          reason: 'la contraseña conserva la altura y el ancho del formulario',
        );

        const secret = 'secreta123';
        await tester.enterText(nameField, 'Ana');
        await tester.enterText(emailField, 'ana@diauno.test');
        await tester.enterText(passwordField, secret);
        await tester.pump();

        final fieldRect = tester.getRect(passwordField);
        final editableFinder = find.descendant(
          of: passwordField,
          matching: find.byType(EditableText),
        );
        final editableRect = tester.getRect(editableFinder);

        await tester.tap(_eyeButtonIn(passwordField));
        await tester.pumpAndSettle();
        expect(_editableTextIn(tester, passwordField).obscureText, isFalse);
        expect(_eyeIconIn(tester, passwordField).icon, Icons.visibility_off);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsOneWidget);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsNothing);
        expect(_editableTextIn(tester, passwordField).controller.text, secret);
        expect(tester.getRect(passwordField), fieldRect);
        expect(tester.getRect(editableFinder), editableRect);

        await tester.tap(_eyeButtonIn(passwordField));
        await tester.pumpAndSettle();
        expect(_editableTextIn(tester, passwordField).obscureText, isTrue);
        expect(_eyeIconIn(tester, passwordField).icon, Icons.visibility);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);
        expect(_editableTextIn(tester, passwordField).controller.text, secret);
        expect(tester.getRect(passwordField), fieldRect);
        expect(tester.getRect(editableFinder), editableRect);

        await tester.enterText(nameField, '');
        await tester.enterText(emailField, 'correo-sin-arroba');
        await tester.enterText(passwordField, '123');
        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(find.text('Escribe tu nombre'), findsOneWidget);
        expect(find.text('Introduce un correo válido'), findsOneWidget);
        expect(find.text('Mínimo 6 caracteres'), findsOneWidget);
        expect(h.repo.signUpCalls, 0);

        await tester.enterText(nameField, 'Ana');
        await tester.enterText(emailField, 'ana@diauno.test');
        await tester.enterText(passwordField, secret);
        await tester.tap(_eyeButtonIn(passwordField));
        await tester.pump();
        expect(_editableTextIn(tester, passwordField).obscureText, isFalse);
        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(h.repo.signUpCalls, 1);
        expect(h.repo.lastSignUpPassword, secret);
        expect(
          find.text(
            'Revisa tu correo para confirmar la cuenta. Después podrás iniciar sesión.',
          ),
          findsOneWidget,
        );
        expect(h.router.state.uri.path, '/auth/register');
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );

    testWidgets(
      'nueva contraseña: los dos campos alternan su estado de forma independiente y validan',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await _pumpApp(tester);
        h.repo.emit(const AuthState(AuthChangeEvent.passwordRecovery, null));
        await tester.pumpAndSettle();
        expect(h.router.state.uri.path, '/auth/new-password');

        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(2));
        final firstField = fields.at(0);
        final secondField = fields.at(1);

        expect(_editableTextIn(tester, firstField).obscureText, isTrue);
        expect(_editableTextIn(tester, secondField).obscureText, isTrue);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsNWidgets(2));
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);
        _expectEyeInsideField(tester, firstField);
        _expectEyeInsideField(tester, secondField);
        expect(
          tester.getRect(firstField).size,
          tester.getRect(secondField).size,
        );
        expect(find.byIcon(Icons.visibility), findsNWidgets(2));
        expect(find.byIcon(Icons.visibility_off), findsNothing);

        const firstValue = 'clave123456';
        const secondValue = 'clave654321';
        await tester.enterText(firstField, firstValue);
        await tester.enterText(secondField, secondValue);
        await tester.pump();

        final firstRect = tester.getRect(firstField);
        final secondRect = tester.getRect(secondField);
        final firstEditableFinder = find.descendant(
          of: firstField,
          matching: find.byType(EditableText),
        );
        final secondEditableFinder = find.descendant(
          of: secondField,
          matching: find.byType(EditableText),
        );
        final firstEditableRect = tester.getRect(firstEditableFinder);
        final secondEditableRect = tester.getRect(secondEditableFinder);

        await tester.tap(_eyeButtonIn(firstField));
        await tester.pumpAndSettle();
        expect(_editableTextIn(tester, firstField).obscureText, isFalse);
        expect(_editableTextIn(tester, secondField).obscureText, isTrue);
        expect(_eyeIconIn(tester, firstField).icon, Icons.visibility_off);
        expect(_eyeIconIn(tester, secondField).icon, Icons.visibility);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsOneWidget);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
        expect(_editableTextIn(tester, firstField).controller.text, firstValue);
        expect(
          _editableTextIn(tester, secondField).controller.text,
          secondValue,
        );
        expect(tester.getRect(firstField), firstRect);
        expect(tester.getRect(secondField), secondRect);
        expect(tester.getRect(firstEditableFinder), firstEditableRect);
        expect(tester.getRect(secondEditableFinder), secondEditableRect);

        await tester.tap(_eyeButtonIn(secondField));
        await tester.pumpAndSettle();
        expect(_editableTextIn(tester, firstField).obscureText, isFalse);
        expect(_editableTextIn(tester, secondField).obscureText, isFalse);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsNWidgets(2));
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsNothing);
        expect(
          _editableTextIn(tester, secondField).controller.text,
          secondValue,
        );

        await tester.tap(_eyeButtonIn(firstField));
        await tester.pumpAndSettle();
        expect(_editableTextIn(tester, firstField).obscureText, isTrue);
        expect(_editableTextIn(tester, secondField).obscureText, isFalse);
        expect(_eyeIconIn(tester, firstField).icon, Icons.visibility);
        expect(_eyeIconIn(tester, secondField).icon, Icons.visibility_off);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsOneWidget);
        expect(_editableTextIn(tester, firstField).controller.text, firstValue);
        expect(
          _editableTextIn(tester, secondField).controller.text,
          secondValue,
        );

        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(find.text('Las contraseñas no coinciden'), findsOneWidget);
        expect(h.repo.updateCalls, 0);

        await tester.enterText(secondField, firstValue);
        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(h.repo.updateCalls, 1);
        expect(h.repo.lastUpdatedPassword, firstValue);
        expect(h.router.state.uri.path, '/auth/login');
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );

    testWidgets(
      'recuperar acceso: el campo de correo no recibe icono de visibilidad',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await _pumpApp(tester);
        await tester.tap(find.text('Iniciar sesión'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Olvidé mi contraseña'));
        await tester.pumpAndSettle();
        expect(h.router.state.uri.path, '/auth/reset');

        final emailField = find.byType(TextFormField);
        expect(emailField, findsOneWidget);
        expect(
          find.descendant(of: emailField, matching: find.byType(IconButton)),
          findsNothing,
        );
        expect(find.byIcon(Icons.visibility), findsNothing);
        expect(find.byIcon(Icons.visibility_off), findsNothing);
        expect(find.bySemanticsLabel('Mostrar contraseña'), findsNothing);
        expect(find.bySemanticsLabel('Ocultar contraseña'), findsNothing);

        await tester.enterText(emailField, 'prueba@diauno.test');
        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(h.repo.resetCalls, 1);
        expect(
          find.text(
            'Si el correo está registrado, recibirás un enlace para elegir '
            'una contraseña nueva.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  });
}
