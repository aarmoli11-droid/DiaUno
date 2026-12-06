import 'package:diauno/core/config/env.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Env', () {
    test('acepta publishable key o anon key como clave efectiva', () {
      final expected = Env.supabaseUrl.isNotEmpty && Env.apiKey.isNotEmpty;
      expect(Env.isConfigured, expected);
      expect(Env.missingVariables.isEmpty, expected);
    });

    test('el mensaje nombra la variable de URL ausente', () {
      final message = Env.messageForMissing(['SUPABASE_URL']);
      expect(message, contains('SUPABASE_URL'));
      expect(message, contains('--dart-define-from-file=.env.local'));
    });

    test('el mensaje acepta cualquiera de las dos claves públicas', () {
      final message = Env.messageForMissing([
        'SUPABASE_PUBLISHABLE_KEY o SUPABASE_ANON_KEY',
      ]);
      expect(message, contains('SUPABASE_PUBLISHABLE_KEY'));
      expect(message, contains('SUPABASE_ANON_KEY'));
      expect(message, isNot(contains('service_role')));
    });

    test('sin variables ausentes no se muestra mensaje', () {
      expect(Env.messageForMissing(const []), isEmpty);
    });

    test('el mensaje de la app coincide con las variables ausentes', () {
      expect(
        Env.configurationMessage,
        Env.messageForMissing(Env.missingVariables),
      );
    });

    test('en móvil el callback conserva el esquema de la app', () {
      expect(Env.mobileAuthRedirectUrl, 'diauno://auth/recovery');
      expect(
        Env.authRedirectUrlFor(
          isWeb: false,
          baseUri: Uri.parse('https://flutter1-b1fc8--visual-fixes.web.app'),
        ),
        'diauno://auth/recovery',
      );
    });

    test('en web el callback usa el origen del despliegue', () {
      expect(
        Env.authRedirectUrlFor(
          isWeb: true,
          baseUri: Uri.parse(
            'https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app/auth/login',
          ),
        ),
        'https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app',
      );
    });

    test('el getter resuelve el redirect de la plataforma actual', () {
      expect(
        Env.authRedirectUrl,
        kIsWeb ? Uri.base.origin : Env.mobileAuthRedirectUrl,
      );
    });
  });
}
