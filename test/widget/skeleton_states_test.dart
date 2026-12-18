import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/theme/tokens.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/agenda/application/agenda_controller.dart';
import 'package:diauno/features/agenda/data/agenda_repository.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/finance/application/finance_controller.dart';
import 'package:diauno/features/finance/data/finance_repository.dart';
import 'package:diauno/features/finance/domain/finance.dart';
import 'package:diauno/features/finance/presentation/finance_screens.dart';
import 'package:diauno/features/garden/application/garden_controller.dart';
import 'package:diauno/features/garden/data/garden_repository.dart';
import 'package:diauno/features/garden/domain/garden.dart';
import 'package:diauno/features/home/application/home_controller.dart';
import 'package:diauno/features/home/presentation/home_screen.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/data/projects_repository.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/projects/presentation/projects_screens.dart';
import 'package:diauno/features/settings/application/settings_controller.dart';
import 'package:diauno/features/settings/data/profile_repository.dart';
import 'package:diauno/features/settings/presentation/profile_screen.dart';
import 'package:diauno/features/shared/presentation/shared_screen.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/data/tasks_repository.dart';
import 'package:diauno/features/tasks/domain/task.dart';
import 'package:diauno/shared/widgets/async_view.dart';
import 'package:diauno/shared/widgets/skeleton.dart';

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

final _today = Date.today();

class _FakeFinanceRepository extends FinanceRepository {
  _FakeFinanceRepository(this._listTransactions) : super(_client());

  final Future<List<Transaction>> Function() _listTransactions;

  @override
  Future<List<Transaction>> listTransactions({Date? from, Date? to}) =>
      _listTransactions();

  @override
  Future<List<Subscription>> listSubscriptions() async => [];
}

class _FakeProjectsRepository extends ProjectsRepository {
  _FakeProjectsRepository(this._listProjects) : super(_client());

  final Future<List<Project>> Function() _listProjects;

  @override
  Future<List<Project>> listProjects() => _listProjects();
}

class _FakeTasksRepository extends TasksRepository {
  _FakeTasksRepository({this.today = const [], this.upcoming = const []})
    : super(_client());

  final List<TaskOccurrence> today;
  final List<TaskOccurrence> upcoming;

  @override
  Future<List<TaskOccurrence>> listOccurrences({
    Date? from,
    String? projectId,
    Date? to,
  }) async {
    final now = Date.today();
    if (from == now && to == now) return today;
    return upcoming;
  }
}

class _FakeAgendaRepository extends AgendaRepository {
  _FakeAgendaRepository(this.events) : super(_client());

  final List<AgendaEvent> events;

  @override
  Future<List<AgendaEvent>> listEvents(Date from, Date to) async => events;
}

class _FakeGardenRepository extends GardenRepository {
  _FakeGardenRepository() : super(_client());

  @override
  Future<List<GardenEvent>> listEvents({String? projectId}) async => const [];
}

TaskOccurrence _occurrence({
  String id = 'occ-1',
  String title = 'Regar las plantas',
  TaskStatus status = TaskStatus.pending,
}) => TaskOccurrence(
  id: id,
  taskId: 'task-1',
  dueDate: _today,
  status: status,
  task: TaskItem(
    id: 'task-1',
    title: title,
    description: '',
    priority: TaskPriority.medium,
    recurrence: Recurrence.none,
    recurrenceInterval: 1,
    startDate: _today,
    createdBy: 'owner-1',
    estimatedMinutes: 10,
  ),
);

AgendaEvent _event({
  String id = 'event-1',
  String title = 'Reunión',
  DateTime? startsAt,
}) {
  final start = startsAt ?? DateTime.now();
  return AgendaEvent(
    id: id,
    title: title,
    description: '',
    startsAt: start,
    endsAt: start.add(const Duration(hours: 1)),
    allDay: false,
    ownerId: 'owner-1',
  );
}

HomeData _homeData({List<Project> projects = const []}) => HomeData(
  projects: projects,
  todayTasks: const [],
  upcomingTasks: const [],
  events: const [],
  upcomingPayments: const [],
  gardenEvents: const [],
);

Project _project({String id = 'project-1', String name = 'Casa'}) => Project(
  id: id,
  ownerId: 'owner-1',
  name: name,
  description: 'Proyecto de prueba',
  colorHex: '#2E6B4E',
  iconName: 'folder',
  status: 'active',
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
  progressPercent: 40,
  totalTasks: 5,
  completedTasks: 2,
  myRole: ProjectRole.owner,
);

Transaction _transaction() => Transaction(
  id: 'tx-1',
  ownerId: 'owner-1',
  type: TransactionType.expense,
  category: 'comida',
  amount: 12.5,
  currency: 'EUR',
  description: 'Café de la mañana',
  occurredOn: _today,
  paymentStatus: PaymentStatus.paid,
  createdAt: DateTime.utc(2026, 1, 1),
);

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.devicePixelRatio = 1;
  });
}

Future<void> _pumpScreen(
  WidgetTester tester,
  ProviderContainer container,
  Widget home, {
  Size size = const Size(390, 844),
  ThemeData? theme,
}) async {
  _setSize(tester, size);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: theme ?? AppTheme.light(), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer _container(List<Override> overrides) {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: overrides,
  );
  addTearDown(container.dispose);
  return container;
}

List<Override> _homeOverrides({
  Future<List<Project>> Function()? projects,
  List<TaskOccurrence> todayTasks = const [],
  List<TaskOccurrence> upcomingTasks = const [],
  List<AgendaEvent> events = const [],
}) => [
  currentUserProvider.overrideWithValue(_user),
  projectsRepositoryProvider.overrideWithValue(
    _FakeProjectsRepository(projects ?? () async => const []),
  ),
  tasksRepositoryProvider.overrideWithValue(
    _FakeTasksRepository(today: todayTasks, upcoming: upcomingTasks),
  ),
  agendaRepositoryProvider.overrideWithValue(_FakeAgendaRepository(events)),
  financeRepositoryProvider.overrideWithValue(
    _FakeFinanceRepository(() async => const []),
  ),
  gardenRepositoryProvider.overrideWithValue(_FakeGardenRepository()),
];

Widget _asyncHost(List<String> data, {VoidCallback? onRetry}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(
      body: AsyncView<List<String>>(
        value: AsyncData(data),
        onRetry: onRetry,
        empty: (list) => list.isEmpty,
        skeleton: const SkeletonBox(key: Key('async-skeleton'), height: 40),
        emptyBuilder: (context) => const Text('vacío real'),
        builder: (context, list) => Text('datos: ${list.join(',')}'),
      ),
    ),
  );
}

final _asyncRefreshProvider = FutureProvider<List<String>>(
  (ref) async => const <String>[],
);

Widget _asyncValueHost(
  AsyncValue<List<String>> value, {
  VoidCallback? onRetry,
}) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(
      body: AsyncView<List<String>>(
        value: value,
        onRetry: onRetry,
        empty: (list) => list.isEmpty,
        skeleton: const SkeletonBox(key: Key('async-skeleton'), height: 40),
        emptyBuilder: (context) => const Text('vacío real'),
        builder: (context, list) => Text('datos: ${list.join(',')}'),
      ),
    ),
  );
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  setUpAll(() async {
    await initializeDateFormatting();
    await initializeDateFormatting('es', null);
  });

  group('AsyncView', () {
    testWidgets('skeleton en carga inicial y datos al terminar', (
      tester,
    ) async {
      await tester.pumpWidget(
        _asyncValueHost(const AsyncLoading<List<String>>()),
      );
      expect(find.byKey(const Key('async-skeleton')), findsOneWidget);
      expect(find.text('vacío real'), findsNothing);

      await tester.pumpWidget(_asyncHost(const ['uno', 'dos']));
      expect(find.byKey(const Key('async-skeleton')), findsNothing);
      expect(find.text('datos: uno,dos'), findsOneWidget);
    });

    testWidgets(
      'durante una actualización conserva los datos y no vuelve al skeleton',
      (tester) async {
        final first = Completer<List<String>>();
        final second = Completer<List<String>>();
        var calls = 0;
        final container = _container([
          _asyncRefreshProvider.overrideWith((ref) {
            calls++;
            return calls == 1 ? first.future : second.future;
          }),
        ]);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => AsyncView<List<String>>(
                    value: ref.watch(_asyncRefreshProvider),
                    empty: (list) => list.isEmpty,
                    skeleton: const SkeletonBox(
                      key: Key('async-skeleton'),
                      height: 40,
                    ),
                    emptyBuilder: (context) => const Text('vacío real'),
                    builder: (context, list) =>
                        Text('datos: ${list.join(',')}'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('async-skeleton')), findsOneWidget);

        first.complete(const ['previo']);
        await tester.pumpAndSettle();
        expect(find.text('datos: previo'), findsOneWidget);

        container.invalidate(_asyncRefreshProvider);
        await tester.pump();
        await tester.pump();
        expect(calls, 2);
        expect(find.byKey(const Key('async-skeleton')), findsNothing);
        expect(find.text('datos: previo'), findsOneWidget);

        second.complete(const ['actualizado']);
        await tester.pumpAndSettle();
        expect(find.text('datos: previo'), findsNothing);
        expect(find.text('datos: actualizado'), findsOneWidget);
      },
    );

    testWidgets(
      'muestra vacío real sólo cuando la carga terminó sin registros',
      (tester) async {
        await tester.pumpWidget(
          _asyncValueHost(const AsyncLoading<List<String>>()),
        );
        expect(find.byKey(const Key('async-skeleton')), findsOneWidget);
        expect(find.text('vacío real'), findsNothing);

        await tester.pumpWidget(_asyncHost(const []));
        expect(find.byKey(const Key('async-skeleton')), findsNothing);
        expect(find.text('vacío real'), findsOneWidget);
        expect(find.textContaining('datos:'), findsNothing);
      },
    );

    testWidgets(
      'error visible con reintento y no se oculta aunque haya datos previos',
      (tester) async {
        var retried = false;
        final error = AsyncError<List<String>>(
          StateError('socket timeout'),
          StackTrace.current,
        );
        await tester.pumpWidget(
          _asyncValueHost(error, onRetry: () => retried = true),
        );

        expect(find.byType(LoadErrorView), findsOneWidget);
        expect(find.text('No se pudo cargar'), findsOneWidget);
        expect(
          find.text('Sin conexión. Los cambios quedarán pendientes.'),
          findsOneWidget,
        );
        expect(find.textContaining('StateError'), findsNothing);
        expect(find.textContaining('socket timeout'), findsNothing);

        await tester.tap(find.text('Reintentar'));
        await tester.pump();
        expect(retried, isTrue);
      },
    );

    testWidgets(
      'un error posterior no se oculta aunque hubiera datos previos',
      (tester) async {
        var calls = 0;
        final container = _container([
          _asyncRefreshProvider.overrideWith((ref) async {
            calls++;
            if (calls == 1) return const ['viejo'];
            throw StateError('socket timeout');
          }),
        ]);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => AsyncView<List<String>>(
                    value: ref.watch(_asyncRefreshProvider),
                    onRetry: () => container.invalidate(_asyncRefreshProvider),
                    empty: (list) => list.isEmpty,
                    skeleton: const SkeletonBox(
                      key: Key('async-skeleton'),
                      height: 40,
                    ),
                    emptyBuilder: (context) => const Text('vacío real'),
                    builder: (context, list) =>
                        Text('datos: ${list.join(',')}'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('datos: viejo'), findsOneWidget);

        container.invalidate(_asyncRefreshProvider);
        await tester.pumpAndSettle();
        expect(find.byType(LoadErrorView), findsOneWidget);
        expect(find.text('No se pudo cargar'), findsOneWidget);
        expect(find.text('datos: viejo'), findsNothing);
        expect(find.text('vacío real'), findsNothing);
      },
    );
  });

  group('componentes skeleton', () {
    testWidgets('variantes reutilizables son estáticas y anuncian la carga', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SkeletonList(itemCount: 2),
                  SkeletonCards(itemCount: 2),
                  SkeletonCards(itemCount: 2, grid: true),
                  SkeletonDashboard(),
                  SkeletonDetail(),
                  SkeletonForm(fieldCount: 2),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SkeletonList), findsWidgets);
      expect(find.byType(SkeletonCards), findsNWidgets(3));
      expect(find.byType(SkeletonDashboard), findsOneWidget);
      expect(find.byType(SkeletonDetail), findsOneWidget);
      expect(find.byType(SkeletonForm), findsOneWidget);
      expect(find.bySemanticsLabel('Cargando contenido'), findsWidgets);
      expect(tester.takeException(), isNull);
      expect(tester.binding.transientCallbackCount, 0);
      semantics.dispose();
    });

    testWidgets('usan los tokens de superficie y borde en claro y oscuro', (
      tester,
    ) async {
      Future<BoxDecoration> decorationFor(ThemeData theme) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Center(
                child: SkeletonBox(
                  key: Key('skeleton-box'),
                  width: 80,
                  height: 24,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final container = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(const Key('skeleton-box')),
                matching: find.byType(Container),
              )
              .first,
        );
        return container.decoration! as BoxDecoration;
      }

      final light = await decorationFor(AppTheme.light());
      expect(light.color, AppColors.light.surfaceMuted);
      expect(
        (light.border! as Border).top.color,
        AppColors.light.border.withValues(alpha: 0.55),
      );

      final dark = await decorationFor(AppTheme.dark());
      expect(dark.color, AppColors.dark.surfaceMuted);
      expect(
        (dark.border! as Border).top.color,
        AppColors.dark.border.withValues(alpha: 0.55),
      );
      expect(dark.color, isNot(light.color));
    });

    testWidgets(
      'la cuadrícula de tarjetas se adapta a móvil y escritorio sin desbordar',
      (tester) async {
        _setSize(tester, const Size(1280, 900));
        Future<List<double>> cardWidths(double width) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: width,
                    child: const SkeletonCards(
                      key: Key('skeleton-grid'),
                      itemCount: 3,
                      grid: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final boxes = tester.widgetList<SizedBox>(
            find.descendant(
              of: find.byKey(const Key('skeleton-grid')),
              matching: find.byType(SizedBox),
            ),
          );
          return boxes
              .where((box) => box.width != null && box.width! > 40)
              .map((box) => box.width!)
              .toList();
        }

        final mobile = await cardWidths(320);
        expect(mobile, everyElement(closeTo(320, 0.01)));
        expect(mobile, hasLength(3));

        final desktop = await cardWidths(900);
        expect(desktop, everyElement(closeTo(444, 0.01)));
        expect(desktop, hasLength(3));
      },
    );
  });

  group('pantallas asíncronas', () {
    testWidgets(
      'Inicio muestra SkeletonDashboard, conserva datos al actualizar y luego vacío real',
      (tester) async {
        final first = Completer<HomeData>();
        final second = Completer<HomeData>();
        var calls = 0;
        final container = _container([
          currentUserProvider.overrideWithValue(_user),
          homeDataProvider.overrideWith((ref) {
            calls++;
            return calls == 1 ? first.future : second.future;
          }),
        ]);

        await _pumpScreen(tester, container, const HomeScreen());
        expect(calls, 1);
        expect(find.byType(SkeletonDashboard), findsOneWidget);
        expect(find.text('Día despejado'), findsNothing);
        expect(find.text('Aún no hay proyectos'), findsNothing);

        first.complete(_homeData());
        await tester.pumpAndSettle();
        expect(find.byType(SkeletonDashboard), findsNothing);
        expect(find.text('Día despejado'), findsOneWidget);
        expect(find.text('Aún no hay proyectos'), findsOneWidget);

        container.invalidate(homeDataProvider);
        await tester.pump();
        await tester.pump();
        expect(calls, 2);
        expect(find.byType(SkeletonDashboard), findsNothing);
        expect(find.text('Día despejado'), findsOneWidget);
        expect(find.text('Aún no hay proyectos'), findsOneWidget);

        second.complete(
          _homeData(projects: [_project(name: 'Nuevo proyecto')]),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nuevo proyecto'), findsOneWidget);
        expect(find.text('Aún no hay proyectos'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Inicio muestra error con Reintentar cuando falla un repositorio real',
      (tester) async {
        var projectCalls = 0;
        final container = _container(
          _homeOverrides(
            projects: () async {
              projectCalls++;
              if (projectCalls == 1) throw const NetworkFailure();
              return [_project()];
            },
          ),
        );

        await _pumpScreen(tester, container, const HomeScreen());
        expect(projectCalls, 1);
        expect(find.byType(LoadErrorView), findsOneWidget);
        expect(find.text('No se pudo cargar'), findsOneWidget);
        expect(find.byType(SkeletonDashboard), findsNothing);
        expect(find.text('Día despejado'), findsNothing);

        await tester.tap(find.text('Reintentar'));
        await tester.pumpAndSettle();
        expect(projectCalls, 2);
        expect(find.byType(LoadErrorView), findsNothing);
        expect(find.text('Casa'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Inicio muestra sólo los eventos de hoy y los cuenta', (
      tester,
    ) async {
      final container = _container(
        _homeOverrides(
          projects: () async => [_project()],
          todayTasks: [_occurrence(status: TaskStatus.completed)],
          events: [
            _event(title: 'Reunión de hoy'),
            _event(
              id: 'event-futuro',
              title: 'Evento futuro',
              startsAt: DateTime.now().add(const Duration(days: 2)),
            ),
          ],
        ),
      );

      await _pumpScreen(tester, container, const HomeScreen());
      expect(find.text('Día despejado'), findsNothing);
      expect(find.text('Reunión de hoy'), findsOneWidget);
      expect(find.text('Evento futuro'), findsNothing);
      expect(
        find.text('1 de 1 tareas completadas · 1 evento(s) hoy'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Inicio mantiene Día despejado si sólo hay eventos futuros', (
      tester,
    ) async {
      final container = _container(
        _homeOverrides(
          events: [
            _event(
              title: 'Evento futuro',
              startsAt: DateTime.now().add(const Duration(days: 2)),
            ),
          ],
        ),
      );

      await _pumpScreen(tester, container, const HomeScreen());
      expect(find.text('Día despejado'), findsOneWidget);
      expect(find.text('Evento futuro'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Finanzas muestra skeleton inicial y vacío real al terminar sin movimientos',
      (tester) async {
        final pending = Completer<List<Transaction>>();
        final container = _container([
          currentUserProvider.overrideWithValue(_user),
          financeRepositoryProvider.overrideWithValue(
            _FakeFinanceRepository(() => pending.future),
          ),
        ]);

        await _pumpScreen(tester, container, const FinanceScreen());
        expect(find.byType(SkeletonList), findsOneWidget);
        expect(find.text('Sin movimientos'), findsNothing);

        pending.complete(const []);
        await tester.pumpAndSettle();
        expect(find.byType(SkeletonList), findsNothing);
        expect(find.text('Sin movimientos'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Finanzas muestra error con Reintentar y recupera los datos', (
      tester,
    ) async {
      var calls = 0;
      final container = _container([
        currentUserProvider.overrideWithValue(_user),
        financeRepositoryProvider.overrideWithValue(
          _FakeFinanceRepository(() async {
            calls++;
            if (calls == 1) throw const NetworkFailure();
            return [_transaction()];
          }),
        ),
      ]);

      await _pumpScreen(tester, container, const FinanceScreen());
      expect(calls, 1);
      expect(find.byType(LoadErrorView), findsOneWidget);
      expect(find.text('No se pudo cargar'), findsOneWidget);
      expect(find.byType(SkeletonList), findsNothing);
      expect(find.text('Café de la mañana'), findsNothing);

      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byType(LoadErrorView), findsNothing);
      expect(find.text('Café de la mañana'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Proyectos usa skeleton en cuadrícula responsive y luego vacío real',
      (tester) async {
        final pending = Completer<List<Project>>();
        final container = _container([
          currentUserProvider.overrideWithValue(_user),
          projectsProvider.overrideWith((ref) => pending.future),
        ]);

        await _pumpScreen(
          tester,
          container,
          const ProjectsScreen(),
          size: const Size(320, 800),
        );
        final skeleton = tester.widget<SkeletonCards>(
          find.byType(SkeletonCards),
        );
        expect(skeleton.grid, isTrue);
        expect(skeleton.itemCount, 4);
        final cardBoxes = tester
            .widgetList<SizedBox>(
              find.descendant(
                of: find.byType(SkeletonCards),
                matching: find.byType(SizedBox),
              ),
            )
            .where((box) => box.width != null && box.width! > 40)
            .map((box) => box.width!)
            .toList();
        expect(cardBoxes, hasLength(4));
        expect(cardBoxes, everyElement(closeTo(288, 0.01)));
        expect(tester.takeException(), isNull);

        pending.complete(const []);
        await tester.pumpAndSettle();
        expect(find.byType(SkeletonCards), findsNothing);
        expect(find.text('Empieza con un proyecto'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Compartidos muestra SkeletonCards y luego vacío real', (
      tester,
    ) async {
      final pending = Completer<List<Subscription>>();
      final container = _container([
        subscriptionsProvider.overrideWith((ref) => pending.future),
      ]);

      await _pumpScreen(tester, container, const SharedScreen());
      final skeleton = tester.widget<SkeletonCards>(find.byType(SkeletonCards));
      expect(skeleton.itemCount, 3);
      expect(skeleton.grid, isFalse);
      expect(find.text('Sin suscripciones'), findsNothing);

      pending.complete(const []);
      await tester.pumpAndSettle();
      expect(find.byType(SkeletonCards), findsNothing);
      expect(find.text('Sin suscripciones'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Perfil muestra skeleton sutil mientras carga y luego nombre y correo',
      (tester) async {
        final pending = Completer<UserProfile?>();
        final container = _container([
          currentUserProvider.overrideWithValue(_user),
          profileProvider.overrideWith((ref) => pending.future),
        ]);

        await _pumpScreen(tester, container, const ProfileScreen());
        expect(find.byType(SkeletonLine), findsNWidgets(2));
        expect(find.text('Prueba'), findsNothing);
        expect(find.text('prueba@diauno.test'), findsNothing);

        pending.complete(
          const UserProfile(
            id: 'owner-1',
            displayName: 'Ana',
            email: 'ana@diauno.test',
            themeMode: 'light',
            onboardingCompleted: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SkeletonLine), findsNothing);
        expect(find.text('Ana'), findsOneWidget);
        expect(find.text('prueba@diauno.test'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
