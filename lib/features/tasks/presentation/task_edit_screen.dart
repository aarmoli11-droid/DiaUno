import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/date_x.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/skeleton.dart';
import '../application/tasks_controller.dart';
import '../domain/task.dart';

/// Acción elegida por el usuario al borrar una tarea recurrente.
enum TaskDeleteChoice { occurrence, wholeTask }

void _showTaskError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final failure = error is AppFailure ? error : mapPostgrestError(error);
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(failure.message)));
}

/// Confirmación de la tarea completa: se nombra siempre y se explica que se
/// borran todas las ocurrencias, pero no el historial del jardín.
Future<bool> confirmDeleteWholeTask(BuildContext context, String title) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Eliminar tarea completa'),
      content: Text(
        '¿Eliminar «$title»?\n\n'
        'Se eliminará esta tarea y todas sus ocurrencias, junto con los '
        'comentarios, evidencias y registros de tiempo asociados. '
        'El historial y los puntos del Jardín se conservarán.',
        style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
          color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Alias conservado para callers antiguos: hoy siempre borra la tarea completa.
Future<bool> confirmDeleteTask(BuildContext context, String title) =>
    confirmDeleteWholeTask(context, title);

/// Para una serie recurrente se ofrecen las dos acciones antes de escribir.
Future<TaskDeleteChoice?> chooseRecurringTaskDelete(
  BuildContext context,
  String title,
) async {
  return showDialog<TaskDeleteChoice>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: Text('¿Eliminar «$title»?'),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Text(
            'Esta tarea es recurrente. Elige qué quieres eliminar.',
            style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
              color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(dialogContext, TaskDeleteChoice.occurrence),
          child: const Text('Eliminar esta ocurrencia'),
        ),
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(dialogContext, TaskDeleteChoice.wholeTask),
          child: const Text('Eliminar tarea completa'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
}

Future<bool> deleteWholeTaskWithFeedback(
  BuildContext context,
  WidgetRef ref,
  TaskOccurrence occurrence,
) async {
  final title = occurrence.task?.title ?? 'esta tarea';
  if (!await confirmDeleteWholeTask(context, title)) return false;
  try {
    await ref.read(taskActionsProvider.notifier).delete(occurrence.taskId);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Tarea eliminada: $title')));
    }
    return true;
  } catch (e) {
    if (!context.mounted) return false;
    _showTaskError(context, e);
    return false;
  }
}

/// Borra sólo `task_occurrences.id`. La tarea y sus demás fechas siguen ahí;
/// los eventos del jardín pasan a `occurrence_id = NULL` y conservan puntos.
Future<bool> deleteOccurrenceWithFeedback(
  BuildContext context,
  WidgetRef ref,
  TaskOccurrence occurrence,
) async {
  final title = occurrence.task?.title ?? 'esta tarea';
  try {
    await ref
        .read(taskActionsProvider.notifier)
        .deleteOccurrence(occurrence.id, occurrence.taskId);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Ocurrencia eliminada: $title')));
    }
    return true;
  } catch (e) {
    if (!context.mounted) return false;
    _showTaskError(context, e);
    return false;
  }
}

/// Punto de entrada compartido por Agenda, Tareas y el detalle.
///
/// Las tareas recurrentes ofrecen las dos acciones; las demás conservan el
/// borrado habitual de la tarea completa.
Future<bool> deleteTaskWithFeedback(
  BuildContext context,
  WidgetRef ref,
  TaskOccurrence occurrence,
) async {
  final recurrence = occurrence.task?.recurrence;
  if (recurrence == null || recurrence == Recurrence.none) {
    return deleteWholeTaskWithFeedback(context, ref, occurrence);
  }

  final title = occurrence.task?.title ?? 'esta tarea';
  final choice = await chooseRecurringTaskDelete(context, title);
  if (!context.mounted) return false;
  if (choice == TaskDeleteChoice.occurrence) {
    return deleteOccurrenceWithFeedback(context, ref, occurrence);
  }
  if (choice == TaskDeleteChoice.wholeTask) {
    return deleteWholeTaskWithFeedback(context, ref, occurrence);
  }
  return false;
}

/// Acciones reutilizables en las listas de Tareas y Agenda.
class TaskRowActions extends ConsumerWidget {
  const TaskRowActions({required this.occurrence, super.key});

  final TaskOccurrence occurrence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Editar tarea',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => context.push('/tasks/${occurrence.id}/edit'),
        ),
        IconButton(
          tooltip: 'Eliminar tarea',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => deleteTaskWithFeedback(context, ref, occurrence),
        ),
      ],
    );
  }
}

/// Formulario único de edición. Accesible desde Tareas, Agenda y el detalle.
class TaskEditScreen extends ConsumerStatefulWidget {
  const TaskEditScreen({required this.occurrenceId, super.key});

  final String occurrenceId;

  @override
  ConsumerState<TaskEditScreen> createState() => _TaskEditScreenState();
}

class _TaskEditScreenState extends ConsumerState<TaskEditScreen> {
  @override
  Widget build(BuildContext context) {
    final occurrenceAsync = ref.watch(
      taskDetailOccurrenceProvider(widget.occurrenceId),
    );
    return AsyncView(
      value: occurrenceAsync,
      onRetry: () =>
          ref.invalidate(taskDetailOccurrenceProvider(widget.occurrenceId)),
      skeleton: Scaffold(
        appBar: AppBar(title: const Text('Editar tarea')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: const SkeletonForm(fieldCount: 4),
          ),
        ),
      ),
      builder: (context, occurrence) {
        if (occurrence == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Editar tarea')),
            body: const Center(
              child: Text('Esta tarea ya no está disponible.'),
            ),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('Editar tarea'),
            actions: [
              IconButton(
                tooltip: 'Eliminar tarea',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final navigator = Navigator.of(context);
                  final deleted = await deleteTaskWithFeedback(
                    context,
                    ref,
                    occurrence,
                  );
                  if (deleted && mounted) navigator.pop();
                },
              ),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: _TaskEditFields(
                key: ValueKey(occurrence.id),
                occurrence: occurrence,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TaskEditFields extends ConsumerStatefulWidget {
  const _TaskEditFields({required this.occurrence, super.key});

  final TaskOccurrence occurrence;

  @override
  ConsumerState<_TaskEditFields> createState() => _TaskEditFieldsState();
}

class _TaskEditFieldsState extends ConsumerState<_TaskEditFields> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _description;
  late final TextEditingController _date;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.occurrence.task?.title ?? '');
    _description = TextEditingController(
      text: widget.occurrence.task?.description ?? '',
    );
    // La fecha que ve el usuario es la de la ocurrencia, no `tasks.start_date`.
    _date = TextEditingController(text: widget.occurrence.dueDate.iso);
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final initial =
        Date.tryParse(_date.text.trim())?.toDateTime() ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (picked != null && mounted) {
      setState(() => _date.text = Date.fromDateTime(picked).iso);
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final date = Date.tryParse(_date.text.trim());
    if (date == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Una sola llamada: si falla título, descripción o fecha, PostgreSQL
      // revierte todos los cambios. Nunca se hacen dos escrituras separadas.
      await ref
          .read(taskActionsProvider.notifier)
          .updateTaskAndOccurrence(
            taskId: widget.occurrence.taskId,
            occurrenceId: widget.occurrence.id,
            title: _title.text.trim(),
            description: _description.text.trim(),
            dueDate: date,
          );
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is AppFailure ? e.message : mapPostgrestError(e).message;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Form(
      key: _formKey,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                autofocus: true,
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: 'Título',
                  helperText: '',
                ),
                validator: (v) {
                  final value = v?.trim() ?? '';
                  if (value.isEmpty) return 'Escribe un título';
                  if (value.length > 160) return 'Máximo 160 caracteres';
                  return null;
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              TextFormField(
                controller: _description,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Descripción'),
              ),
              const SizedBox(height: AppSpacing.lg),
              TextFormField(
                controller: _date,
                keyboardType: TextInputType.datetime,
                decoration: InputDecoration(
                  labelText: 'Fecha de la ocurrencia',
                  hintText: 'YYYY-MM-DD',
                  suffixIcon: IconButton(
                    tooltip: 'Elegir fecha',
                    icon: const Icon(Icons.calendar_today),
                    onPressed: _pickDate,
                  ),
                ),
                validator: (v) => Date.tryParse(v?.trim() ?? '') == null
                    ? 'Usa el formato YYYY-MM-DD.'
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'El título y la descripción se aplicarán a toda la serie. '
                  'La fecha modificará únicamente esta ocurrencia.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(
                  _error!,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: errorColor),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              FilledButton(
                onPressed: _saving ? null : _submit,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Guardar cambios'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
