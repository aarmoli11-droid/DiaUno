import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/features/search/data/search_repository.dart';

class _RouteClient extends http.BaseClient {
  _RouteClient(this._handler);

  final Future<http.Response> Function(http.BaseRequest request) _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _handler(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }
}

SupabaseClient _client(_RouteClient httpClient) => SupabaseClient(
  'http://127.0.0.1:54321',
  'test-anon-key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
  httpClient: httpClient,
);

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

_RouteClient _mockClient(Map<String, Object> responses, List<Uri> requests) {
  return _RouteClient((request) async {
    requests.add(request.url);
    return _json(responses[request.url.path] ?? const <Object>[]);
  });
}

Map<String, Object> _responses({
  Object projects = const <Object>[],
  Object tasks = const <Object>[],
  Object taskOccurrences = const <Object>[],
  Object events = const <Object>[],
  Object subscriptions = const <Object>[],
}) => {
  '/rest/v1/projects': projects,
  '/rest/v1/tasks': tasks,
  '/rest/v1/task_occurrences': taskOccurrences,
  '/rest/v1/events': events,
  '/rest/v1/subscriptions': subscriptions,
};

Map<String, Object?> _task({String id = 'task-1'}) => {
  'id': id,
  'title': 'Revisar plan',
  'description': 'Pendiente semanal',
  'project_id': null,
};

void main() {
  test('una tarea individual usa el id de su ocurrencia', () async {
    final requests = <Uri>[];
    final client = _client(
      _mockClient(
        _responses(
          tasks: [_task()],
          taskOccurrences: [
            {
              'id': 'occ-1',
              'task_id': 'task-1',
              'due_date': '2026-01-10',
              'status': 'pending',
            },
          ],
        ),
        requests,
      ),
    );

    final hits = await SearchRepository(client).search('revisar');

    expect(hits, hasLength(1));
    expect(hits.single.kind, SearchKind.task);
    expect(hits.single.id, 'occ-1');
    expect(hits.single.targetRoute, '/tasks/occ-1');
    expect(hits.single.title, 'Revisar plan');

    final occurrenceRequest = requests.singleWhere(
      (url) => url.path == '/rest/v1/task_occurrences',
    );
    expect(occurrenceRequest.queryParameters['select'], contains('task_id'));
    expect(occurrenceRequest.queryParameters['task_id'], 'in.("task-1")');
  });

  test(
    'una tarea de proyecto abre su ocurrencia, no la pestaña del proyecto',
    () async {
      final requests = <Uri>[];
      final client = _client(
        _mockClient(
          _responses(
            tasks: [
              {
                'id': 'task-1',
                'title': 'Revisar plan',
                'description': 'Pendiente semanal',
                'project_id': 'project-1',
              },
            ],
            taskOccurrences: [
              {
                'id': 'occ-1',
                'task_id': 'task-1',
                'due_date': '2026-01-10',
                'status': 'pending',
              },
            ],
          ),
          requests,
        ),
      );

      final hits = await SearchRepository(client).search('revisar');

      expect(hits, hasLength(1));
      expect(hits.single.targetRoute, '/tasks/occ-1');
    },
  );

  test('una tarea recurrente abre su primera ocurrencia abierta', () async {
    final requests = <Uri>[];
    final client = _client(
      _mockClient(
        _responses(
          tasks: [_task()],
          taskOccurrences: [
            {
              'id': 'occ-1',
              'task_id': 'task-1',
              'due_date': '2026-01-03',
              'status': 'completed',
            },
            {
              'id': 'occ-2',
              'task_id': 'task-1',
              'due_date': '2026-01-10',
              'status': 'in_progress',
            },
            {
              'id': 'occ-3',
              'task_id': 'task-1',
              'due_date': '2026-01-17',
              'status': 'pending',
            },
          ],
        ),
        requests,
      ),
    );

    final hits = await SearchRepository(client).search('revisar');

    expect(
      hits,
      hasLength(1),
      reason: 'una tarea no debe repetirse por ocurrencia',
    );
    expect(hits.single.id, 'occ-2');
    expect(hits.single.targetRoute, '/tasks/occ-2');
  });

  test(
    'si todas las ocurrencias están cerradas abre la más reciente',
    () async {
      final requests = <Uri>[];
      final client = _client(
        _mockClient(
          _responses(
            tasks: [_task()],
            taskOccurrences: [
              {
                'id': 'occ-1',
                'task_id': 'task-1',
                'due_date': '2026-01-03',
                'status': 'completed',
              },
              {
                'id': 'occ-2',
                'task_id': 'task-1',
                'due_date': '2026-01-10',
                'status': 'cancelled',
              },
            ],
          ),
          requests,
        ),
      );

      final hits = await SearchRepository(client).search('revisar');

      expect(hits.single.id, 'occ-2');
      expect(hits.single.targetRoute, '/tasks/occ-2');
    },
  );

  test('omite tareas sin ocurrencias accesibles', () async {
    final requests = <Uri>[];
    final client = _client(_mockClient(_responses(tasks: [_task()]), requests));

    final hits = await SearchRepository(client).search('revisar');

    expect(hits, isEmpty);
  });

  test(
    'mantiene intactos los resultados de proyectos y otros módulos',
    () async {
      final requests = <Uri>[];
      final client = _client(
        _mockClient(
          _responses(
            projects: [
              {
                'id': 'project-1',
                'name': 'Proyecto uno',
                'description': 'Descripción del proyecto',
              },
            ],
            events: [
              {'id': 'event-1', 'title': 'Reunión', 'starts_at': '2026-01-01'},
            ],
            subscriptions: [
              {'id': 'sub-1', 'name': 'Servicio', 'provider': 'Proveedor'},
            ],
          ),
          requests,
        ),
      );

      final hits = await SearchRepository(client).search('pro');

      expect(hits.map((hit) => hit.kind), [
        SearchKind.project,
        SearchKind.event,
        SearchKind.subscription,
      ]);
      expect(hits.map((hit) => hit.targetRoute), [
        '/projects/project-1',
        '/agenda',
        '/shared',
      ]);
      expect(hits.first.id, 'project-1');
      expect(
        requests.where((url) => url.path == '/rest/v1/task_occurrences'),
        isEmpty,
        reason: 'sin tareas no se consultan ocurrencias',
      );
    },
  );
}
