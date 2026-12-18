import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/money_x.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../projects/application/projects_controller.dart';
import '../../projects/domain/project.dart';
import '../application/time_controller.dart';
import '../data/time_repository.dart';

class TimeScreen extends ConsumerStatefulWidget {
  const TimeScreen({super.key});

  @override
  ConsumerState<TimeScreen> createState() => _TimeScreenState();
}

class _TimeScreenState extends ConsumerState<TimeScreen> {
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  DateTime? _startedAt;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _startedAt == null) return;
      setState(() => _elapsed = DateTime.now().difference(_startedAt!));
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _startTimer() async {
    try {
      final list = await ref.read(projectsProvider.future);
      if (list.isEmpty) {
        _showError('Crea un proyecto antes de iniciar el temporizador.');
        return;
      }
      await ref
          .read(timeActionsProvider.notifier)
          .start(projectId: list.first.id);
      ref.invalidate(activeTimerProvider);
    } catch (e) {
      _showError('No se pudo iniciar el temporizador: ${errorMessageFor(e)}');
    }
  }

  Future<void> _stopTimer(String id) async {
    try {
      await ref.read(timeActionsProvider.notifier).stop(id);
      if (!mounted) return;
      setState(() {
        _startedAt = null;
        _elapsed = Duration.zero;
      });
    } catch (e) {
      _showError('No se pudo detener el temporizador: ${errorMessageFor(e)}');
    }
  }

  Future<void> _confirmDeleteEntry(TimeEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar registro'),
        content: const Text(
          '¿Eliminar este registro de tiempo? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(timeActionsProvider.notifier).delete(entry.id);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Registro eliminado.')));
    } catch (e) {
      _showError('No se pudo eliminar el registro: ${errorMessageFor(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    final active = ref.watch(activeTimerProvider);
    final entries = ref.watch(timeEntriesProvider);
    final activeEntry = active.value;
    if (activeEntry != null && _startedAt == null) {
      _startedAt = activeEntry.startedAt.toLocal();
      _elapsed = DateTime.now().difference(_startedAt!);
    }
    if (activeEntry == null) _startedAt = null;

    return Scaffold(
      appBar: AppBar(title: const Text('Tiempo')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.xxl),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      border: Border.all(color: p.border),
                    ),
                    child: Column(
                      children: [
                        Text(
                          formatDuration(_elapsed.inSeconds),
                          style: Theme.of(context).textTheme.displayLarge
                              ?.copyWith(color: p.primary, fontSize: 46),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          activeEntry == null
                              ? 'Sin temporizador activo'
                              : 'Temporizador en curso',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: p.textSecondary),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        if (activeEntry == null)
                          FilledButton.icon(
                            onPressed: _startTimer,
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Iniciar temporizador'),
                          )
                        else
                          OutlinedButton.icon(
                            onPressed: () => _stopTimer(activeEntry.id),
                            icon: const Icon(Icons.stop),
                            label: const Text('Detener y guardar'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Registro manual',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const _ManualTimeDialog(),
                    ),
                    icon: const Icon(Icons.add_circle_outline),
                    label: const Text('Añadir tiempo manualmente'),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Registros',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AsyncView(
                    value: entries,
                    onRetry: () => ref.invalidate(timeEntriesProvider),
                    empty: (list) => list.isEmpty,
                    skeleton: const SkeletonList(itemCount: 4),
                    emptyBuilder: (context) => const EmptyState(
                      icon: Icons.timer_outlined,
                      title: 'Sin registros de tiempo',
                      message:
                          'Inicia un temporizador o añade un registro manual para verlo aquí.',
                    ),
                    builder: (context, list) => Column(
                      children: list
                          .map(
                            (e) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                e.isManual ? Icons.edit_calendar : Icons.timer,
                                size: 18,
                              ),
                              title: Text(
                                e.description.isEmpty
                                    ? (e.projectId == null
                                          ? 'Tiempo registrado'
                                          : 'Proyecto')
                                    : e.description,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              subtitle: Text(
                                DateFormat(
                                  'd MMM',
                                  'es',
                                ).format(e.startedAt.toLocal()),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(formatDuration(e.durationSeconds)),
                                  IconButton(
                                    tooltip: 'Eliminar registro',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => _confirmDeleteEntry(e),
                                  ),
                                ],
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Diálogo de registro manual con controladores propios que se liberan al
/// cerrar y errores traducidos a mensajes seguros.
class _ManualTimeDialog extends ConsumerStatefulWidget {
  const _ManualTimeDialog();

  @override
  ConsumerState<_ManualTimeDialog> createState() => _ManualTimeDialogState();
}

class _ManualTimeDialogState extends ConsumerState<_ManualTimeDialog> {
  final _hours = TextEditingController(text: '1');
  final _minutes = TextEditingController(text: '0');
  final _description = TextEditingController();
  String? _projectId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _projectId = ref.read(projectsProvider).value?.firstOrNull?.id;
    // Si los proyectos aún están cargando, selecciona el primero en cuanto
    // lleguen para que el registro manual no quede bloqueado sin motivo.
    ref.listenManual(projectsProvider, (previous, next) {
      if (!mounted || _projectId != null) return;
      final first = next.value?.firstOrNull?.id;
      if (first != null) setState(() => _projectId = first);
    });
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final hours = int.tryParse(_hours.text.trim()) ?? 0;
    final minutes = int.tryParse(_minutes.text.trim()) ?? 0;
    final duration = Duration(hours: hours, minutes: minutes);
    if (hours < 0 || minutes < 0 || duration.inSeconds <= 0) {
      setState(() => _error = 'Indica una duración válida (horas y minutos).');
      return;
    }
    if (_projectId == null) {
      setState(() => _error = 'Indica una duración y un proyecto.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(timeActionsProvider.notifier)
          .addManual(
            duration: duration,
            date: DateTime.now(),
            projectId: _projectId,
            description: _description.text.trim(),
          );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = errorMessageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final selected = projects.any((p) => p.id == _projectId)
        ? _projectId
        : null;
    return AlertDialog(
      title: const Text('Registro manual'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String?>(
              key: ValueKey(
                'manual-project-${selected ?? 'none'}-${projects.length}',
              ),
              initialValue: selected,
              decoration: const InputDecoration(labelText: 'Proyecto'),
              items: [
                for (final p in projects)
                  DropdownMenuItem<String?>(value: p.id, child: Text(p.name)),
              ],
              onChanged: (v) => setState(() {
                _projectId = v;
                _error = null;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _hours,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Horas'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _minutes,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Minutos'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _description,
              decoration: const InputDecoration(labelText: 'Descripción'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
