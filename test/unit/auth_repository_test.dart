import 'dart:convert';

import 'package:diauno/core/config/env.dart';
import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/features/auth/data/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _webRedirect = 'https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app';

SupabaseClient _clientWith(MockClient mockClient) {
  return SupabaseClient(
    'https://lschrymrgovuwmvxnnuu.supabase.co',
    'clave-publica-de-prueba',
    httpClient: mockClient,
    // El flujo implícito evita el almacenamiento PKCE en las pruebas.
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
  );
}

AuthRepository _repository(
  MockClient mockClient, {
  String redirect = _webRedirect,
}) {
  final client = _clientWith(mockClient);
  addTearDown(client.dispose);
  return AuthRepository(client, authRedirectUrl: redirect);
}

http.Response _apiError({
  required int status,
  required String code,
  required String message,
}) {
  return http.Response(
    jsonEncode({'code': code, 'msg': message}),
    status,
    headers: {
      'content-type': 'application/json',
      'x-supabase-api-version': '2024-01-01',
    },
  );
}

Matcher _authFailureWith(String message) {
  return throwsA(
    isA<AuthFailure>().having((failure) => failure.message, 'message', message),
  );
}

void main() {
  group('redirect de autenticación', () {
    test('signUp envía el redirect web configurado', () async {
      late Uri requested;
      final repository = _repository(
        MockClient((request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );

      await repository.signUp(
        email: 'prueba@diauno.test',
        password: 'clave123456',
        displayName: 'Prueba',
      );

      expect(requested.path, '/auth/v1/signup');
      expect(requested.queryParameters['redirect_to'], _webRedirect);
    });

    test('resetPassword envía el redirect web configurado', () async {
      late Uri requested;
      final repository = _repository(
        MockClient((request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );

      await repository.resetPassword('prueba@diauno.test');

      expect(requested.path, '/auth/v1/recover');
      expect(requested.queryParameters['redirect_to'], _webRedirect);
    });

    test('sin override usa el redirect móvil en la VM de pruebas', () async {
      late Uri requested;
      final client = _clientWith(
        MockClient((request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.dispose);

      await AuthRepository(client).resetPassword('prueba@diauno.test');

      expect(
        requested.queryParameters['redirect_to'],
        Env.mobileAuthRedirectUrl,
      );
    });
  });

  group('mensajes de error de autenticación', () {
    test(
      'over_email_send_rate_limit no se presenta como login bloqueado',
      () async {
        final repository = _repository(
          MockClient(
            (_) async => _apiError(
              status: 429,
              code: 'over_email_send_rate_limit',
              message: 'email rate limit exceeded',
            ),
          ),
        );

        await expectLater(
          repository.signUp(
            email: 'prueba@diauno.test',
            password: 'clave123456',
            displayName: 'Prueba',
          ),
          _authFailureWith(
            'No se pudo enviar el correo. Espera unos minutos antes de '
            'intentarlo de nuevo.',
          ),
        );
      },
    );

    test('over_request_rate_limit informa de demasiadas solicitudes', () async {
      final repository = _repository(
        MockClient(
          (_) async => _apiError(
            status: 429,
            code: 'over_request_rate_limit',
            message: 'request rate limit reached',
          ),
        ),
      );

      await expectLater(
        repository.signIn(email: 'prueba@diauno.test', password: 'clave123456'),
        _authFailureWith(
          'Demasiadas solicitudes. Espera un momento antes de intentarlo de '
          'nuevo.',
        ),
      );
    });

    test('invalid_credentials conserva el mensaje genérico', () async {
      final repository = _repository(
        MockClient(
          (_) async => _apiError(
            status: 400,
            code: 'invalid_credentials',
            message: 'Invalid login credentials',
          ),
        ),
      );

      await expectLater(
        repository.signIn(
          email: 'cuenta-inexistente@diauno.test',
          password: 'clave123456',
        ),
        _authFailureWith('Correo o contraseña incorrectos.'),
      );
    });

    test('resetPassword traduce el límite de envío de correos', () async {
      final repository = _repository(
        MockClient(
          (_) async => _apiError(
            status: 429,
            code: 'over_email_send_rate_limit',
            message: 'email rate limit exceeded',
          ),
        ),
      );

      await expectLater(
        repository.resetPassword('prueba@diauno.test'),
        _authFailureWith(
          'No se pudo enviar el correo. Espera unos minutos antes de '
          'intentarlo de nuevo.',
        ),
      );
    });
  });
}
