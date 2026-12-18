// Comprobaciones de alineación responsive de los formularios y pantallas
// corregidas: el contenido limitado debe centrarse en escritorio y conservar el
// ancho disponible en móvil, sin desbordamientos ni controles recortados.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/agenda/presentation/agenda_screen.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/finance/application/finance_controller.dart';
import 'package:diauno/features/finance/domain/finance.dart';
import 'package:diauno/features/finance/presentation/finance_screens.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/settings/application/settings_controller.dart';
import 'package:diauno/features/settings/presentation/profile_screen.dart';
import 'package:diauno/features/settings/presentation/settings_screen.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/domain/task.dart';
import 'package:diauno/features/tasks/presentation/task_edit_screen.dart';
import 'package:diauno/features/tasks/presentation/task_screens.dart';
import 'package:diauno/features/time/application/time_controller.dart';
import 'package:diauno/features/time/data/time_repository.dart';
import 'package:diauno/features/time/presentation/time_screen.dart';

const _mobileWidths = [320.0, 360.0, 390.0];
const _tabletWidths = [768.0];
const _desktopWidths = [1366.0, 1440.0, 1751.0];
const _allWidths = [..._mobileWidths, ..._tabletWidths, ..._desktopWidths];

class _LightThemeModeController extends ThemeModeController {
  @override
  Future<ThemeMode> build() async => ThemeMode.light;
}

void _setSize(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
  });
}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  List<dynamic> overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [...overrides],
      child: MaterialApp(theme: AppTheme.light(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

List<dynamic> _taskFormOverrides() => [
  projectsProvider.overrideWith((ref) async => <Project>[]),
];

TaskOccurrence _occurrence() => TaskOccurrence(
  id: 'occ-1',
  taskId: 'task-1',
  dueDate: const Date(2026, 3, 15),
  status: TaskStatus.pending,
  task: TaskItem(
    id: 'task-1',
    title: 'Regar las plantas',
    description: 'Riego del jardín',
    priority: TaskPriority.medium,
    recurrence: Recurrence.weekly,
    recurrenceInterval: 2,
    startDate: const Date(2026, 1, 1),
    projectId: 'project-1',
    createdBy: 'owner-1',
    estimatedMinutes: 10,
  ),
);

List<dynamic> _taskEditOverrides() => [
  taskDetailOccurrenceProvider(
    'occ-1',
  ).overrideWith((ref) async => _occurrence()),
];

void _expectContenidoAlineado(
  WidgetTester tester,
  Finder contenido,
  double viewport, {
  required double maxWidth,
}) {
  expect(tester.takeException(), isNull);
  final rect = tester.getRect(contenido);
  expect(
    rect.width,
    lessThanOrEqualTo(maxWidth + 0.5),
    reason: 'el contenido no debe superar el ancho máximo del diseño',
  );
  final desfase = (rect.left - (viewport - rect.right)).abs();
  expect(
    desfase,
    lessThanOrEqualTo(1.5),
    reason: 'el contenedor debe quedar centrado en el espacio disponible',
  );
  if (viewport <= 600) {
    expect(
      rect.width,
      closeTo(viewport - 2 * 16, 0.5),
      reason: 'en móvil conserva el ancho disponible menos los márgenes',
    );
  }
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  setUpAll(() async {
    await initializeDateFormatting('es');
  });

  group('Nueva tarea', () {
    for (final width in _allWidths) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const TaskFormScreen(dueDate: '2026-03-15'),
          overrides: _taskFormOverrides(),
        );

        _expectContenidoAlineado(
          tester,
          find.byType(TextFormField).first,
          width,
          maxWidth: 640,
        );
        expect(find.text('Guardar tarea'), findsOneWidget);
      });
    }

    testWidgets('conserva el desplazamiento con el teclado a 320px', (
      tester,
    ) async {
      _setSize(tester, 320);
      await _pump(
        tester,
        const TaskFormScreen(dueDate: '2026-03-15'),
        overrides: _taskFormOverrides(),
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Guardar tarea'));
      await tester.pumpAndSettle();
      final guardar = tester.getRect(find.text('Guardar tarea'));
      expect(guardar.bottom, lessThanOrEqualTo(900 - 260));
      expect(tester.takeException(), isNull);
    });
  });

  group('Editar tarea', () {
    for (final width in _allWidths) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const TaskEditScreen(occurrenceId: 'occ-1'),
          overrides: _taskEditOverrides(),
        );

        _expectContenidoAlineado(
          tester,
          find.byType(TextFormField).first,
          width,
          maxWidth: 640,
        );
        expect(find.text('Guardar cambios'), findsOneWidget);
      });
    }
  });

  group('Evento de agenda', () {
    for (final width in [_mobileWidths.first, 768.0, 1751.0]) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(tester, const EventFormScreen());

        _expectContenidoAlineado(
          tester,
          find.widgetWithText(FilledButton, 'Guardar evento'),
          width,
          maxWidth: 620,
        );
      });
    }
  });

  group('Movimiento financiero', () {
    for (final width in [_mobileWidths.first, 768.0, 1751.0]) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(tester, const TransactionFormScreen());

        _expectContenidoAlineado(
          tester,
          find.widgetWithText(FilledButton, 'Guardar movimiento'),
          width,
          maxWidth: 620,
        );
      });
    }
  });

  group('Suscripción', () {
    for (final width in [_mobileWidths.first, 768.0, 1751.0]) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(tester, const SubscriptionFormScreen());

        _expectContenidoAlineado(
          tester,
          find.widgetWithText(FilledButton, 'Guardar suscripción'),
          width,
          maxWidth: 620,
        );
      });
    }
  });

  group('Distribución de coste', () {
    for (final width in [_mobileWidths.first, 768.0, 1751.0]) {
      testWidgets('centra el formulario a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const DistributionScreen(sourceType: 'subscription', sourceId: 's1'),
          overrides: [
            subscriptionsProvider.overrideWith(
              (ref) async => [
                Subscription(
                  id: 's1',
                  ownerId: 'owner-1',
                  name: 'Suscripción',
                  provider: 'Proveedor',
                  amount: 10,
                  currency: 'EUR',
                  billingCycle: BillingCycle.monthly,
                  status: 'active',
                  isShared: true,
                  createdAt: DateTime.utc(2026, 1, 1),
                ),
              ],
            ),
            projectsProvider.overrideWith((ref) async => <Project>[]),
          ],
        );

        _expectContenidoAlineado(
          tester,
          find.widgetWithText(FilledButton, 'Guardar distribución'),
          width,
          maxWidth: 680,
        );
      });
    }
  });

  group('Tiempo', () {
    for (final width in [_mobileWidths.first, 1751.0]) {
      testWidgets('centra el contenido a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const TimeScreen(),
          overrides: [
            activeTimerProvider.overrideWith((ref) async => null),
            timeEntriesProvider.overrideWith(
              (ref) async => const <TimeEntry>[],
            ),
            projectsProvider.overrideWith((ref) async => <Project>[]),
          ],
        );

        _expectContenidoAlineado(
          tester,
          find.widgetWithText(OutlinedButton, 'Añadir tiempo manualmente'),
          width,
          maxWidth: 720,
        );
      });
    }
  });

  group('Ajustes', () {
    for (final width in [_mobileWidths.first, 1751.0]) {
      testWidgets('centra el contenido a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const SettingsScreen(),
          overrides: [
            themeModeProvider.overrideWith(_LightThemeModeController.new),
            profileProvider.overrideWith((ref) async => null),
            currentUserProvider.overrideWithValue(null),
          ],
        );

        final seccion = find
            .ancestor(of: find.text('Cuenta'), matching: find.byType(Container))
            .first;
        _expectContenidoAlineado(tester, seccion, width, maxWidth: 720);
      });
    }
  });

  group('Perfil', () {
    for (final width in [_mobileWidths.first, 1751.0]) {
      testWidgets('centra el contenido a ${width.toInt()}px', (tester) async {
        _setSize(tester, width);
        await _pump(
          tester,
          const ProfileScreen(),
          overrides: [
            themeModeProvider.overrideWith(_LightThemeModeController.new),
            profileProvider.overrideWith((ref) async => null),
            currentUserProvider.overrideWithValue(null),
          ],
        );

        _expectContenidoAlineado(
          tester,
          find.byType(SegmentedButton<ThemeMode>),
          width,
          maxWidth: 560,
        );
      });
    }
  });
}
