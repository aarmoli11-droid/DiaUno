import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/agenda/application/agenda_controller.dart';
import 'package:diauno/features/agenda/data/agenda_repository.dart';
import 'package:diauno/features/agenda/presentation/agenda_screen.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/time/application/time_controller.dart';
import 'package:diauno/features/time/data/time_repository.dart';
import 'package:diauno/features/time/presentation/time_screen.dart';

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

Project _project() => Project(
  id: 'project-1',
  ownerId: 'owner-1',
  name: 'Casa',
  description: 'Proyecto de prueba',
  colorHex: '#2E6B4E',
  iconName: 'folder',
  status: 'active',
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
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
  _FakeTimeRepository({List<TimeEntry>? entries})
    : entries = entries ?? [],
      super(_client());

  final List<TimeEntry> entries;
  TimeEntry? active;
  Object? startError;
  Object? stopError;
  Object? deleteError;
  Object? manualError;

  int starts = 0;
  int stops = 0;
  int deletes = 0;
  int manuals = 0;

  @override
  Future<TimeEntry?> activeTimer() async => active;

  @override
  Future<List<TimeEntry>> listEntries({Date? from, Date? to}) async =>
      List<TimeEntry>.from(entries);

  @override
  Future<TimeEntry> startTimer({
    String? projectId,
    String? occurrenceId,
    String description = '',
  }) async {
    starts++;
    final error = startError;
    if (error != null) throw error;
    final entry = _entry(id: 'time-new', description: '', running: true);
    active = entry;
    entries.add(entry);
    return entry;
  }

  @override
  Future<void> stopTimer(String id) async {
    stops++;
    final error = stopError;
    if (error != null) throw error;
    active = null;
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
    final error = manualError;
    if (error != null) throw error;
    final entry = TimeEntry(
      id: 'time-manual',
      startedAt: date,
      endedAt: date.add(duration),
      durationSeconds: duration.inSeconds,
      isManual: true,
      description: description,
      projectId: projectId,
    );
    entries.add(entry);
    return entry;
  }

  @override
  Future<void> deleteEntry(String id) async {
    deletes++;
    final error = deleteError;
    if (error != null) throw error;
    entries.removeWhere((e) => e.id == id);
  }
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

Future<void> _pumpTime(
  WidgetTester tester,
  _FakeTimeRepository repo, {
  List<Project> projects = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        timeRepositoryProvider.overrideWithValue(repo),
        projectsProvider.overrideWith((ref) async => projects),
        currentUserProvider.overrideWithValue(_user),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const TimeScreen()),
    ),
  );
  await tester.pumpAndSettle();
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
    testWidgets('eliminar un registro pide confirmación y muestra el resultado', (
      tester,
    ) async {
      final repo = _FakeTimeRepository(entries: [_entry()]);
      await _pumpTime(tester, repo, projects: [_project()]);

      await tester.tap(find.byTooltip('Eliminar registro'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar registro'), findsOneWidget);
      expect(
        find.text(
          '¿Eliminar este registro de tiempo? Esta acción no se puede deshacer.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletes, 1);
      expect(find.text('Registro eliminado.'), findsOneWidget);
      expect(find.text('Sin registros de tiempo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un error al eliminar conserva el registro y avisa', (
      tester,
    ) async {
      final repo = _FakeTimeRepository(entries: [_entry()])
        ..deleteError = const NetworkFailure();
      await _pumpTime(tester, repo, projects: [_project()]);

      await tester.tap(find.byTooltip('Eliminar registro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletes, 1);
      expect(
        find.text(
          'No se pudo eliminar el registro: '
          'Sin conexión. Los cambios quedarán pendientes.',
        ),
        findsOneWidget,
      );
      expect(find.text('Revisión'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('iniciar sin proyectos avisa y no llama al repositorio', (
      tester,
    ) async {
      final repo = _FakeTimeRepository();
      await _pumpTime(tester, repo);

      await tester.tap(find.text('Iniciar temporizador'));
      await tester.pumpAndSettle();

      expect(repo.starts, 0);
      expect(
        find.text('Crea un proyecto antes de iniciar el temporizador.'),
        findsOneWidget,
      );
    });

    testWidgets('un error al iniciar el temporizador se muestra', (
      tester,
    ) async {
      final repo = _FakeTimeRepository()..startError = const NetworkFailure();
      await _pumpTime(tester, repo, projects: [_project()]);

      await tester.tap(find.text('Iniciar temporizador'));
      await tester.pumpAndSettle();

      expect(repo.starts, 1);
      expect(
        find.text(
          'No se pudo iniciar el temporizador: '
          'Sin conexión. Los cambios quedarán pendientes.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('el registro manual valida duración y proyecto', (
      tester,
    ) async {
      final repo = _FakeTimeRepository();
      await _pumpTime(tester, repo);

      await tester.tap(find.text('Añadir tiempo manualmente'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Horas'), '0');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Minutos'),
        '0',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(
        find.text('Indica una duración válida (horas y minutos).'),
        findsOneWidget,
      );
      expect(repo.manuals, 0);

      await tester.enterText(find.widgetWithText(TextFormField, 'Horas'), '1');
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      expect(find.text('Indica una duración y un proyecto.'), findsOneWidget);
      expect(repo.manuals, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un error al guardar el registro manual no cierra el diálogo', (
      tester,
    ) async {
      final repo = _FakeTimeRepository()..manualError = const NetworkFailure();
      await _pumpTime(tester, repo, projects: [_project()]);

      await tester.tap(find.text('Añadir tiempo manualmente'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(repo.manuals, 1);
      expect(
        find.text('Sin conexión. Los cambios quedarán pendientes.'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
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
