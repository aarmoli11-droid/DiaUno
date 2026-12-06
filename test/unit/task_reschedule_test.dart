import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/data/tasks_repository.dart';
import 'package:diauno/features/tasks/domain/task.dart';
import 'package:diauno/features/tasks/domain/task_rules.dart';

SupabaseClient _client() => SupabaseClient(
  'http://127.0.0.1:54321',
  'test-anon-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

class _TasksFake extends TasksRepository {
  _TasksFake() : super(_client());

  TaskItem? updated;
  String? deleted;
  String? deletedOccurrence;
  String? rescheduledId;
  Date? rescheduledDate;
  String? atomicTaskId;
  String? atomicOccurrenceId;
  String? atomicTitle;
  String? atomicDescription;
  Date? atomicDate;

  @override
  Future<void> updateTask(TaskItem task) async {
    updated = task;
  }

  @override
  Future<void> deleteTask(String id) async {
    deleted = id;
  }

  @override
  Future<void> deleteOccurrence(String occurrenceId) async {
    deletedOccurrence = occurrenceId;
  }

  @override
  Future<void> updateTaskAndOccurrence({
    required String taskId,
    required String occurrenceId,
    required String title,
    required String description,
    required Date dueDate,
  }) async {
    atomicTaskId = taskId;
    atomicOccurrenceId = occurrenceId;
    atomicTitle = title;
    atomicDescription = description;
    atomicDate = dueDate;
  }

  @override
  Future<void> rescheduleOccurrence(String occurrenceId, Date dueDate) async {
    rescheduledId = occurrenceId;
    rescheduledDate = dueDate;
  }
}

TaskItem _task() => TaskItem(
  id: 'task-1',
  title: 'Título original',
  description: 'Descripción original',
  priority: TaskPriority.high,
  recurrence: Recurrence.weekly,
  recurrenceInterval: 2,
  startDate: const Date(2026, 1, 1),
  projectId: 'project-1',
  createdBy: 'user-1',
  estimatedMinutes: 45,
);

List<TaskOccurrence> _series() => [
  TaskOccurrence(
    id: 'occ-1',
    taskId: 'task-1',
    dueDate: const Date(2026, 1, 1),
    status: TaskStatus.pending,
    task: _task(),
  ),
  TaskOccurrence(
    id: 'occ-2',
    taskId: 'task-1',
    dueDate: const Date(2026, 1, 15),
    status: TaskStatus.pending,
    task: _task(),
  ),
];

void main() {
  test('detecta fechas duplicadas sin contar la propia ocurrencia', () {
    final rows = [
      {'id': 'occ-1', 'due_date': '2026-01-01'},
      {'id': 'occ-2', 'due_date': '2026-01-08'},
    ];
    expect(hasDuplicateDueDate(rows, 'occ-1', const Date(2026, 1, 1)), isFalse);
    expect(hasDuplicateDueDate(rows, 'occ-1', const Date(2026, 1, 8)), isTrue);
  });

  test('copyWith conserva fecha, serie e historial al editar título', () {
    final updated = _task().copyWith(title: 'Nuevo', description: 'Otra');
    expect(updated.title, 'Nuevo');
    expect(updated.description, 'Otra');
    expect(updated.id, 'task-1');
    expect(updated.startDate.iso, '2026-01-01');
    expect(updated.recurrence, Recurrence.weekly);
    expect(updated.recurrenceInterval, 2);
    expect(updated.projectId, 'project-1');
    expect(updated.estimatedMinutes, 45);
  });

  test('editar, reprogramar y borrar refrescan las vistas derivadas', () async {
    final fake = _TasksFake();
    final container = ProviderContainer(
      overrides: [
        isOnlineProvider.overrideWithValue(true),
        tasksRepositoryProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);
    final revision = container.read(appDataRevisionProvider);
    final actions = container.read(taskActionsProvider.notifier);

    await actions.updateDetails(
      _task(),
      title: 'Nuevo título',
      description: 'Nueva descripción',
    );
    expect(fake.updated!.title, 'Nuevo título');
    expect(fake.updated!.description, 'Nueva descripción');
    expect(fake.updated!.startDate.iso, '2026-01-01');

    await actions.rescheduleOccurrence('occ-1', const Date(2026, 2, 10));
    expect(fake.rescheduledId, 'occ-1');
    expect(fake.rescheduledDate!.iso, '2026-02-10');

    await actions.delete('task-1');
    expect(fake.deleted, 'task-1');
    expect(container.read(appDataRevisionProvider), revision + 3);
  });

  test(
    'la edición atómica cambia una ocurrencia y deja las otras intactas',
    () async {
      final fake = _TasksFake();
      final container = ProviderContainer(
        overrides: [
          isOnlineProvider.overrideWithValue(true),
          tasksRepositoryProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(container.dispose);
      final revision = container.read(appDataRevisionProvider);
      final actions = container.read(taskActionsProvider.notifier);
      final series = _series();

      await actions.updateTaskAndOccurrence(
        taskId: 'task-1',
        occurrenceId: 'occ-1',
        title: 'Título de toda la serie',
        description: 'Descripción de toda la serie',
        dueDate: const Date(2026, 2, 10),
      );

      expect(fake.atomicTaskId, 'task-1');
      expect(fake.atomicOccurrenceId, 'occ-1');
      expect(fake.atomicTitle, 'Título de toda la serie');
      expect(fake.atomicDescription, 'Descripción de toda la serie');
      expect(fake.atomicDate!.iso, '2026-02-10');
      expect(fake.updated, isNull, reason: 'no debe haber segunda escritura');
      expect(
        fake.rescheduledId,
        isNull,
        reason: 'no debe haber segunda escritura',
      );
      expect(series.last.dueDate.iso, '2026-01-15');
      expect(series.first.task!.startDate.iso, '2026-01-01');

      await actions.deleteOccurrence('occ-1', 'task-1');
      expect(fake.deletedOccurrence, 'occ-1');
      expect(fake.deleted, isNull, reason: 'no se borra la tarea completa');
      expect(series.last.taskId, 'task-1');
      expect(container.read(appDataRevisionProvider), revision + 2);
    },
  );
}
