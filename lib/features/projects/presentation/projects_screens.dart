import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/date_x.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../auth/application/auth_controller.dart';
import '../../tasks/application/tasks_controller.dart';
import '../../tasks/domain/task.dart';
import '../../tasks/presentation/task_edit_screen.dart';
import '../application/projects_controller.dart';
import '../data/project_extras_repository.dart';
import '../domain/project.dart';
import '../domain/tool_url.dart';
import 'project_form.dart';

String _safeError(Object error) {
  final failure = error is AppFailure ? error : mapPostgrestError(error);
  return failure.message;
}

/// Título de los diálogos de proyectos.
///
/// El estilo por defecto de `AlertDialog` en Material 3 usa `headlineSmall`,
/// que no está definido en [AppTheme] y conserva el color de la tipografía
/// base (oscura). Se conserva la tipografía del tema y se aplica el color
/// semántico resuelto para que responda al cambio claro/oscuro.
class ProjectDialogTitle extends StatelessWidget {
  const ProjectDialogTitle({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.headlineSmall?.copyWith(
        color: theme.colorScheme.onSurface,
      ),
    );
  }
}

/// Abre el mismo formulario a pantalla completa en móvil y en diálogo en
/// escritorio. El controlador se crea aquí y se desecha al cerrar, de modo que
/// los valores sobreviven a la aparición del teclado.
Future<ProjectFormResult?> _openProjectForm({
  required BuildContext context,
  required WidgetRef ref,
  Project? project,
  bool canDelete = false,
}) async {
  final controller = ProjectFormController(project: project);
  final userId = ref.read(currentUserProvider)?.id ?? '';
  final mobile = MediaQuery.sizeOf(context).width < 600;
  final title = project == null ? 'Nuevo proyecto' : 'Editar proyecto';

  Future<void> save(Project value) async {
    if (project == null) {
      await ref.read(projectActionsProvider.notifier).create(value);
    } else {
      await ref
          .read(projectActionsProvider.notifier)
          .update(value, project.updatedAt);
    }
  }

  Future<void> remove() async {
    await ref.read(projectActionsProvider.notifier).delete(project!.id);
  }

  if (mobile) {
    return await Navigator.of(context).push<ProjectFormResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (pageContext) => ProjectFormPage(
          controller: controller,
          userId: userId,
          title: title,
          onSave: save,
          onDelete: canDelete ? remove : null,
          onResult: (result) => Navigator.of(pageContext).pop(result),
        ),
      ),
    );
  }
  // El propio ProjectForm libera el controlador cuando la ruta se retira:
  // hacerlo aquí dejaría controladores destruidos durante la animación de cierre.
  return await showDialog<ProjectFormResult>(
    context: context,
    builder: (dialogContext) => AnimatedPadding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(dialogContext).bottom,
      ),
      duration: const Duration(milliseconds: 150),
      child: AlertDialog(
        title: project == null
            ? const ProjectDialogTitle(text: 'Nuevo proyecto')
            : const ProjectDialogTitle(text: 'Editar proyecto'),
        content: ProjectForm(
          controller: controller,
          userId: userId,
          ownsController: true,
          onSave: save,
          onDelete: canDelete ? remove : null,
          onResult: (result) => Navigator.of(dialogContext).pop(result),
        ),
      ),
    ),
  );
}

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key});

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.xxxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.contentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Proyectos',
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: _showArchived
                            ? 'Ocultar archivados'
                            : 'Mostrar archivados',
                        onPressed: () =>
                            setState(() => _showArchived = !_showArchived),
                        icon: Icon(
                          _showArchived
                              ? Icons.visibility
                              : Icons.archive_outlined,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Cada proyecto concentra sus tareas, finanzas y colaboradores.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: paletteFor(context).textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  AsyncView(
                    value: projects,
                    onRetry: () => ref.invalidate(projectsProvider),
                    empty: (list) => list
                        .where((p) => _showArchived || !p.isArchived)
                        .isEmpty,
                    skeleton: const SkeletonCards(itemCount: 4, grid: true),
                    emptyBuilder: (context) =>
                        (projects.value?.isEmpty ?? false)
                        ? const EmptyState(
                            icon: Icons.grid_view_outlined,
                            title: 'Empieza con un proyecto',
                            message:
                                'Agrupa tareas, pagos y personas alrededor de un objetivo.',
                          )
                        : const EmptyState(
                            icon: Icons.archive_outlined,
                            title: 'Sin proyectos activos',
                            message:
                                'Todos tus proyectos están archivados. Activa el botón de archivados para verlos.',
                          ),
                    builder: (context, list) {
                      final visible = list
                          .where((p) => _showArchived || !p.isArchived)
                          .toList();
                      return Wrap(
                        spacing: AppSpacing.md,
                        runSpacing: AppSpacing.md,
                        children: visible
                            .map((p) => _ProjectCard(project: p))
                            .toList(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showProjectForm(context, ref),
        tooltip: 'Nuevo proyecto',
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = paletteFor(context);
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = width >= 740
        ? (AppSpacing.contentMaxWidth - AppSpacing.md) / 2
        : width - 48;
    final color = Color(
      int.parse(project.colorHex.replaceFirst('#', 'FF'), radix: 16),
    );
    return SizedBox(
      width: cardWidth,
      child: InkWell(
        onTap: () => context.push('/projects/${project.id}'),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: color.withValues(alpha: 0.15),
                    child: Icon(Icons.folder_rounded, color: color, size: 20),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (project.myRole != null)
                          Text(
                            project.myRole!.name,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (project.isArchived)
                    const StatusChip(
                      label: 'Archivado',
                      tone: StateTone.neutral,
                    ),
                ],
              ),
              if (project.description.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  project.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      child: LinearProgressIndicator(
                        value: project.progressPercent / 100,
                        minHeight: 6,
                        backgroundColor: p.surfaceMuted,
                        color: color,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    '${project.progressPercent}%',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${project.completedTasks}/${project.totalTasks} ocurrencias · 🌱 ${project.gardenPoints}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showProjectForm(BuildContext context, WidgetRef ref) async {
  final result = await _openProjectForm(context: context, ref: ref);
  if (result == ProjectFormResult.saved && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Proyecto creado.')));
  }
}

class ProjectDetailScreen extends ConsumerStatefulWidget {
  const ProjectDetailScreen({required this.projectId, this.tab, super.key});

  final String projectId;
  final String? tab;

  @override
  ConsumerState<ProjectDetailScreen> createState() =>
      _ProjectDetailScreenState();
}

class _ProjectDetailScreenState extends ConsumerState<ProjectDetailScreen> {
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.tab == 'finance' ? 3 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(projectDetailProvider(widget.projectId));
    return AsyncView(
      value: detail,
      onRetry: () => ref.invalidate(projectDetailProvider(widget.projectId)),
      skeleton: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppSpacing.contentMaxWidth,
                ),
                child: const SkeletonDetail(),
              ),
            ),
          ),
        ),
      ),
      builder: (context, project) => Scaffold(
        body: DefaultTabController(
          length: 4,
          initialIndex: _tab,
          child: NestedScrollView(
            headerSliverBuilder: (context, inner) => [
              SliverAppBar(
                pinned: true,
                title: Text(project.name),
                actions: [
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editProject(context, ref, project),
                  ),
                ],
                bottom: TabBar(
                  isScrollable: true,
                  tabs: const [
                    Tab(text: 'Tareas'),
                    Tab(text: 'Personas'),
                    Tab(text: 'Herramientas'),
                    Tab(text: 'Actividad'),
                  ],
                ),
              ),
            ],
            body: TabBarView(
              children: [
                _ProjectTasks(project: project),
                const _MembersTab(),
                _ToolsTab(project: project),
                _ActivityTab(project: project),
              ],
            ),
          ),
        ),
        floatingActionButton: FloatingActionButton(
          tooltip: 'Nueva tarea en este proyecto',
          onPressed: () => context.push('/tasks/new?projectId=${project.id}'),
          child: const Icon(Icons.add_task),
        ),
      ),
    );
  }
}

Future<void> _editProject(
  BuildContext context,
  WidgetRef ref,
  Project project,
) async {
  final canDelete = project.ownerId == ref.read(currentUserProvider)?.id;
  final result = await _openProjectForm(
    context: context,
    ref: ref,
    project: project,
    canDelete: canDelete,
  );
  if (!context.mounted) return;
  if (result == ProjectFormResult.deleted) {
    context.go('/projects');
    return;
  }
  if (result == ProjectFormResult.saved) {
    ref.invalidate(projectDetailProvider(project.id));
  }
}

class _ProjectTasks extends ConsumerWidget {
  const _ProjectTasks({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = Date.today();
    final occurrences = ref.watch(
      taskOccurrencesProvider((
        from: today.addMonths(-1),
        to: today.addMonths(3),
        projectId: project.id,
      )),
    );
    return AsyncView(
      value: occurrences,
      onRetry: () => ref.invalidate(taskOccurrencesProvider),
      empty: (list) => list.isEmpty,
      skeleton: const SkeletonList(
        itemCount: 5,
        padding: EdgeInsets.all(AppSpacing.lg),
      ),
      emptyBuilder: (context) => const SingleChildScrollView(
        child: EmptyState(
          icon: Icons.checklist_outlined,
          title: 'Sin tareas',
          message: 'Este proyecto aún no tiene tareas en el rango visible.',
        ),
      ),
      builder: (context, list) => ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: list.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final o = list[index];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Checkbox(
              value: o.status == TaskStatus.completed,
              onChanged: (_) async {
                try {
                  await ref
                      .read(taskActionsProvider.notifier)
                      .setStatus(
                        o.id,
                        o.status == TaskStatus.completed
                            ? TaskStatus.pending
                            : TaskStatus.completed,
                      );
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'No se pudo actualizar la tarea: ${_safeError(e)}',
                        ),
                      ),
                    );
                  }
                }
              },
            ),
            title: Text(
              o.task?.title ?? 'Tarea',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                decoration: o.status == TaskStatus.completed
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
            subtitle: Text('${o.dueDate.shortDate} · ${o.status.label}'),
            trailing: TaskRowActions(occurrence: o),
            onTap: () => context.push('/tasks/${o.id}'),
          );
        },
      ),
    );
  }
}

/// Pestaña de personas: estado informativo mientras se habilita la gestión
/// de miembros. No consulta repositorios ni ofrece acciones de invitación.
class _MembersTab extends StatelessWidget {
  const _MembersTab();

  @override
  Widget build(BuildContext context) {
    return const SingleChildScrollView(
      padding: EdgeInsets.all(AppSpacing.lg),
      child: Center(
        child: EmptyState(
          icon: Icons.groups_outlined,
          title: 'Personas',
          message:
              'La gestión de personas estará disponible próximamente. '
              'Estamos trabajando para que puedas invitar colaboradores y '
              'asignar permisos dentro de tus proyectos',
        ),
      ),
    );
  }
}

class _ToolsTab extends ConsumerWidget {
  const _ToolsTab({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tools = ref.watch(projectToolsProvider(project.id));
    return AsyncView(
      value: tools,
      onRetry: () => ref.invalidate(projectToolsProvider(project.id)),
      skeleton: const SkeletonList(
        itemCount: 4,
        padding: EdgeInsets.all(AppSpacing.lg),
      ),
      builder: (context, list) => ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          if (list.isEmpty)
            const EmptyState(
              icon: Icons.link,
              title: 'Sin herramientas',
              message:
                  'Guarda enlaces a tableros, documentos o servicios del proyecto.',
            ),
          ...list.map(
            (tool) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link),
              title: Text(
                tool.name,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              subtitle: Text(
                tool.description.isEmpty ? tool.url : tool.description,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar herramienta',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () =>
                        _openToolForm(context, ref, project.id, tool: tool),
                  ),
                  IconButton(
                    tooltip: 'Eliminar herramienta',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () =>
                        _deleteTool(context, ref, project.id, tool),
                  ),
                ],
              ),
              onTap: () => _openSavedTool(context, tool),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          OutlinedButton.icon(
            onPressed: () => _openToolForm(context, ref, project.id),
            icon: const Icon(Icons.add_link),
            label: const Text('Añadir herramienta'),
          ),
        ],
      ),
    );
  }
}

Future<void> _openToolForm(
  BuildContext context,
  WidgetRef ref,
  String projectId, {
  ExternalTool? tool,
}) async {
  // En móvil el diálogo se comprime hasta dejar el contenido sin altura
  // cuando aparece el teclado. Una ruta completa conserva los campos, el
  // scroll y las acciones. En escritorio se mantiene el diálogo actual.
  final mobile = MediaQuery.sizeOf(context).width < 600;
  bool? saved;
  if (mobile) {
    saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ToolFormPage(projectId: projectId, tool: tool),
      ),
    );
  } else {
    saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ToolForm(projectId: projectId, tool: tool),
    );
  }
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tool == null ? 'Herramienta guardada.' : 'Herramienta actualizada.',
        ),
      ),
    );
  }
}

/// Pregunta antes de abrir una herramienta guardada y, si se confirma, abre su
/// URL en el navegador externo. La tarjeta nunca navega al buscador ni cambia
/// de pantalla; sólo este diálogo decide entre abrir o cancelar.
Future<void> _openSavedTool(BuildContext context, ExternalTool tool) async {
  final messenger = ScaffoldMessenger.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const ProjectDialogTitle(text: 'Abrir herramienta'),
      content: const Text('¿Deseas abrir este enlace?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Abrir enlace'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  // La URL guardada ya pasó por esta normalización; se repite por si un
  // registro antiguo se guardó sin esquema. Nunca se abre otra cosa que http(s).
  final normalized = ToolUrl.normalize(tool.url);
  if (normalized == null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('No se pudo abrir el enlace: la URL no es válida.'),
      ),
    );
    return;
  }
  try {
    final opened = await launchUrl(
      Uri.parse(normalized),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el enlace.')),
      );
    }
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('No se pudo abrir el enlace.')),
    );
  }
}

/// Confirma y elimina una herramienta. La lista se refresca desde el
/// controlador; este diálogo sólo identifica el registro antes del borrado.
Future<void> _deleteTool(
  BuildContext context,
  WidgetRef ref,
  String projectId,
  ExternalTool tool,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const ProjectDialogTitle(text: 'Eliminar herramienta'),
      content: Text(
        '¿Eliminar «${tool.name}»? Esta acción no se puede deshacer.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    await ref
        .read(projectActionsProvider.notifier)
        .deleteTool(projectId, tool.id);
    messenger.showSnackBar(
      const SnackBar(content: Text('Herramienta eliminada.')),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(_safeError(e))));
  }
}

/// Pantalla completa usada en móvil para crear o editar una herramienta.
class ToolFormPage extends StatelessWidget {
  const ToolFormPage({required this.projectId, this.tool, super.key});

  final String projectId;
  final ExternalTool? tool;

  @override
  Widget build(BuildContext context) =>
      _ToolForm(projectId: projectId, tool: tool, fullScreen: true);
}

/// Los controladores viven en el Estado del formulario: sobreviven al teclado,
/// al cambio de campo y a la ruta, y se liberan cuando la ruta se retira.
class _ToolForm extends ConsumerStatefulWidget {
  const _ToolForm({
    required this.projectId,
    this.tool,
    this.fullScreen = false,
  });

  final String projectId;
  final ExternalTool? tool;
  final bool fullScreen;

  @override
  ConsumerState<_ToolForm> createState() => _ToolFormState();
}

class _ToolFormState extends ConsumerState<_ToolForm> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _description;
  late final FocusNode _nameFocus;
  late final FocusNode _urlFocus;
  late final FocusNode _descriptionFocus;
  final _scroll = ScrollController();
  double _lastBottom = -1;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.tool?.name ?? '');
    _url = TextEditingController(text: widget.tool?.url ?? '');
    _description = TextEditingController(text: widget.tool?.description ?? '');
    _nameFocus = FocusNode();
    _urlFocus = FocusNode();
    _descriptionFocus = FocusNode();
    for (final node in [_nameFocus, _urlFocus, _descriptionFocus]) {
      node.addListener(_focusedFieldChanged);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.fullScreen) return;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    if (bottom != _lastBottom) {
      _lastBottom = bottom;
      if (bottom > 0) {
        _ensureVisible(FocusManager.instance.primaryFocus?.context);
      }
    }
  }

  void _focusedFieldChanged() {
    if (!widget.fullScreen) return;
    final node = FocusManager.instance.primaryFocus;
    if (node != null && node.hasFocus) _ensureVisible(node.context);
  }

  /// Mantiene el campo enfocado por encima del teclado tras cada cambio de
  /// foco o de tamaño del área visible.
  void _ensureVisible(BuildContext? context) {
    if (context == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.55,
        duration: const Duration(milliseconds: 180),
      );
    });
  }

  @override
  void dispose() {
    for (final node in [_nameFocus, _urlFocus, _descriptionFocus]) {
      node.removeListener(_focusedFieldChanged);
      node.dispose();
    }
    _scroll.dispose();
    _name.dispose();
    _url.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final nameError = ToolUrl.validateName(_name.text);
    if (nameError != null) {
      setState(() => _error = nameError);
      return;
    }
    final safeUrl = ToolUrl.normalize(_url.text);
    if (safeUrl == null) {
      setState(() => _error = 'Escribe una URL válida: https://ejemplo.com');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final actions = ref.read(projectActionsProvider.notifier);
      if (widget.tool == null) {
        await actions.addTool(
          projectId: widget.projectId,
          name: _name.text.trim(),
          url: safeUrl,
          description: _description.text.trim(),
        );
      } else {
        await actions.updateTool(
          projectId: widget.projectId,
          toolId: widget.tool!.id,
          name: _name.text.trim(),
          url: safeUrl,
          description: _description.text.trim(),
          category: widget.tool!.category,
        );
      }
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = _safeError(e));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Widget _fields(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          focusNode: _nameFocus,
          maxLength: ToolUrl.maxNameLength,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Nombre',
            helperText: '',
          ),
          onSubmitted: (_) => _urlFocus.requestFocus(),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _url,
          focusNode: _urlFocus,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'URL',
            hintText: 'https://ejemplo.com',
          ),
          onSubmitted: (_) => _descriptionFocus.requestFocus(),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _description,
          focusNode: _descriptionFocus,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(labelText: 'Nota'),
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: Text(
              _error!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: errorColor),
            ),
          ),
      ],
    );
  }

  Widget _saveButton() => FilledButton(
    onPressed: _saving ? null : _submit,
    child: _saving
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Text('Guardar'),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.fullScreen) {
      // Pantalla completa en móvil: el cuerpo se encoge con el teclado
      // (`resizeToAvoidBottomInset`), el scroll mantiene visible el campo
      // enfocado y las acciones quedan siempre fuera del área desplazable.
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.tool == null ? 'Nueva herramienta' : 'Editar herramienta',
          ),
          leading: IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context, false),
          ),
        ),
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: _fields(context),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    _saveButton(),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      duration: const Duration(milliseconds: 150),
      child: AlertDialog(
        title: widget.tool == null
            ? const ProjectDialogTitle(text: 'Nueva herramienta')
            : const ProjectDialogTitle(text: 'Editar herramienta'),
        content: SingleChildScrollView(child: _fields(context)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          _saveButton(),
        ],
      ),
    );
  }
}

class _ActivityTab extends ConsumerWidget {
  const _ActivityTab({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(projectActivityProvider(project.id));
    return AsyncView(
      value: activity,
      onRetry: () => ref.invalidate(projectActivityProvider(project.id)),
      empty: (list) => list.isEmpty,
      skeleton: const SkeletonList(
        itemCount: 5,
        padding: EdgeInsets.all(AppSpacing.lg),
      ),
      emptyBuilder: (context) => const SingleChildScrollView(
        child: EmptyState(
          icon: Icons.history,
          title: 'Sin actividad',
          message: 'Los cambios del proyecto aparecerán aquí.',
        ),
      ),
      builder: (context, list) => ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: list.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = list[index];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history, size: 18),
            title: Text(
              '${item.actorName ?? 'Alguien'} · ${item.action}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            subtitle: Text(item.entityType),
            trailing: Text(
              item.createdAt.shortDate,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          );
        },
      ),
    );
  }
}
