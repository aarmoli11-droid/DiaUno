import 'package:flutter_test/flutter_test.dart';

import 'package:diauno/features/projects/domain/tool_url.dart';

void main() {
  group('ToolUrl', () {
    test('añade el esquema ausente', () {
      expect(ToolUrl.normalize('www.ejemplo.com'), 'https://www.ejemplo.com');
      expect(
        ToolUrl.normalize('ejemplo.com/tablero'),
        'https://ejemplo.com/tablero',
      );
    });

    test('conserva esquemas http/https y normaliza mayúsculas', () {
      final url = ToolUrl.normalize('HTTPS://EJEMPLO.COM/ruta');
      expect(url, isNotNull);
      expect(Uri.parse(url!).scheme, 'https');
      expect(ToolUrl.normalize('http://localhost:8080/x'), isNotNull);
    });

    test('rechaza esquemas no seguros y texto que no es una URL', () {
      for (final value in [
        '',
        '   ',
        'javascript:alert(1)',
        'ftp://ejemplo.com',
        'https://',
      ]) {
        expect(ToolUrl.normalize(value), isNull, reason: value);
      }
    });

    test('valida el nombre según el check de la base de datos', () {
      expect(ToolUrl.validateName('  Tablero  '), isNull);
      expect(ToolUrl.validateName('   '), 'Escribe un nombre.');
      expect(ToolUrl.validateName('x' * 101), contains('100 caracteres'));
    });
  });
}
