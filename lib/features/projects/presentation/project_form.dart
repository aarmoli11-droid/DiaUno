import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/date_x.dart';
import '../domain/project.dart';

/// Resultado del formulario, compartido por la versión móvil y el diálogo.
enum ProjectFormResult { cancelled, saved, deleted }

/// Estado del formulario. Se crea fuera del widget para que los valores y los
/// controladores se conserven mientras aparece u oculta el teclado.
class ProjectFormController {
  ProjectFormController({this.project}) {
    name = TextEditingController(text: project?.name ?? '');
    description = TextEditingController(text: project?.description ?? '');
    start = TextEditingController(
      text: project?.startDate == null
          ? ''
          : Date.fromDateTime(project!.startDate!).iso,
    );
    end = TextEditingController(
      text: project?.endDate == null
          ? ''
          : Date.fromDateTime(project!.endDate!).iso,
    );
    color = project?.colorHex ?? '#2E6B4E';
    status = project?.status ?? 'active';
  }

  final Project? project;
  late final TextEditingController name;
  late final TextEditingController description;
  late final TextEditingController start;
  late final TextEditingController end;
  late String color;
  late String status;
  String? error;
  bool saving = false;

  bool get isEdit => project != null;

  void dispose() {
    name.dispose();
    description.dispose();
    start.dispose();
    end.dispose();
  }

  String? validateName(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Escribe un nombre.';
    }
    if (trimmed.length > 100) {
      return 'El nombre no puede superar 100 caracteres.';
    }
    return null;
  }

  String? validateDate(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return Date.tryParse(trimmed) == null ? 'Usa el formato YYYY-MM-DD.' : null;
  }

  String? validateEnd(String? value) {
    final dateError = validateDate(value);
    if (dateError != null) {
      return dateError;
    }
    final startValue = Date.tryParse(start.text.trim());
    final endValue = Date.tryParse(value?.trim() ?? '');
    if (startValue != null &&
        endValue != null &&
        endValue.compareTo(startValue) < 0) {
      return 'El fin no puede ser anterior al inicio.';
    }
    return null;
  }

  Project buildProject(String userId) {
    final now = DateTime.now();
    final startDate = Date.tryParse(start.text.trim())?.toDateTime();
    final endDate = Date.tryParse(end.text.trim())?.toDateTime();
    final source = project;
    return Project(
      id: source?.id ?? '',
      ownerId: source?.ownerId ?? userId,
      name: name.text.trim(),
      description: description.text.trim(),
      colorHex: color,
      iconName: source?.iconName ?? 'folder',
      status: status,
      startDate: startDate,
      endDate: endDate,
      createdAt: source?.createdAt ?? now,
      updatedAt: source?.updatedAt ?? now,
      progressPercent: source?.progressPercent ?? 0,
      gardenPoints: source?.gardenPoints ?? 0,
      totalTasks: source?.totalTasks ?? 0,
      completedTasks: source?.completedTasks ?? 0,
      myRole: source?.myRole,
    );
  }
}

/// Cuerpo del formulario. `fullScreen` sólo cambia la distribución: los campos,
/// validaciones, controladores y guardado son exactamente los mismos.
class ProjectForm extends StatefulWidget {
  const ProjectForm({
    required this.controller,
    required this.userId,
    required this.onSave,
    required this.onResult,
    this.onDelete,
    this.fullScreen = false,
    this.ownsController = false,
    super.key,
  });

  final ProjectFormController controller;
  final String userId;
  final Future<void> Function(Project project) onSave;
  final Future<void> Function()? onDelete;
  final void Function(ProjectFormResult result) onResult;
  final bool fullScreen;
  final bool ownsController;

  @override
  State<ProjectForm> createState() => ProjectFormState();
}

class ProjectFormState extends State<ProjectForm> {
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  late final FocusNode _name;
  late final FocusNode _description;
  late final FocusNode _start;
  late final FocusNode _end;
  late final FocusNode _color;
  double _lastBottom = -1;

  @override
  void initState() {
    super.initState();
    _name = FocusNode(onKeyEvent: _handleKey);
    _description = FocusNode(onKeyEvent: _handleKey);
    _start = FocusNode(onKeyEvent: _handleKey);
    _end = FocusNode(onKeyEvent: _handleKey);
    _color = FocusNode(onKeyEvent: _handleKey);
    for (final node in [_name, _description, _start, _end, _color]) {
      node.addListener(_focusedFieldChanged);
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter &&
        node != _description) {
      FocusScope.of(context).nextFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusedFieldChanged() {
    final node = FocusManager.instance.primaryFocus;
    if (node?.hasFocus ?? false) _ensureVisible(node!.context);
  }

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    if (bottom != _lastBottom) {
      _lastBottom = bottom;
      if (bottom > 0) {
        _ensureVisible(FocusManager.instance.primaryFocus?.context);
      }
    }
  }

  @override
  void dispose() {
    for (final node in [_name, _description, _start, _end, _color]) {
      node.removeListener(_focusedFieldChanged);
      node.dispose();
    }
    _scroll.dispose();
    if (widget.ownsController) {
      widget.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final controller = widget.controller;
    setState(() {
      controller.saving = true;
      controller.error = null;
    });
    try {
      await widget.onSave(controller.buildProject(widget.userId));
      if (mounted) widget.onResult(ProjectFormResult.saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          controller.error = e is AppFailure
              ? e.message
              : mapPostgrestError(e).message;
        });
      }
    } finally {
      if (mounted) setState(() => controller.saving = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Eliminar “${widget.controller.project?.name ?? ''}”?'),
        content: Text(
          'Se borrarán también sus tareas, finanzas y comprobantes. '
          'El historial del jardín se conserva. Esta acción no se puede deshacer.',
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
    if (confirmed != true || !mounted) return;
    setState(() {
      widget.controller.saving = true;
      widget.controller.error = null;
    });
    try {
      await widget.onDelete!();
      if (mounted) widget.onResult(ProjectFormResult.deleted);
    } catch (e) {
      if (mounted) {
        setState(() {
          widget.controller.error = e is AppFailure
              ? e.message
              : mapPostgrestError(e).message;
        });
      }
    } finally {
      if (mounted) setState(() => widget.controller.saving = false);
    }
  }

  Future<void> _pickDate({required bool start}) async {
    final controller = widget.controller;
    final field = start ? controller.start : controller.end;
    final initial =
        Date.tryParse(field.text.trim())?.toDateTime() ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (picked != null && mounted) {
      setState(() => field.text = Date.fromDateTime(picked).iso);
    }
  }

  List<Widget> _fields() {
    final controller = widget.controller;
    return [
      TextFormField(
        controller: controller.name,
        focusNode: _name,
        autofocus: widget.fullScreen,
        maxLength: 100,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Nombre', helperText: ''),
        validator: controller.validateName,
        onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
      ),
      const SizedBox(height: AppSpacing.md),
      TextFormField(
        controller: controller.description,
        focusNode: _description,
        maxLines: 3,
        textInputAction: TextInputAction.newline,
        decoration: const InputDecoration(labelText: 'Descripción'),
      ),
      const SizedBox(height: AppSpacing.md),
      TextFormField(
        controller: controller.start,
        focusNode: _start,
        keyboardType: TextInputType.datetime,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: 'Inicio (YYYY-MM-DD)',
          hintText: '2026-01-01',
          suffixIcon: IconButton(
            tooltip: 'Elegir fecha',
            icon: const Icon(Icons.calendar_today),
            onPressed: () => _pickDate(start: true),
          ),
        ),
        validator: controller.validateDate,
        onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
      ),
      const SizedBox(height: AppSpacing.md),
      TextFormField(
        controller: controller.end,
        focusNode: _end,
        keyboardType: TextInputType.datetime,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: 'Fin (YYYY-MM-DD, opcional)',
          suffixIcon: IconButton(
            tooltip: 'Elegir fecha',
            icon: const Icon(Icons.calendar_today),
            onPressed: () => _pickDate(start: false),
          ),
        ),
        validator: controller.validateEnd,
      ),
      const SizedBox(height: AppSpacing.md),
      DropdownButtonFormField<String>(
        initialValue: controller.color,
        focusNode: _color,
        decoration: const InputDecoration(labelText: 'Color'),
        items: const [
          DropdownMenuItem(value: '#2E6B4E', child: Text('Verde')),
          DropdownMenuItem(value: '#5A4A86', child: Text('Morado')),
          DropdownMenuItem(value: '#B25A2E', child: Text('Terracota')),
          DropdownMenuItem(value: '#2E5A86', child: Text('Azul')),
        ],
        onChanged: (value) =>
            setState(() => controller.color = value ?? controller.color),
      ),
      if (widget.controller.isEdit) ...[
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<String>(
          initialValue: controller.status,
          decoration: const InputDecoration(labelText: 'Estado'),
          items: const [
            DropdownMenuItem(value: 'active', child: Text('Activo')),
            DropdownMenuItem(value: 'archived', child: Text('Archivado')),
          ],
          onChanged: (value) =>
              setState(() => controller.status = value ?? controller.status),
        ),
      ],
      if (controller.error != null) ...[
        const SizedBox(height: AppSpacing.md),
        Text(
          controller.error!,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ],
    ];
  }

  Widget _actions() {
    final controller = widget.controller;
    final errorColor = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: Row(
        children: [
          if (widget.onDelete != null)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: errorColor),
              onPressed: controller.saving ? null : _delete,
              child: const Text('Eliminar'),
            ),
          const Spacer(),
          TextButton(
            onPressed: controller.saving
                ? null
                : () => widget.onResult(ProjectFormResult.cancelled),
            child: const Text('Cancelar'),
          ),
          const SizedBox(width: AppSpacing.sm),
          FilledButton(
            onPressed: controller.saving ? null : _submit,
            child: controller.saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(controller.isEdit ? 'Guardar' : 'Crear'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: widget.fullScreen ? MainAxisSize.max : MainAxisSize.min,
        children: [..._fields(), _actions()],
      ),
    );
    if (widget.fullScreen) {
      return Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: form,
              ),
            ),
          ),
        ],
      );
    }
    return SingleChildScrollView(
      controller: _scroll,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: form,
      ),
    );
  }
}

/// Pantalla completa usada en móvil. El [ProjectFormController] se comparte
/// con la versión de escritorio, por lo que los valores no se pierden.
class ProjectFormPage extends StatelessWidget {
  const ProjectFormPage({
    required this.controller,
    required this.title,
    required this.userId,
    required this.onSave,
    required this.onResult,
    this.onDelete,
    super.key,
  });

  final ProjectFormController controller;
  final String title;
  final String userId;
  final Future<void> Function(Project project) onSave;
  final Future<void> Function()? onDelete;
  final void Function(ProjectFormResult result) onResult;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        leading: IconButton(
          tooltip: 'Cerrar',
          icon: const Icon(Icons.close),
          onPressed: () => onResult(ProjectFormResult.cancelled),
        ),
      ),
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: ProjectForm(
          controller: controller,
          userId: userId,
          fullScreen: true,
          ownsController: true,
          onSave: onSave,
          onDelete: onDelete,
          onResult: onResult,
        ),
      ),
    );
  }
}
