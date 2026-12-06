import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';

const _secret = 'service_role=SUPER_SECRETO_NO_MOSTRAR';

void main() {
  group('mapPostgrestError', () {
    test('violación de check de URL da un mensaje accionable', () {
      final failure = mapPostgrestError(
        PostgrestException(
          message:
              'new row violates check constraint "external_tools_url_check"',
          code: '23514',
          details: 'Failing row contains (url: www.ejemplo.com). $_secret',
          hint: _secret,
        ),
      );
      expect(failure, isA<ValidationFailure>());
      expect(failure.message, contains('https://'));
      expect(failure.code, '23514');
      expect(failure.toString(), isNot(contains('SUPER_SECRETO')));
      expect(failure.toString(), isNot(contains('www.ejemplo.com')));
    });

    test('violación de check de nombre explica el límite', () {
      final failure = mapPostgrestError(
        const PostgrestException(
          message: 'check constraint violates char_length(name)',
          code: '23514',
          details: 'name too long',
        ),
      );
      expect(failure.message, contains('100 caracteres'));
      expect(failure.code, '23514');
    });

    test('unicidad, permisos y no encontrado se distinguen', () {
      expect(
        mapPostgrestError(
          const PostgrestException(
            message: 'duplicate key value violates unique constraint',
            code: '23505',
            hint: _secret,
          ),
        ).message,
        'Ya existe un registro con esos datos.',
      );
      expect(
        mapPostgrestError(
          const PostgrestException(
            message: 'permission denied for table external_tools',
            code: '42501',
            details: _secret,
          ),
        ),
        isA<PermissionFailure>(),
      );
      expect(
        mapPostgrestError(
          const PostgrestException(
            message: 'JSON object requested',
            code: 'PGRST116',
          ),
        ),
        isA<NotFoundFailure>(),
      );
    });

    test('el mensaje genérico nunca filtra código, details ni hint', () {
      final failure = mapPostgrestError(
        PostgrestException(
          message: 'falló la operación $_secret',
          code: 'XX999',
          details: _secret,
          hint: _secret,
        ),
      );
      expect(
        failure.message,
        'No se pudo completar la operación. Inténtalo de nuevo.',
      );
      expect(failure.code, 'XX999');
      expect(failure.toString(), isNot(contains('SUPER_SECRETO')));
    });

    test('la ruta heredada de Exception conserva su mensaje seguro', () {
      expect(
        mapPostgrestError(
          Exception(
            'PostgrestException(message: Cannot coerce ... code: PGRST116)',
          ),
        ).message,
        'No se pudo completar la operación. Inténtalo de nuevo.',
      );
    });
  });
}
