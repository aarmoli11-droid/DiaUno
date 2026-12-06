// Comprobaciones de maquetación para inspección visual local.
// No usa archivos PNG: las capturas de `capturas/` se generan por separado y
// quedan fuera del conjunto habitual de pruebas.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/projects/presentation/project_form.dart';
import 'package:diauno/features/projects/presentation/projects_screens.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/domain/task.dart';
import 'package:diauno/features/tasks/presentation/task_edit_screen.dart';

/// Las comprobaciones sólo son válidas si el frame no dejó overflow ni errores.
void expectNoRenderErrors(WidgetTester tester) {
  expect(tester.takeException(), isNull);
}

void setSize(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
  });
}

Future<void> projectForm(
  WidgetTester tester,
  double width, {
  bool keyboard = false,
  ThemeData? theme,
}) async {
  setSize(tester, width);
  final controller = ProjectFormController();
  controller.name.text = 'Proyecto de prueba';
  controller.description.text =
      'Descripción con varias líneas para revisar el desplazamiento.';
  controller.start.text = '2026-03-01';
  controller.end.text = '2026-03-31';
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: ProjectFormPage(
        controller: controller,
        userId: 'user-1',
        title: 'Nuevo proyecto',
        onSave: (_) async {},
        onResult: (_) {},
      ),
    ),
  );
  if (keyboard) {
    tester.view.viewInsets = FakeViewPadding(bottom: 260);
  }
  await tester.pumpAndSettle();
  expectNoRenderErrors(tester);
  expect(find.byType(ProjectForm), findsOneWidget);
  if (keyboard) {
    expect(tester.getRect(find.text('Crear')).bottom, lessThanOrEqualTo(540));
  }
  // El ProjectForm es propietario del controlador y lo libera al desmontarse.
}

TaskOccurrence _occurrence() => TaskOccurrence(
  id: 'occ-1',
  taskId: 'task-1',
  dueDate: const Date(2026, 3, 15),
  status: TaskStatus.pending,
  task: TaskItem(
    id: 'task-1',
    title: 'Regar las plantas',
    description: 'Riego del jardín communal',
    priority: TaskPriority.medium,
    recurrence: Recurrence.weekly,
    recurrenceInterval: 2,
    startDate: const Date(2026, 1, 1),
    projectId: 'project-1',
    createdBy: 'owner-1',
    estimatedMinutes: 10,
  ),
);

class _FakeProjectActions extends ProjectActions {
  @override
  Future<Project> create(Project project) async => project;

  @override
  Future<void> update(Project project, DateTime expectedUpdatedAt) async {}

  @override
  Future<void> addTool({
    required String projectId,
    required String name,
    required String url,
    String description = '',
    String category = 'other',
  }) async {}
}

Project _project() => Project(
  id: 'p1',
  ownerId: 'owner-1',
  name: 'Proyecto de prueba',
  description: 'Descripción guardada',
  colorHex: '#2E6B4E',
  iconName: 'folder',
  status: 'active',
  startDate: DateTime(2026, 1, 1),
  endDate: DateTime(2026, 12, 31),
  createdAt: DateTime(2025, 12, 1),
  updatedAt: DateTime(2026, 1, 15),
);

List<dynamic> _projectOverrides() => [
  currentUserProvider.overrideWithValue(null),
  projectsProvider.overrideWith((ref) async => <Project>[_project()]),
  projectActionsProvider.overrideWith(() => _FakeProjectActions()),
  projectDetailProvider('p1').overrideWith((ref) async => _project()),
  taskOccurrencesProvider.overrideWith(
    (ref, scope) async => <TaskOccurrence>[],
  ),
  projectToolsProvider.overrideWith((ref, id) async => const []),
  projectActivityProvider.overrideWith((ref, id) async => const []),
  projectMembersProvider.overrideWith(
    (ref, id) async => <(String id, String name, ProjectRole role)>[],
  ),
  isOnlineProvider.overrideWithValue(true),
];

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  for (final width in [320.0, 360.0, 390.0]) {
    testWidgets('formulario de proyecto a $width sin PNG', (tester) async {
      await projectForm(tester, width, keyboard: width == 320);
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(4));
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).maxLines,
        3,
        reason: 'la descripción es multilínea',
      );
      expect(find.text('2026-03-01'), findsOneWidget);
      expect(find.text('2026-03-31'), findsOneWidget);
    });
  }

  testWidgets('edición de tarea a 390 sin PNG', (tester) async {
    setSize(tester, 390);
    final router = GoRouter(
      initialLocation: '/tasks/occ-1/edit',
      routes: [
        GoRoute(
          path: '/tasks/:occurrenceId',
          builder: (_, _) => const Text('detalle'),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (context, state) => TaskEditScreen(
                occurrenceId: state.pathParameters['occurrenceId']!,
              ),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          taskDetailOccurrenceProvider(
            'occ-1',
          ).overrideWith((ref) async => _occurrence()),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expectNoRenderErrors(tester);
    expect(find.byType(TextFormField), findsNWidgets(3));
    expect(
      find.textContaining('La fecha modificará únicamente esta ocurrencia.'),
      findsOneWidget,
    );
  });

  for (final width in [768.0, 1200.0]) {
    testWidgets('acciones de tarea a $width sin PNG', (tester) async {
      setSize(tester, width);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            appBar: AppBar(title: const Text('Tareas y Agenda')),
            body: Center(child: TaskRowActions(occurrence: _occurrence())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectNoRenderErrors(tester);
      expect(find.byTooltip('Editar tarea'), findsOneWidget);
      expect(find.byTooltip('Eliminar tarea'), findsOneWidget);
    });
  }

  for (final width in [768.0, 1200.0]) {
    testWidgets('diálogo de proyecto a $width sin PNG', (tester) async {
      setSize(tester, width);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [..._projectOverrides()],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ProjectsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expectNoRenderErrors(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ProjectForm), findsOneWidget);
    });
  }

  for (final modo in ['claro', 'oscuro']) {
    testWidgets('diálogo Nueva herramienta en $modo sin PNG', (tester) async {
      setSize(tester, 1200);
      final dark = modo == 'oscuro';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [..._projectOverrides()],
          child: MaterialApp(
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            home: const ProjectDetailScreen(projectId: 'p1'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Herramientas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Añadir herramienta'));
      await tester.pumpAndSettle();
      expectNoRenderErrors(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      final title = tester.widget<Text>(find.text('Nueva herramienta'));
      final expected = dark
          ? AppTheme.dark().colorScheme.onSurface
          : AppTheme.light().colorScheme.onSurface;
      expect(title.style?.color, expected);
    });
  }
}
