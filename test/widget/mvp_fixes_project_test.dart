import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:diauno/core/providers/core_providers.dart';
import 'package:diauno/core/theme/app_theme.dart';
import 'package:diauno/core/utils/date_x.dart';
import 'package:diauno/features/auth/application/auth_controller.dart';
import 'package:diauno/features/projects/application/projects_controller.dart';
import 'package:diauno/features/projects/data/project_extras_repository.dart';
import 'package:diauno/features/projects/domain/project.dart';
import 'package:diauno/features/projects/presentation/project_form.dart';
import 'package:diauno/features/projects/presentation/projects_screens.dart';
import 'package:diauno/features/tasks/application/tasks_controller.dart';
import 'package:diauno/features/tasks/domain/task.dart';

class _FakeProjectActions extends ProjectActions {
  final created = <Project>[];
  Project? updated;
  DateTime? expectedUpdatedAt;
  String? deleted;
  final tools = <({String projectId, String name, String url})>[];
  final updatedTools =
      <
        ({
          String projectId,
          String toolId,
          String name,
          String url,
          String description,
        })
      >[];
  final deletedTools = <({String projectId, String toolId})>[];
  Object? failure;

  @override
  Future<Project> create(Project project) async {
    if (failure != null) throw failure!;
    created.add(project);
    return project;
  }

  @override
  Future<void> update(Project project, DateTime expected) async {
    if (failure != null) throw failure!;
    updated = project;
    expectedUpdatedAt = expected;
  }

  @override
  Future<void> delete(String id) async {
    deleted = id;
  }

  @override
  Future<void> addTool({
    required String projectId,
    required String name,
    required String url,
    String description = '',
    String category = 'other',
  }) async {
    if (failure != null) throw failure!;
    tools.add((projectId: projectId, name: name, url: url));
  }

  @override
  Future<void> updateTool({
    required String projectId,
    required String toolId,
    required String name,
    required String url,
    String description = '',
    String category = 'other',
  }) async {
    if (failure != null) throw failure!;
    updatedTools.add((
      projectId: projectId,
      toolId: toolId,
      name: name,
      url: url,
      description: description,
    ));
  }

  @override
  Future<void> deleteTool(String projectId, String toolId) async {
    if (failure != null) throw failure!;
    deletedTools.add((projectId: projectId, toolId: toolId));
  }
}

Project _project() => Project(
  id: 'p1',
  ownerId: 'owner-1',
  name: 'Proyecto original',
  description: 'Descripción guardada',
  colorHex: '#5A4A86',
  iconName: 'folder',
  status: 'active',
  startDate: DateTime(2026, 1, 1),
  endDate: DateTime(2026, 12, 31),
  createdAt: DateTime(2025, 12, 1),
  updatedAt: DateTime(2026, 1, 15),
  progressPercent: 25,
  gardenPoints: 40,
  totalTasks: 4,
  completedTasks: 1,
);

void _setSize(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
  });
}

List<dynamic> _commonOverrides(
  _FakeProjectActions actions, {
  Project? detail,
  List<ExternalTool> tools = const [],
}) {
  return [
    currentUserProvider.overrideWithValue(null),
    projectsProvider.overrideWith(
      (ref) async => detail == null ? <Project>[] : <Project>[detail],
    ),
    projectActionsProvider.overrideWith(() => actions),
    projectDetailProvider(
      'p1',
    ).overrideWith((ref) async => detail ?? _project()),
    taskOccurrencesProvider.overrideWith(
      (ref, scope) async => <TaskOccurrence>[],
    ),
    projectToolsProvider.overrideWith((ref, id) async => tools),
    projectActivityProvider.overrideWith((ref, id) async => const []),
    projectMembersProvider.overrideWith(
      (ref, id) async => <(String id, String name, ProjectRole role)>[],
    ),
    isOnlineProvider.overrideWithValue(true),
  ];
}

Widget _app(
  _FakeProjectActions actions, {
  required ThemeData theme,
  Project? detail,
  bool detailScreen = false,
  List<ExternalTool> tools = const [],
}) {
  return ProviderScope(
    overrides: [..._commonOverrides(actions, detail: detail, tools: tools)],
    child: MaterialApp(
      theme: theme,
      home: detailScreen
          ? ProjectDetailScreen(projectId: 'p1')
          : const ProjectsScreen(),
    ),
  );
}

Future<void> _openCreateForm(WidgetTester tester) async {
  await tester.tap(find.byType(FloatingActionButton));
  await tester.pumpAndSettle();
}

void main() {
  group('formulario de proyectos adaptable', () {
    for (final width in [320.0, 360.0, 390.0]) {
      testWidgets('en ${width}px usa pantalla completa y botones visibles', (
        tester,
      ) async {
        _setSize(tester, width);
        final actions = _FakeProjectActions();
        await tester.pumpWidget(_app(actions, theme: AppTheme.light()));
        await tester.pumpAndSettle();
        await _openCreateForm(tester);

        expect(find.byType(ProjectFormPage), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(ProjectForm), findsOneWidget);

        // Teclado simulado: los botones siguen dentro del área visible.
        tester.view.viewInsets = FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        final save = tester.getRect(find.text('Crear'));
        expect(save.bottom, lessThanOrEqualTo(800 - 200));
        expect(tester.takeException(), isNull);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextFormField).at(0),
          'Proyecto móvil',
        );
        await tester.enterText(find.byType(TextFormField).at(2), '2026-03-01');
        await tester.enterText(find.byType(TextFormField).at(3), '2026-03-31');
        await tester.ensureVisible(find.text('Crear'));
        await tester.tap(find.text('Crear'));
        await tester.pumpAndSettle();

        expect(actions.created, hasLength(1));
        expect(actions.created.single.name, 'Proyecto móvil');
        expect(actions.created.single.startDate!.yyyyMmDd, '2026-03-01');
        expect(actions.created.single.endDate!.yyyyMmDd, '2026-03-31');
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    }

    testWidgets('valida nombre, fechas y orden sin guardar datos inválidos', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await tester.pumpWidget(_app(actions, theme: AppTheme.light()));
      await tester.pumpAndSettle();
      await _openCreateForm(tester);

      await tester.tap(find.text('Crear'));
      await tester.pump();
      expect(find.text('Escribe un nombre.'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), 'Proyecto');
      await tester.enterText(find.byType(TextFormField).at(2), '01/03/2026');
      await tester.tap(find.text('Crear'));
      await tester.pump();
      expect(find.text('Usa el formato YYYY-MM-DD.'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(2), '2026-03-10');
      await tester.enterText(find.byType(TextFormField).at(3), '2026-03-01');
      await tester.tap(find.text('Crear'));
      await tester.pump();
      expect(
        find.text('El fin no puede ser anterior al inicio.'),
        findsOneWidget,
      );

      expect(actions.created, isEmpty);
    });

    testWidgets('en 1200px conserva el diálogo y guarda', (tester) async {
      _setSize(tester, 1200);
      final actions = _FakeProjectActions();
      await tester.pumpWidget(_app(actions, theme: AppTheme.light()));
      await tester.pumpAndSettle();
      await _openCreateForm(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ProjectFormPage), findsNothing);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Proyecto escritorio',
      );
      await tester.tap(find.text('Crear'));
      await tester.pumpAndSettle();
      expect(actions.created.single.name, 'Proyecto escritorio');
    });

    testWidgets('al editar precarga los valores y conserva los no editables', (
      tester,
    ) async {
      _setSize(tester, 390);
      final actions = _FakeProjectActions();
      await tester.pumpWidget(
        _app(
          actions,
          theme: AppTheme.light(),
          detail: _project(),
          detailScreen: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Editar'));
      await tester.pumpAndSettle();

      expect(find.byType(ProjectFormPage), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(0))
            .controller!
            .text,
        'Proyecto original',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller!
            .text,
        'Descripción guardada',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(2))
            .controller!
            .text,
        '2026-01-01',
      );

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Nombre editado',
      );
      await tester.ensureVisible(find.text('Guardar'));
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(actions.updated!.name, 'Nombre editado');
      expect(actions.updated!.id, 'p1');
      expect(actions.updated!.ownerId, 'owner-1');
      expect(actions.updated!.colorHex, '#5A4A86');
      expect(actions.updated!.iconName, 'folder');
      expect(actions.updated!.startDate!.yyyyMmDd, '2026-01-01');
      expect(actions.updated!.gardenPoints, 40);
      expect(actions.expectedUpdatedAt, DateTime(2026, 1, 15));
    });

    test('el teclado se gestiona con viewInsets y autodesplazamiento', () {
      final source = File(
        'lib/features/projects/presentation/project_form.dart',
      ).readAsStringSync();
      expect(source, contains('MediaQuery.viewInsetsOf(context)'));
      expect(source, contains('Scrollable.ensureVisible'));
      expect(source, contains('textInputAction: TextInputAction.next'));
      expect(source, contains('resizeToAvoidBottomInset: true'));
    });

    testWidgets('conserva los valores al cambiar el tema', (tester) async {
      _setSize(tester, 390);
      final controller = ProjectFormController();
      controller.name.text = 'Proyecto con tema';
      controller.start.text = '2026-03-01';

      Widget app(ThemeData theme) => MaterialApp(
        theme: theme,
        home: ProjectFormPage(
          controller: controller,
          userId: 'user-1',
          title: 'Nuevo proyecto',
          onSave: (_) async {},
          onResult: (_) {},
        ),
      );

      await tester.pumpWidget(app(AppTheme.light()));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Descripción escrita antes del cambio de tema',
      );

      await tester.pumpWidget(app(AppTheme.dark()));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      expect(
        tester.widget<TextFormField>(fields.at(0)).controller!.text,
        'Proyecto con tema',
      );
      expect(
        tester.widget<TextFormField>(fields.at(1)).controller!.text,
        'Descripción escrita antes del cambio de tema',
      );
      expect(
        tester.widget<TextFormField>(fields.at(2)).controller!.text,
        '2026-03-01',
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('herramientas de proyecto', () {
    // `find.byTooltip` apunta al cuadro interno del Tooltip, que no recibe el
    // toque; el icono dentro del ListTile sí es el objetivo real.
    Finder toolAction(IconData icon) =>
        find.descendant(of: find.byType(ListTile), matching: find.byIcon(icon));

    Future<void> abrirEdicion(WidgetTester tester) async {
      final icon = toolAction(Icons.edit_outlined);
      await tester.ensureVisible(icon);
      await tester.pumpAndSettle();
      await tester.tap(icon);
      await tester.pumpAndSettle();
    }

    Future<void> pulsarEliminar(WidgetTester tester) async {
      final icon = toolAction(Icons.delete_outline);
      await tester.ensureVisible(icon);
      await tester.pumpAndSettle();
      await tester.tap(icon);
      await tester.pumpAndSettle();
    }

    // `url_launcher` usa este canal en la plataforma MethodChannel; mockearlo
    // evita depender del navegador y permite comprobar la URL lanzada.
    List<MethodCall> mockUrlLauncher({bool launchResult = true}) {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'launch') return launchResult;
        if (call.method == 'canLaunch') return true;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      return calls;
    }

    Future<void> pulsarHerramienta(WidgetTester tester) async {
      final title = find.text('Tablero');
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
    }

    ExternalTool tool({
      String id = 't1',
      String name = 'Tablero',
      String url = 'https://ejemplo.com/board',
      String description = 'Nota original',
    }) => ExternalTool(
      id: id,
      projectId: 'p1',
      name: name,
      description: description,
      url: url,
      category: 'other',
      iconName: 'link',
      status: 'active',
    );

    Future<void> abrirPestanaHerramientas(
      WidgetTester tester,
      _FakeProjectActions actions, {
      List<ExternalTool> tools = const [],
    }) async {
      await tester.pumpWidget(
        _app(
          actions,
          theme: AppTheme.light(),
          detail: _project(),
          detailScreen: true,
          tools: tools,
        ),
      );
      await tester.pumpAndSettle();
      // La TabBar es desplazable: a 390 px el tab está fuera de pantalla.
      await tester.ensureVisible(find.text('Herramientas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Herramientas'));
      await tester.pumpAndSettle();
    }

    Future<void> abrirFormulario(
      WidgetTester tester,
      _FakeProjectActions actions,
    ) async {
      await abrirPestanaHerramientas(tester, actions);
      await tester.ensureVisible(find.text('Añadir herramienta'));
      await tester.tap(find.text('Añadir herramienta'));
      await tester.pumpAndSettle();
    }

    testWidgets('pulsar la tarjeta pide confirmación para abrir el enlace', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarHerramienta(tester);

      expect(find.text('Abrir herramienta'), findsOneWidget);
      expect(find.text('¿Deseas abrir este enlace?'), findsOneWidget);
      expect(find.text('Abrir enlace'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      // No se navega al buscador ni a otra pantalla.
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancelar cierra el diálogo sin abrir el enlace', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      final calls = mockUrlLauncher();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarHerramienta(tester);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(find.text('Abrir herramienta'), findsNothing);
      expect(calls.where((call) => call.method == 'launch'), isEmpty);
      expect(actions.deletedTools, isEmpty);
    });

    testWidgets('abrir enlace lanza la URL externa correcta', (tester) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      final calls = mockUrlLauncher();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarHerramienta(tester);
      await tester.tap(find.text('Abrir enlace'));
      await tester.pumpAndSettle();

      final launches = calls
          .where((call) => call.method == 'launch')
          .toList(growable: false);
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://ejemplo.com/board',
      );
      expect(find.text('Abrir herramienta'), findsNothing);
    });

    testWidgets('una URL sin protocolo se normaliza al abrirla', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      final calls = mockUrlLauncher();
      await abrirPestanaHerramientas(
        tester,
        actions,
        tools: [tool(url: 'ejemplo.com/tablero')],
      );

      await pulsarHerramienta(tester);
      await tester.tap(find.text('Abrir enlace'));
      await tester.pumpAndSettle();

      final launches = calls
          .where((call) => call.method == 'launch')
          .toList(growable: false);
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://ejemplo.com/tablero',
      );
    });

    testWidgets('muestra un mensaje claro si el enlace no puede abrirse', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      mockUrlLauncher(launchResult: false);
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarHerramienta(tester);
      await tester.tap(find.text('Abrir enlace'));
      await tester.pumpAndSettle();

      expect(find.text('No se pudo abrir el enlace.'), findsOneWidget);
    });

    testWidgets('el lápiz edita sin abrir el diálogo de enlace', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await abrirEdicion(tester);

      expect(find.text('Editar herramienta'), findsOneWidget);
      expect(find.text('Abrir herramienta'), findsNothing);
      expect(find.text('¿Deseas abrir este enlace?'), findsNothing);
    });

    testWidgets('el basurero confirma sin abrir el diálogo de enlace', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarEliminar(tester);

      expect(find.text('Eliminar herramienta'), findsOneWidget);
      expect(find.text('Abrir herramienta'), findsNothing);
      expect(find.text('¿Deseas abrir este enlace?'), findsNothing);

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(actions.deletedTools, isEmpty);
    });

    testWidgets('normaliza una URL sin esquema antes de guardar', (
      tester,
    ) async {
      _setSize(tester, 390);
      final actions = _FakeProjectActions();
      await abrirFormulario(tester, actions);

      expect(find.text('Nueva herramienta'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(0), 'Tablero');
      await tester.enterText(
        find.byType(TextField).at(1),
        'www.ejemplo.com/board',
      );
      await tester.ensureVisible(find.text('Guardar'));
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(actions.tools, hasLength(1));
      expect(actions.tools.single.name, 'Tablero');
      expect(actions.tools.single.url, 'https://www.ejemplo.com/board');
    });

    testWidgets(
      'explica URLs inválidas y errores de check sin filtrar secretos',
      (tester) async {
        _setSize(tester, 390);
        final actions = _FakeProjectActions();
        await abrirFormulario(tester, actions);

        await tester.enterText(find.byType(TextField).at(0), 'Enlace');
        await tester.enterText(
          find.byType(TextField).at(1),
          'ftp://ejemplo.com',
        );
        await tester.tap(find.text('Guardar'));
        await tester.pump();
        expect(
          find.text('Escribe una URL válida: https://ejemplo.com'),
          findsOneWidget,
        );
        expect(actions.tools, isEmpty);

        actions.failure = PostgrestException(
          message: 'violates check constraint external_tools_url_check',
          code: '23514',
          details: 'service_role=SECRETO',
          hint: 'SECRETO',
        );
        await tester.enterText(
          find.byType(TextField).at(1),
          'https://ejemplo.com',
        );
        await tester.tap(find.text('Guardar'));
        await tester.pumpAndSettle();
        expect(find.textContaining('La URL debe empezar con'), findsOneWidget);
        expect(find.textContaining('SECRETO'), findsNothing);
      },
    );

    for (final width in [320.0, 360.0, 390.0]) {
      testWidgets(
        'en ${width}px abre pantalla completa y mantiene campos y Guardar visibles con el teclado',
        (tester) async {
          _setSize(tester, width);
          final actions = _FakeProjectActions();
          await abrirFormulario(tester, actions);

          expect(find.byType(ToolFormPage), findsOneWidget);
          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('Nueva herramienta'), findsOneWidget);
          expect(find.byType(TextField), findsNWidgets(3));

          await tester.enterText(find.byType(TextField).at(0), 'Tablero móvil');

          // Teclado de ~260 px: el campo enfocado y Guardar siguen visibles.
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pumpAndSettle();

          final nameRect = tester.getRect(find.byType(TextField).at(0));
          expect(nameRect.bottom, lessThanOrEqualTo(800 - 260));
          final saveRect = tester.getRect(find.text('Guardar'));
          expect(saveRect.bottom, lessThanOrEqualTo(800 - 260));
          expect(tester.takeException(), isNull);

          // Desplazarse entre campos conserva lo ya escrito.
          await tester.enterText(
            find.byType(TextField).at(1),
            'ejemplo.com/tablero',
          );
          await tester.enterText(find.byType(TextField).at(2), 'Nota móvil');
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextField>(find.byType(TextField).at(0))
                .controller!
                .text,
            'Tablero móvil',
          );
          expect(
            tester
                .widget<TextField>(find.byType(TextField).at(1))
                .controller!
                .text,
            'ejemplo.com/tablero',
          );

          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Guardar'));
          await tester.tap(find.text('Guardar'));
          await tester.pumpAndSettle();

          expect(find.byType(ToolFormPage), findsNothing);
          expect(actions.tools, hasLength(1));
          expect(actions.tools.single.name, 'Tablero móvil');
          expect(actions.tools.single.url, 'https://ejemplo.com/tablero');
          expect(find.byType(CircularProgressIndicator), findsNothing);
        },
      );
    }

    testWidgets('cerrar sin guardar no persiste la herramienta', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirFormulario(tester, actions);

      await tester.enterText(find.byType(TextField).at(0), 'Descartada');
      await tester.enterText(
        find.byType(TextField).at(1),
        'https://ejemplo.com/descartada',
      );
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(ToolFormPage), findsNothing);
      expect(actions.tools, isEmpty);
      expect(find.text('Herramienta guardada.'), findsNothing);
    });

    testWidgets('en escritorio conserva el diálogo y sus acciones', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      await abrirFormulario(tester, actions);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ToolFormPage), findsNothing);
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.text('Cancelar'), findsOneWidget);
      expect(find.text('Guardar'), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();
      expect(find.text('Guardar'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'edita en móvil con el teclado abierto sin crear un registro nuevo',
      (tester) async {
        _setSize(tester, 360);
        final actions = _FakeProjectActions();
        await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

        await abrirEdicion(tester);

        expect(find.byType(ToolFormPage), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Editar herramienta'), findsOneWidget);
        expect(find.byType(TextField), findsNWidgets(3));
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(0))
              .controller!
              .text,
          'Tablero',
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(1))
              .controller!
              .text,
          'https://ejemplo.com/board',
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(2))
              .controller!
              .text,
          'Nota original',
        );

        await tester.enterText(find.byType(TextField).at(0), 'Tablero editado');
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        final saveRect = tester.getRect(find.text('Guardar'));
        expect(saveRect.bottom, lessThanOrEqualTo(800 - 260));
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byType(TextField).at(1),
          'ejemplo.com/editado',
        );
        await tester.enterText(find.byType(TextField).at(2), 'Nota editada');
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Guardar'));
        await tester.pumpAndSettle();

        expect(find.byType(ToolFormPage), findsNothing);
        expect(actions.updatedTools, hasLength(1));
        final updated = actions.updatedTools.single;
        expect(updated.projectId, 'p1');
        expect(updated.toolId, 't1');
        expect(updated.name, 'Tablero editado');
        expect(updated.url, 'https://ejemplo.com/editado');
        expect(updated.description, 'Nota editada');
        expect(actions.tools, isEmpty);
        expect(find.text('Herramienta actualizada.'), findsOneWidget);
      },
    );

    testWidgets('cancelar la edición conserva la herramienta original', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await abrirEdicion(tester);
      await tester.enterText(
        find.byType(TextField).at(0),
        'No se debe guardar',
      );
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(ToolFormPage), findsNothing);
      expect(actions.updatedTools, isEmpty);
      expect(find.text('Herramienta actualizada.'), findsNothing);
    });

    testWidgets('en escritorio edita con el diálogo existente', (tester) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await abrirEdicion(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ToolFormPage), findsNothing);
      expect(find.text('Editar herramienta'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
        'Tablero',
      );

      await tester.enterText(
        find.byType(TextField).at(0),
        'Tablero escritorio',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(actions.updatedTools, hasLength(1));
      expect(actions.updatedTools.single.name, 'Tablero escritorio');
      expect(actions.updatedTools.single.toolId, 't1');
      expect(actions.tools, isEmpty);
    });

    testWidgets('valida la URL antes de actualizar y no duplica registros', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await abrirEdicion(tester);
      await tester.enterText(find.byType(TextField).at(1), 'ftp://ejemplo.com');
      await tester.tap(find.text('Guardar'));
      await tester.pump();

      expect(
        find.text('Escribe una URL válida: https://ejemplo.com'),
        findsOneWidget,
      );
      expect(actions.updatedTools, isEmpty);
      expect(actions.tools, isEmpty);
      expect(find.byType(ToolFormPage), findsOneWidget);
    });

    testWidgets('un error de permisos al editar se muestra sin perder datos', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions()
        ..failure = PostgrestException(
          message: 'permission denied for table external_tools',
          code: '42501',
        );
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await abrirEdicion(tester);
      await tester.enterText(find.byType(TextField).at(0), 'Sin permiso');
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(find.textContaining('No tienes permiso'), findsOneWidget);
      expect(find.byType(ToolFormPage), findsOneWidget);
      expect(actions.updatedTools, isEmpty);
    });

    testWidgets('eliminar pide confirmación y permite cancelar', (
      tester,
    ) async {
      _setSize(tester, 360);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarEliminar(tester);

      expect(find.text('Eliminar herramienta'), findsOneWidget);
      expect(find.textContaining('Tablero'), findsWidgets);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(actions.deletedTools, isEmpty);

      await pulsarEliminar(tester);
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(actions.deletedTools, hasLength(1));
      expect(actions.deletedTools.single.projectId, 'p1');
      expect(actions.deletedTools.single.toolId, 't1');
      expect(find.text('Herramienta eliminada.'), findsOneWidget);
    });

    testWidgets('en escritorio elimina desde el diálogo de confirmación', (
      tester,
    ) async {
      _setSize(tester, 800);
      final actions = _FakeProjectActions();
      await abrirPestanaHerramientas(tester, actions, tools: [tool()]);

      await pulsarEliminar(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(actions.deletedTools, hasLength(1));
      expect(actions.deletedTools.single.toolId, 't1');
    });

    test('el título usa estilos semánticos en claro y oscuro', () {
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        expect(
          theme.textTheme.headlineSmall!.color,
          theme.colorScheme.onSurface,
        );
        expect(
          theme.dialogTheme.titleTextStyle!.color,
          theme.colorScheme.onSurface,
        );
      }
      final source = File(
        'lib/features/projects/presentation/projects_screens.dart',
      ).readAsStringSync();
      expect(source, contains("ProjectDialogTitle(text: 'Nueva herramienta')"));
    });

    test('el repositorio valida también la URL de forma defensiva', () {
      final source = File(
        'lib/features/projects/data/project_extras_repository.dart',
      ).readAsStringSync();
      expect(source, contains('ToolUrl.normalize(url)'));
      expect(source, contains('ValidationFailure'));
    });
  });
}
