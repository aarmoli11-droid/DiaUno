import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/theme/tokens.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/agenda/application/agenda_controller.dart';
import 'package:diauno/features/agenda/data/agenda_repository.dart';
import 'package:diauno/features/agenda/presentation/agenda_screen.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/time/application/time_controller.dart';
import 'package:diauno/features/time/data/time_repository.dart';
import 'package:diauno/features/time/presentation/time_screen.dart';
import 'package:diauno/shared/widgets/async_view.dart';

const _timeMaintenanceMessage =
    'El temporizador está temporalmente en mantenimiento. Estamos trabajando '
    'en esta funcionalidad para ofrecerte una mejor experiencia';

SupabaseClient _client() => SupabaseClient(
  'http://127.0.0.1:54321',
  'test-anon-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

const _user = User(
  id: 'owner-1',
  appMetadata: {},
  userMetadata: {'display_name': 'Prueba'},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'prueba@diauno.test',
);

TimeEntry _entry({
  String id = 'time-1',
  String description = 'Revisión',
  bool running = false,
}) => TimeEntry(
  id: id,
  startedAt: DateTime.now().subtract(const Duration(minutes: 30)),
  endedAt: running ? null : DateTime.now(),
  durationSeconds: running ? 0 : 1800,
  isManual: false,
  description: description,
  projectId: 'project-1',
);

class _FakeTimeRepository extends TimeRepository {
  _FakeTimeRepository({List<TimeEntry>? entries, this.active})
    : entries = entries ?? [],
      super(_client());

  final List<TimeEntry> entries;
  TimeEntry? active;

  int activeReads = 0;
  int entryReads = 0;
  int starts = 0;
  int stops = 0;
  int deletes = 0;
  int manuals = 0;

  @override
  Future<TimeEntry?> activeTimer() async {
    activeReads++;
    return active;
  }

  @override
  Future<List<TimeEntry>> listEntries({Date? from, Date? to}) async {
    entryReads++;
    return List<TimeEntry>.from(entries);
  }

  @override
  Future<TimeEntry> startTimer({
    String? projectId,
    String? occurrenceId,
    String description = '',
  }) async {
    starts++;
    final entry = _entry(id: 'time-new', description: '', running: true);
    active = entry;
    entries.add(entry);
    return entry;
  }

  @override
  Future<void> stopTimer(String id) async {
    stops++;
    final current = active;
    if (current != null && current.id == id) active = null;
  }

  @override
  Future<TimeEntry> addManualEntry({
    required Duration duration,
    required DateTime date,
    String? projectId,
    String? occurrenceId,
    String description = '',
  }) async {
    manuals++;
    return _entry(id: 'time-manual', description: description);
  }

  @override
  Future<void> deleteEntry(String id) async {
    deletes++;
    entries.removeWhere((e) => e.id == id);
  }
}

class _TimeReads {
  int active = 0;
  int entries = 0;
}

class _FakeAgendaRepository extends AgendaRepository {
  _FakeAgendaRepository({this.event}) : super(_client());

  AgendaEvent? event;
  Object? deleteError;
  int deletes = 0;

  @override
  Future<AgendaEvent?> getEvent(String id) async => event;

  @override
  Future<void> deleteEvent(String id) async {
    deletes++;
    final error = deleteError;
    if (error != null) throw error;
    event = null;
  }
}

AgendaEvent _agendaEvent() => AgendaEvent(
  id: 'event-1',
  title: 'Reunión',
  description: 'Repaso semanal',
  startsAt: DateTime.now(),
  endsAt: DateTime.now().add(const Duration(hours: 1)),
  allDay: false,
  ownerId: 'owner-1',
);

Future<_TimeReads> _pumpTime(
  WidgetTester tester, {
  _FakeTimeRepository? repo,
  ThemeData? theme,
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.devicePixelRatio = 1;
    });
  }
  final reads = _TimeReads();
  final fake = repo ?? _FakeTimeRepository();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        timeRepositoryProvider.overrideWithValue(fake),
        activeTimerProvider.overrideWith((ref) async {
          reads.active++;
          return fake.active;
        }),
        timeEntriesProvider.overrideWith((ref) async {
          reads.entries++;
          return List<TimeEntry>.from(fake.entries);
        }),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.light(),
        home: const TimeScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return reads;
}

Future<GoRouter> _pumpEvent(
  WidgetTester tester,
  _FakeAgendaRepository repo,
) async {
  final router = GoRouter(
    initialLocation: '/agenda/events/event-1',
    routes: [
      GoRoute(
        path: '/agenda',
        builder: (_, _) => const Scaffold(body: Text('Agenda')),
        routes: [
          GoRoute(
            path: 'events/:eventId',
            builder: (_, state) =>
                EventFormScreen(eventId: state.pathParameters['eventId']),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        agendaRepositoryProvider.overrideWithValue(repo),
        currentUserProvider.overrideWithValue(_user),
      ],
      child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  setUpAll(() async {
    await initializeDateFormatting();
    await initializeDateFormatting('es', null);
  });

  group('Tiempo', () {
    testWidgets(
      'muestra el estado informativo de mantenimiento sin controles',
      (tester) async {
        final reads = await _pumpTime(tester);

        expect(find.byType(TimeScreen), findsOneWidget);
        expect(find.widgetWithText(AppBar, 'Tiempo'), findsOneWidget);
        expect(find.byType(EmptyState), findsOneWidget);
        expect(find.text('Temporizador'), findsOneWidget);
        expect(find.text(_timeMaintenanceMessage), findsOneWidget);
        expect(find.byIcon(Icons.timer_outlined), findsOneWidget);

        for (final text in [
          'Iniciar temporizador',
          'Detener y guardar',
          'Registro manual',
          'Añadir tiempo manualmente',
          'Registros',
          'Sin registros de tiempo',
          'Eliminar registro',
          'Guardar',
          'Cancelar',
        ]) {
          expect(
            find.text(text),
            findsNothing,
            reason: 'mantenimiento no debe mostrar "$text"',
          );
        }
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(IconButton), findsNothing);
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(ListTile), findsNothing);
        expect((find.byType(SingleChildScrollView)).evaluate(), isNotEmpty);

        expect(reads.active, 0);
        expect(reads.entries, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'no consulta ni altera un temporizador activo persistido aunque pase el tiempo',
      (tester) async {
        final active = _entry(id: 'time-activo', running: true);
        final repo = _FakeTimeRepository(entries: [active], active: active);
        final reads = await _pumpTime(tester, repo: repo);

        // Espera simulada: no debe haber tickers ni escrituras en segundo plano.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        expect(reads.active, 0);
        expect(reads.entries, 0);
        expect(repo.activeReads, 0);
        expect(repo.entryReads, 0);
        expect(repo.starts, 0);
        expect(repo.stops, 0);
        expect(repo.deletes, 0);
        expect(repo.manuals, 0);
        expect(repo.active, same(active));
        expect(repo.active!.endedAt, isNull);
        expect(repo.entries, hasLength(1));
        expect(repo.entries.single.id, 'time-activo');
        expect(repo.entries.single.endedAt, isNull);
        expect(find.text('Temporizador'), findsOneWidget);
        expect(find.text(_timeMaintenanceMessage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('se adapta a móvil y escritorio en claro y oscuro', (
      tester,
    ) async {
      for (final caso in [
        (
          size: const Size(320, 800),
          theme: AppTheme.light(),
          palette: AppColors.light,
        ),
        (
          size: const Size(390, 800),
          theme: AppTheme.dark(),
          palette: AppColors.dark,
        ),
        (
          size: const Size(1280, 900),
          theme: AppTheme.light(),
          palette: AppColors.light,
        ),
        (
          size: const Size(1280, 900),
          theme: AppTheme.dark(),
          palette: AppColors.dark,
        ),
      ]) {
        await _pumpTime(tester, theme: caso.theme, size: caso.size);
        expect(tester.takeException(), isNull);
        expect(find.text('Temporizador'), findsOneWidget);
        expect(find.text(_timeMaintenanceMessage), findsOneWidget);

        final rect = tester.getRect(find.text(_timeMaintenanceMessage));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(caso.size.width));
        expect(
          (rect.left - (caso.size.width - rect.right)).abs(),
          lessThanOrEqualTo(1.5),
          reason: 'el mensaje debe quedar centrado en ${caso.size.width}px',
        );

        final box = tester
            .widgetList<Container>(
              find.ancestor(
                of: find.byIcon(Icons.timer_outlined),
                matching: find.byType(Container),
              ),
            )
            .firstWhere(
              (c) =>
                  c.constraints?.maxWidth == 56 &&
                  c.constraints?.maxHeight == 56,
              orElse: () => throw StateError('No se encontró el icono'),
            );
        final decoration = box.decoration! as BoxDecoration;
        expect(decoration.color, caso.palette.surfaceMuted);
      }
    });
  });

  group('Agenda', () {
    testWidgets('eliminar un evento confirma y vuelve a la agenda', (
      tester,
    ) async {
      final repo = _FakeAgendaRepository(event: _agendaEvent());
      final router = await _pumpEvent(tester, repo);

      expect(find.text('Editar evento'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('event-delete-button')));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar evento'), findsOneWidget);
      expect(
        find.text('¿Eliminar este evento? Esta acción no se puede deshacer.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletes, 1);
      expect(find.text('Evento eliminado.'), findsOneWidget);
      expect(router.state.uri.path, '/agenda');
      expect(find.text('Agenda'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un error al eliminar el evento se muestra sin navegar', (
      tester,
    ) async {
      final repo = _FakeAgendaRepository(event: _agendaEvent())
        ..deleteError = const NetworkFailure();
      final router = await _pumpEvent(tester, repo);

      await tester.tap(find.byKey(const ValueKey('event-delete-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletes, 1);
      expect(
        find.text(
          'No se pudo eliminar el evento: '
          'Sin conexión. Los cambios quedarán pendientes.',
        ),
        findsOneWidget,
      );
      expect(router.state.uri.path, '/agenda/events/event-1');
      expect(find.text('Editar evento'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
