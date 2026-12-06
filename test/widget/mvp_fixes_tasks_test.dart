import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:diauno/core/errors/app_failure.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/domain/task.dart';
import 'package:diauno/features/tasks/presentation/task_edit_screen.dart';

typedef _AtomicCall = ({
  String taskId,
  String occurrenceId,
  String title,
  String description,
  Date dueDate,
});

class _FakeTaskActions extends TaskActions {
  TaskItem? legacyUpdated;
  String? rescheduledId;
  Date? rescheduledDate;
  String? deleted;
  String? deletedOccurrence;
  _AtomicCall? atomic;
  int atomicCalls = 0;
  Object? failure;
  Object? atomicFailure;

  @override
  Future<void> updateDetails(
    TaskItem task, {
    required String title,
    required String description,
  }) async {
    legacyUpdated = task.copyWith(title: title, description: description);
  }

  @override
  Future<void> rescheduleOccurrence(String occurrenceId, Date dueDate) async {
    rescheduledId = occurrenceId;
    rescheduledDate = dueDate;
  }

  @override
  Future<void> updateTaskAndOccurrence({
    required String taskId,
    required String occurrenceId,
    required String title,
    required String description,
    required Date dueDate,
  }) async {
    atomicCalls++;
    if (atomicFailure != null) throw atomicFailure!;
    atomic = (
      taskId: taskId,
      occurrenceId: occurrenceId,
      title: title,
      description: description,
      dueDate: dueDate,
    );
  }

  @override
  Future<void> delete(String id) async {
    if (failure != null) throw failure!;
    deleted = id;
  }

  @override
  Future<void> deleteOccurrence(String occurrenceId, String taskId) async {
    if (failure != null) throw failure!;
    deletedOccurrence = occurrenceId;
  }
}

TaskItem _task({Recurrence recurrence = Recurrence.weekly}) => TaskItem(
  id: 'task-1',
  title: 'Regar las plantas',
  description: 'Riego del jardín communal',
  priority: TaskPriority.medium,
  recurrence: recurrence,
  recurrenceInterval: 2,
  startDate: const Date(2026, 1, 1),
  projectId: 'project-1',
  createdBy: 'owner-1',
  estimatedMinutes: 10,
);

TaskOccurrence _occurrence({
  TaskItem? task,
  String id = 'occ-1',
  Date date = const Date(2026, 3, 15),
}) => TaskOccurrence(
  id: id,
  taskId: 'task-1',
  dueDate: date,
  status: TaskStatus.pending,
  task: task ?? _task(),
);

Widget _editApp(
  _FakeTaskActions actions,
  TaskOccurrence occurrence, {
  ThemeData? theme,
}) {
  final router = GoRouter(
    initialLocation: '/tasks/${occurrence.id}/edit',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Text('origen')),
      GoRoute(
        path: '/tasks/:occurrenceId',
        builder: (_, _) => const Text('detalle de tarea'),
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
  return ProviderScope(
    overrides: [
      taskActionsProvider.overrideWith(() => actions),
      taskDetailOccurrenceProvider(
        occurrence.id,
      ).overrideWith((ref) async => occurrence),
      taskCommentsProvider(
        occurrence.id,
      ).overrideWith((ref) async => <TaskComment>[]),
      taskEvidenceProvider(
        occurrence.id,
      ).overrideWith((ref) async => <(String id, String name, String path)>[]),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      theme: theme ?? AppTheme.light(),
    ),
  );
}

Widget _actionsApp(
  _FakeTaskActions actions, {
  required List<TaskOccurrence> occurrences,
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final occurrence in occurrences)
                  TaskRowActions(occurrence: occurrence),
              ],
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/tasks/:occurrenceId/edit',
        builder: (_, _) => const Text('formulario de edición'),
      ),
    ],
  );
  return ProviderScope(
    overrides: [taskActionsProvider.overrideWith(() => actions)],
    child: MaterialApp.router(routerConfig: router, theme: AppTheme.light()),
  );
}

void main() {
  group('edición atómica de tareas', () {
    testWidgets(
      'precarga la fecha y guarda título, descripción y fecha juntos',
      (tester) async {
        final actions = _FakeTaskActions();
        await tester.pumpWidget(_editApp(actions, _occurrence()));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(3));
        expect(
          tester.widget<TextFormField>(fields.at(0)).controller!.text,
          'Regar las plantas',
        );
        expect(
          tester.widget<TextFormField>(fields.at(1)).controller!.text,
          'Riego del jardín communal',
        );
        expect(
          tester.widget<TextFormField>(fields.at(2)).controller!.text,
          '2026-03-15',
        );
        expect(
          find.text(
            'El título y la descripción se aplicarán a toda la serie. '
            'La fecha modificará únicamente esta ocurrencia.',
          ),
          findsOneWidget,
        );

        await tester.enterText(fields.at(0), 'Regar el jardín');
        await tester.enterText(fields.at(2), '2026-04-20');
        await tester.ensureVisible(find.text('Guardar cambios'));
        await tester.tap(find.text('Guardar cambios'));
        await tester.pumpAndSettle();

        expect(actions.atomicCalls, 1);
        expect(actions.atomic!.taskId, 'task-1');
        expect(actions.atomic!.occurrenceId, 'occ-1');
        expect(actions.atomic!.title, 'Regar el jardín');
        expect(actions.atomic!.description, 'Riego del jardín communal');
        expect(actions.atomic!.dueDate.iso, '2026-04-20');
        expect(actions.legacyUpdated, isNull);
        expect(actions.rescheduledId, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('valida título y formato de fecha antes de guardar', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      await tester.pumpWidget(_editApp(actions, _occurrence()));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), '   ');
      await tester.enterText(fields.at(2), '20/04/2026');
      await tester.tap(find.text('Guardar cambios'));
      await tester.pump();

      expect(find.text('Escribe un título'), findsOneWidget);
      expect(find.text('Usa el formato YYYY-MM-DD.'), findsOneWidget);
      expect(actions.atomicCalls, 0);
    });

    testWidgets('muestra errores de permisos sin filtrar detalles', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      actions.atomicFailure = const PermissionFailure();
      await tester.pumpWidget(
        _editApp(actions, _occurrence(), theme: AppTheme.dark()),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Guardar cambios'));
      await tester.tap(find.text('Guardar cambios'));
      await tester.pumpAndSettle();

      expect(
        find.text('No tienes permiso para realizar esta acción.'),
        findsOneWidget,
      );
      final expected = AppTheme.dark().colorScheme.error;
      final errorText = tester.widget<Text>(
        find.text('No tienes permiso para realizar esta acción.'),
      );
      expect(errorText.style?.color, expected);
    });

    testWidgets(
      'fecha duplicada revierte toda la edición en una sola llamada',
      (tester) async {
        final actions = _FakeTaskActions();
        actions.atomicFailure = const ConflictFailure(
          'Esta tarea ya tiene una ocurrencia en esa fecha.',
        );
        await tester.pumpWidget(_editApp(actions, _occurrence()));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'Título que no debe guardarse');
        await tester.enterText(fields.at(2), '2026-03-22');
        await tester.ensureVisible(find.text('Guardar cambios'));
        await tester.tap(find.text('Guardar cambios'));
        await tester.pumpAndSettle();

        expect(actions.atomicCalls, 1);
        expect(
          find.text('Esta tarea ya tiene una ocurrencia en esa fecha.'),
          findsOneWidget,
        );
        expect(actions.legacyUpdated, isNull);
        expect(actions.rescheduledId, isNull);
      },
    );
  });

  group('borrado de tareas recurrentes', () {
    testWidgets('tarea sin recurrencia confirma la eliminación completa', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      final occurrence = _occurrence(task: _task(recurrence: Recurrence.none));
      await tester.pumpWidget(_editApp(actions, occurrence));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Eliminar tarea'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar tarea completa'), findsOneWidget);
      expect(
        find.textContaining('¿Eliminar «Regar las plantas»?'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Se eliminará esta tarea y todas sus ocurrencias, junto con los '
          'comentarios, evidencias y registros de tiempo asociados. '
          'El historial y los puntos del Jardín se conservarán.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(actions.deleted, isNull);

      await tester.tap(find.byTooltip('Eliminar tarea'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(actions.deleted, 'task-1');
      expect(find.text('Tarea eliminada: Regar las plantas'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('serie recurrente ofrece borrar ocurrencia o tarea completa', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      await tester.pumpWidget(
        _actionsApp(actions, occurrences: [_occurrence()]),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Eliminar tarea'));
      await tester.pumpAndSettle();
      expect(find.text('¿Eliminar «Regar las plantas»?'), findsOneWidget);
      expect(find.text('Eliminar esta ocurrencia'), findsOneWidget);
      expect(find.text('Eliminar tarea completa'), findsOneWidget);

      await tester.tap(find.text('Eliminar esta ocurrencia'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(actions.deletedOccurrence, 'occ-1');
      expect(actions.deleted, isNull);
      expect(
        find.text('Ocurrencia eliminada: Regar las plantas'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });

    testWidgets('elegir tarea completa pide la confirmación explícita', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      await tester.pumpWidget(
        _actionsApp(actions, occurrences: [_occurrence()]),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Eliminar tarea'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar tarea completa'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar tarea completa'), findsOneWidget);

      await tester.tap(find.text('Eliminar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(actions.deleted, 'task-1');
      expect(actions.deletedOccurrence, isNull);
      await tester.pumpAndSettle();
    });

    testWidgets('borrar una ocurrencia conserva las demás de la serie', (
      tester,
    ) async {
      final actions = _FakeTaskActions();
      await tester.pumpWidget(
        _actionsApp(
          actions,
          occurrences: [
            _occurrence(),
            _occurrence(id: 'occ-2', date: const Date(2026, 3, 29)),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final deleteButtons = find.byTooltip('Eliminar tarea');
      expect(deleteButtons, findsNWidgets(2));
      await tester.tap(deleteButtons.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar esta ocurrencia'));
      await tester.pumpAndSettle();

      expect(actions.deletedOccurrence, 'occ-1');
      expect(actions.deleted, isNull);
      // La segunda fila sigue en pantalla: sólo se borró la fecha elegida.
      expect(deleteButtons, findsNWidgets(2));
    });
  });

  group('acciones compartidas de tareas', () {
    testWidgets('el icono de editar abre la misma ruta desde cualquier vista', (
      tester,
    ) async {
      await tester.pumpWidget(
        _actionsApp(_FakeTaskActions(), occurrences: [_occurrence()]),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Editar tarea'));
      await tester.pumpAndSettle();
      expect(find.text('formulario de edición'), findsOneWidget);
    });

    test('Tareas y Agenda comparten el mismo componente de acciones', () {
      final agenda = File(
        'lib/features/agenda/presentation/agenda_screen.dart',
      ).readAsStringSync();
      final projectTasks = File(
        'lib/features/projects/presentation/projects_screens.dart',
      ).readAsStringSync();
      final detail = File(
        'lib/features/tasks/presentation/task_screens.dart',
      ).readAsStringSync();
      final router = File('lib/core/router/app_router.dart').readAsStringSync();
      expect(agenda, contains('TaskRowActions(occurrence: o)'));
      expect(projectTasks, contains('TaskRowActions(occurrence: o)'));
      expect(detail, contains('TaskRowActions(occurrence: occurrence)'));
      expect(router, contains("path: '/tasks/:occurrenceId/edit'"));
    });
  });
}
