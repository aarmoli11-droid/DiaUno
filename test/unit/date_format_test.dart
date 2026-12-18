import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(initializeApp);

  test('Inicio y Agenda pueden formatear fechas después del arranque', () {
    final date = Date(2026, 11, 20);

    expect(date.shortDate, isNotEmpty);
    expect(date.longDate, contains('2026'));
    expect(date.toDateTime().time, matches(RegExp(r'^\d{2}:\d{2}$')));
  });

  test(
    'guardar un proyecto convierte sus fechas a ISO sin depender del locale',
    () {
      final project = Project(
        id: '',
        ownerId: '',
        name: 'Proyecto de prueba',
        description: '',
        colorHex: '#2E6B4E',
        iconName: 'folder',
        status: 'active',
        startDate: DateTime(2026, 11, 20),
        endDate: DateTime(2026, 12, 31),
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 1),
      );

      final insert = project.toInsert('usuario-de-prueba');

      expect(insert['start_date'], '2026-11-20');
      expect(insert['end_date'], '2026-12-31');
    },
  );

  test('Date.tryParse rechaza fechas de calendario imposibles', () {
    expect(Date.tryParse('2026-02-30'), isNull);
    expect(Date.tryParse('2026-04-31'), isNull);
    expect(Date.tryParse('2025-02-29'), isNull);
    expect(Date.tryParse('2026-13-01'), isNull);
    expect(Date.tryParse('2026-01-32'), isNull);
    expect(Date.tryParse('2026-02-28'), const Date(2026, 2, 28));
    expect(Date.tryParse('2024-02-29'), const Date(2024, 2, 29));
  });
}
