import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';

enum SearchKind { project, task, event, subscription }

class SearchHit {
  const SearchHit({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    this.targetRoute,
  });

  final SearchKind kind;
  final String id;
  final String title;
  final String subtitle;
  final String? targetRoute;
}

/// Convierte una tarea y sus ocurrencias en un resultado de búsqueda.
///
/// La ruta `/tasks/:occurrenceId` abre una fecha concreta, no la serie de
/// `tasks`. Por eso el identificador y el destino se construyen siempre con
/// `task_occurrences.id`; usar `tasks.id` llevaría a un detalle inexistente.
///
/// Una tarea recurrente tiene varias ocurrencias y la búsqueda devuelve un solo
/// resultado por tarea: la primera ocurrencia abierta (pendiente o en progreso)
/// o, si todas están cerradas, la más reciente.
SearchHit? taskSearchHitFromTask(
  Map<String, dynamic> task,
  List<Map<String, dynamic>> occurrences,
) {
  final taskId = task['id'];
  final title = task['title'];
  if (taskId is! String || title is! String) return null;

  final ownOccurrences =
      occurrences
          .where((occurrence) => occurrence['task_id'] == taskId)
          .toList()
        ..sort((a, b) => _dueDate(a).compareTo(_dueDate(b)));
  if (ownOccurrences.isEmpty) return null;

  final chosen = ownOccurrences.firstWhere(
    (occurrence) =>
        occurrence['status'] == 'pending' ||
        occurrence['status'] == 'in_progress',
    orElse: () => ownOccurrences.last,
  );
  final occurrenceId = chosen['id'];
  if (occurrenceId is! String) return null;

  final description = task['description'] as String? ?? '';
  return SearchHit(
    kind: SearchKind.task,
    id: occurrenceId,
    title: title,
    subtitle: description.isEmpty ? 'Tarea' : description,
    targetRoute: '/tasks/$occurrenceId',
  );
}

String _dueDate(Map<String, dynamic> occurrence) =>
    occurrence['due_date'] as String? ?? '';

class SearchRepository {
  SearchRepository(this._client);

  final SupabaseClient _client;

  Future<List<SearchHit>> search(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.length < 2) return const [];
    final pattern = '%${query.replaceAll('%', '\\%').replaceAll('_', '\\_')}%';
    final hits = <SearchHit>[];

    try {
      final projects = await _client
          .from('projects')
          .select('id, name, description')
          .or('name.ilike.$pattern,description.ilike.$pattern')
          .limit(20);
      for (final r in projects) {
        final m = Map<String, dynamic>.from(r as Map);
        hits.add(
          SearchHit(
            kind: SearchKind.project,
            id: m['id'] as String,
            title: m['name'] as String,
            subtitle: m['description'] as String? ?? 'Proyecto',
            targetRoute: '/projects/${m['id']}',
          ),
        );
      }

      final tasks = await _client
          .from('tasks')
          .select('id, title, description, project_id')
          .or('title.ilike.$pattern,description.ilike.$pattern')
          .limit(20);
      final taskRows = tasks
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      final taskIds = taskRows
          .map((task) => task['id'])
          .whereType<String>()
          .toList();
      final occurrences = taskIds.isEmpty
          ? const <Map<String, dynamic>>[]
          : (await _client
                    .from('task_occurrences')
                    .select('id, task_id, due_date, status')
                    .inFilter('task_id', taskIds)
                    .order('due_date'))
                .map((r) => Map<String, dynamic>.from(r as Map))
                .toList();
      for (final task in taskRows) {
        final hit = taskSearchHitFromTask(task, occurrences);
        if (hit != null) hits.add(hit);
      }

      final events = await _client
          .from('events')
          .select('id, title, starts_at')
          .ilike('title', pattern)
          .limit(20);
      for (final r in events) {
        final m = Map<String, dynamic>.from(r as Map);
        hits.add(
          SearchHit(
            kind: SearchKind.event,
            id: m['id'] as String,
            title: m['title'] as String,
            subtitle: 'Agenda',
            targetRoute: '/agenda',
          ),
        );
      }

      final subscriptions = await _client
          .from('subscriptions')
          .select('id, name, provider')
          .ilike('name', pattern)
          .limit(20);
      for (final r in subscriptions) {
        final m = Map<String, dynamic>.from(r as Map);
        hits.add(
          SearchHit(
            kind: SearchKind.subscription,
            id: m['id'] as String,
            title: m['name'] as String,
            subtitle: m['provider'] as String? ?? 'Suscripción',
            targetRoute: '/shared',
          ),
        );
      }
    } on AppFailure {
      rethrow;
    } catch (_) {
      throw const ServerFailure('No se pudo completar la búsqueda.');
    }
    return hits;
  }
}
