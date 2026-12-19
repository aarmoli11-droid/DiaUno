import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/date_x.dart';
import '../../../core/utils/money_x.dart';
import '../../../shared/widgets/async_view.dart';
import '../../../shared/widgets/skeleton.dart';
import '../../auth/application/auth_controller.dart';
import '../../projects/application/projects_controller.dart';
import '../application/finance_controller.dart';
import '../domain/finance.dart';

/// Hueco que ocupa la barra inferior móvil del shell (56 de barra + 8 de
/// margen). Finanzas vive fuera del shell, así que eleva su FAB lo mismo que
/// las pantallas que sí están dentro para conservar la misma posición.
const double _mobileShellFabLift = 56 + 8;
const double _fabSize = 56;
const double _fabMargin = 16;
const double _fabContentGap = 16;
const double _fabListClearance = _fabSize + _fabMargin + _fabContentGap;

class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  FinancePeriod _period = FinancePeriod.month;
  Date? _start;
  Date? _end;

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    final mobileShell = MediaQuery.sizeOf(context).width < 900;
    final fabLift = mobileShell ? _mobileShellFabLift : 0.0;
    final listBottomInset = _fabListClearance + fabLift;
    final currentUserId = ref.watch(currentUserProvider)?.id;
    final transactions = ref.watch(
      transactionsProvider((from: null, to: null)),
    );
    final filtered = transactions.whenData(
      (list) => filterTransactions(list, _period, start: _start, end: _end),
    );
    // Durante la carga inicial o ante un error no se muestran ceros que
    // parezcan datos reales; el resumen sólo aparece con datos disponibles.
    final visible = filtered.hasValue && !filtered.hasError
        ? filtered.value
        : null;
    final summary = FinanceSummary.from(visible ?? const []);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finanzas'),
        actions: [
          IconButton(
            tooltip: 'Exportar CSV',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: visible == null
                ? null
                : () async {
                    if (visible.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('No hay movimientos para exportar.'),
                        ),
                      );
                      return;
                    }
                    final csv = ref
                        .read(financeRepositoryProvider)
                        .exportCsv(visible);
                    await Clipboard.setData(ClipboardData(text: csv));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('CSV copiado al portapapeles.'),
                        ),
                      );
                    }
                  },
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppSpacing.navMaxWidth,
                  ),
                  child: _FinancePeriodSelector(
                    selected: _period,
                    onSelected: _selectPeriod,
                  ),
                ),
              ),
            ),
            if (visible != null) ...[
              _SummaryStrip(summary: summary, currency: 'USD'),
              const SizedBox(height: AppSpacing.md),
            ],
            Expanded(
              child: AsyncView(
                value: filtered,
                onRetry: () => ref.invalidate(transactionsProvider),
                empty: (list) => list.isEmpty,
                skeleton: const SkeletonList(
                  itemCount: 6,
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                ),
                emptyBuilder: (context) => SingleChildScrollView(
                  padding: EdgeInsets.only(bottom: listBottomInset),
                  child: const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Sin movimientos',
                    message:
                        'Registra un gasto o ingreso para verlo en este periodo.',
                  ),
                ),
                builder: (context, list) => ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    listBottomInset,
                  ),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final t = list[index];
                    final isIncome = t.type == TransactionType.income;
                    final canEdit = t.ownerId == currentUserId;
                    return ListTile(
                      key: ValueKey('transaction-tile-${t.id}'),
                      onTap: canEdit
                          ? () => context.push('/finance/${t.id}/edit')
                          : null,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: p.surfaceMuted,
                        child: Icon(
                          isIncome ? Icons.south_west : Icons.north_east,
                          color: isIncome ? p.success : p.error,
                          size: 18,
                        ),
                      ),
                      title: Text(
                        t.description.isEmpty ? t.category : t.description,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      subtitle: Text(
                        '${t.occurredOn.shortDate} · ${t.category} · ${t.paymentStatus == PaymentStatus.paid
                            ? 'Pagado'
                            : t.paymentStatus == PaymentStatus.pending
                            ? 'Pendiente'
                            : t.paymentStatus == PaymentStatus.overdue
                            ? 'Vencido'
                            : 'Cancelado'}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${isIncome ? '+' : '-'}${formatMoney(t.amount, currency: t.currency)}',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  color: isIncome ? p.success : p.text,
                                ),
                          ),
                          if (t.ownerId == currentUserId) ...[
                            const SizedBox(width: AppSpacing.xs),
                            IconButton(
                              key: ValueKey('transaction-delete-${t.id}'),
                              tooltip: 'Eliminar movimiento',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              color: p.error,
                              onPressed: () =>
                                  _confirmDeleteTransaction(context, ref, t),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: Padding(
        padding: EdgeInsets.only(bottom: fabLift),
        child: FloatingActionButton(
          tooltip: 'Registrar movimiento',
          onPressed: () => context.push('/finance/new'),
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  Future<void> _selectPeriod(FinancePeriod period) async {
    if (period == FinancePeriod.range) {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
        initialDateRange: _start != null && _end != null
            ? DateTimeRange(
                start: _start!.toDateTime(),
                end: _end!.toDateTime(),
              )
            : null,
        helpText: 'Seleccionar rango de fechas',
        saveText: 'Aplicar',
        cancelText: 'Cancelar',
      );
      if (range == null || !mounted) return;
      setState(() {
        _start = Date.fromDateTime(range.start);
        _end = Date.fromDateTime(range.end);
        _period = FinancePeriod.range;
      });
      return;
    }
    setState(() => _period = period);
  }
}

/// Selector de periodo compacto.
///
/// Conserva la forma de píldora y la altura de 40 px, con las cuatro opciones
/// en una sola fila centrada. Cada opción reserva el mismo espacio a ambos
/// lados de la etiqueta: el izquierdo aloja el check y el derecho queda vacío,
/// de modo que el texto permanece centrado y no se desplaza al cambiar de
/// periodo. En anchos estrechos, los espacios y el padding se reducen
/// proporcionalmente para evitar desbordes sin scroll horizontal.
class _FinancePeriodSelector extends StatelessWidget {
  const _FinancePeriodSelector({
    required this.selected,
    required this.onSelected,
  });

  final FinancePeriod selected;
  final ValueChanged<FinancePeriod> onSelected;

  static const _options = <(FinancePeriod, String)>[
    (FinancePeriod.day, 'Día'),
    (FinancePeriod.week, 'Semana'),
    (FinancePeriod.month, 'Mes'),
    (FinancePeriod.range, 'Rango'),
  ];

  static const double _maxSlot = 18;
  static const double _maxGap = AppSpacing.xs;
  static const double _maxPadding = AppSpacing.xs;
  static const double _dividerWidth = 1;
  static const double _compactGutter = AppSpacing.sm;

  static double _measureLabel(
    String label,
    TextStyle? style,
    TextDirection direction,
    TextScaler textScaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      maxLines: 1,
      textDirection: direction,
      textScaler: textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    final pill = BorderRadius.circular(AppRadius.pill);
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(color: p.text);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final labelWidths = [
      for (final (_, label) in _options)
        _measureLabel(label, labelStyle, textDirection, textScaler),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final rawTarget = available - _compactGutter * 2;
        final targetWidth = available.isFinite
            ? (rawTarget < 0 ? 0.0 : rawTarget)
            : double.infinity;
        final dividersWidth = (_options.length - 1) * _dividerWidth;
        final labelsWidth = labelWidths.fold<double>(
          0,
          (total, width) => total + width,
        );
        final maxSide = _maxSlot + _maxGap + _maxPadding;
        final rawSide = targetWidth.isFinite
            ? (targetWidth - dividersWidth - labelsWidth) /
                  (_options.length * 2)
            : maxSide;
        final sideBudget = rawSide < 0
            ? 0.0
            : (rawSide > maxSide ? maxSide : rawSide);
        final scale = sideBudget / maxSide;
        final metrics = _PeriodOptionMetrics(
          slot: _maxSlot * scale,
          gap: _maxGap * scale,
          padding: _maxPadding * scale,
        );

        return Center(
          child: Container(
            key: const ValueKey('finance-period-selector'),
            height: 40,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: p.surface, borderRadius: pill),
            foregroundDecoration: BoxDecoration(
              borderRadius: pill,
              border: Border.all(color: p.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _options.length; i++) ...[
                  if (i > 0)
                    VerticalDivider(
                      width: _dividerWidth,
                      thickness: 1,
                      color: p.border,
                    ),
                  Flexible(
                    fit: FlexFit.loose,
                    flex: ((labelWidths[i] + sideBudget * 2) * 100)
                        .round()
                        .clamp(1, 1 << 30)
                        .toInt(),
                    child: _FinancePeriodButton(
                      period: _options[i].$1,
                      label: _options[i].$2,
                      selected: selected == _options[i].$1,
                      onTap: () => onSelected(_options[i].$1),
                      metrics: metrics,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PeriodOptionMetrics {
  const _PeriodOptionMetrics({
    required this.slot,
    required this.gap,
    required this.padding,
  });

  final double slot;
  final double gap;
  final double padding;
}

class _FinancePeriodButton extends StatelessWidget {
  const _FinancePeriodButton({
    required this.period,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.metrics,
  });

  final FinancePeriod period;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final _PeriodOptionMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    final radius = BorderRadius.circular(AppRadius.pill);
    return Semantics(
      button: true,
      selected: selected,
      child: AnimatedContainer(
        key: ValueKey('finance-period-${period.name}'),
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        decoration: BoxDecoration(color: selected ? p.surfaceMuted : p.surface),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: metrics.padding),
              child: Center(
                widthFactor: 1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      key: ValueKey('finance-period-check-slot-${period.name}'),
                      width: metrics.slot,
                      height: metrics.slot,
                      child: selected
                          ? Icon(
                              Icons.check,
                              key: ValueKey(
                                'finance-period-check-${period.name}',
                              ),
                              size: metrics.slot,
                              color: p.text,
                            )
                          : null,
                    ),
                    SizedBox(width: metrics.gap),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(
                          context,
                        ).textTheme.labelLarge?.copyWith(color: p.text),
                      ),
                    ),
                    SizedBox(width: metrics.gap),
                    SizedBox(
                      key: ValueKey(
                        'finance-period-trailing-slot-${period.name}',
                      ),
                      width: metrics.slot,
                      height: metrics.slot,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _confirmDeleteTransaction(
  BuildContext context,
  WidgetRef ref,
  Transaction transaction,
) async {
  final p = paletteFor(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Eliminar movimiento'),
      content: Text(
        'Se borrarán también su distribución, comprobantes y notificaciones '
        'relacionados. Esta acción no se puede deshacer.',
        style: Theme.of(
          dialogContext,
        ).textTheme.bodyMedium?.copyWith(color: p.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: p.error),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await ref
        .read(financeActionsProvider.notifier)
        .deleteTransaction(transaction.id);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Movimiento eliminado.')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo eliminar: ${errorMessageFor(e)}')),
      );
    }
  }
}

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({required this.summary, required this.currency});

  final FinanceSummary summary;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Row(
        children: [
          _SummaryCell(
            label: 'Ingresos',
            value: formatMoney(summary.income, currency: currency),
            color: p.success,
          ),
          _SummaryCell(
            label: 'Gastos',
            value: formatMoney(summary.expense, currency: currency),
            color: p.error,
          ),
          _SummaryCell(
            label: 'Balance',
            value: formatMoney(summary.balance, currency: currency),
            color: p.primary,
          ),
        ],
      ),
    );
  }
}

class _SummaryCell extends StatelessWidget {
  const _SummaryCell({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        FittedBox(
          child: Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: color),
          ),
        ),
      ],
    ),
  );
}

class TransactionFormScreen extends ConsumerStatefulWidget {
  const TransactionFormScreen({this.transactionId, super.key});

  final String? transactionId;

  @override
  ConsumerState<TransactionFormScreen> createState() =>
      _TransactionFormScreenState();
}

class _TransactionFormScreenState extends ConsumerState<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _category = TextEditingController(text: 'general');
  final _date = TextEditingController(text: Date.today().iso);
  TransactionType _type = TransactionType.expense;
  PaymentStatus _status = PaymentStatus.paid;
  String _currency = 'USD';
  bool _saving = false;
  String? _error;
  Transaction? _existing;
  bool _loadingExisting = false;
  String? _loadError;

  bool get _isEditing => widget.transactionId != null;

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _loadingExisting = true;
      _loadExisting();
    }
  }

  Future<void> _loadExisting() async {
    final id = widget.transactionId;
    if (id == null) return;
    final retrying = _loadError != null;
    if (!_loadingExisting || retrying) {
      setState(() {
        _loadingExisting = true;
        _loadError = null;
      });
    }
    if (retrying) {
      ref.invalidate(transactionsProvider);
      ref.invalidate(transactionDetailProvider(id));
    }
    try {
      final found = await ref.read(transactionDetailProvider(id).future);
      if (!mounted) return;
      if (found == null) {
        setState(() {
          _loadingExisting = false;
          _loadError =
              'No encontramos ese movimiento o ya no tienes acceso a él.';
        });
        return;
      }
      _existing = found;
      _description.text = found.description;
      _amount.text = found.amount.toStringAsFixed(2);
      _category.text = found.category;
      _date.text = found.occurredOn.iso;
      _type = found.type;
      _status = found.paymentStatus;
      _currency = found.currency;
      setState(() => _loadingExisting = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingExisting = false;
        _loadError = errorMessageFor(e);
      });
    }
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _category.dispose();
    _date.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final date = Date.tryParse(_date.text);
    final amount = double.tryParse(_amount.text.replaceAll(',', '.'));
    if (date == null || amount == null || amount <= 0) {
      setState(() => _error = 'Revisa la fecha y el importe.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = _existing;
      if (existing != null) {
        final updated = Transaction(
          id: existing.id,
          ownerId: existing.ownerId,
          type: _type,
          category: _category.text.trim().isEmpty
              ? 'general'
              : _category.text.trim(),
          amount: existing.amount,
          currency: existing.currency,
          description: _description.text.trim(),
          occurredOn: date,
          dueDate: existing.dueDate,
          paymentStatus: _status,
          projectId: existing.projectId,
          subscriptionId: existing.subscriptionId,
          reference: existing.reference,
          createdAt: existing.createdAt,
        );
        await ref
            .read(financeActionsProvider.notifier)
            .updateTransaction(updated);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Movimiento actualizado.')),
        );
        context.pop();
      } else {
        final userId = ref.read(currentUserProvider)?.id ?? '';
        final transaction = Transaction(
          id: '',
          ownerId: userId,
          type: _type,
          category: _category.text.trim().isEmpty
              ? 'general'
              : _category.text.trim(),
          amount: amount,
          currency: _currency,
          description: _description.text.trim(),
          occurredOn: date,
          paymentStatus: _status,
          createdAt: DateTime.now(),
        );
        await ref
            .read(financeActionsProvider.notifier)
            .createTransaction(transaction);
        if (mounted) context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorMessageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _isEditing ? 'Editar movimiento' : 'Registrar movimiento';
    if (_isEditing && _loadingExisting) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: const SkeletonForm(fieldCount: 4),
              ),
            ),
          ),
        ),
      );
    }
    if (_isEditing && _loadError != null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: LoadErrorView(
                  message: _loadError!,
                  onRetry: _loadExisting,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Form(
            key: _formKey,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<TransactionType>(
                      segments: const [
                        ButtonSegment(
                          value: TransactionType.expense,
                          label: Text('Gasto'),
                        ),
                        ButtonSegment(
                          value: TransactionType.income,
                          label: Text('Ingreso'),
                        ),
                      ],
                      selected: {_type},
                      onSelectionChanged: (v) =>
                          setState(() => _type = v.first),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      key: const ValueKey('transaction-description-field'),
                      controller: _description,
                      autofocus: !_isEditing,
                      decoration: const InputDecoration(
                        labelText: 'Descripción',
                      ),
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Escribe una descripción'
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('transaction-amount-field'),
                            controller: _amount,
                            enabled: !_isEditing,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Importe',
                            ),
                            validator: (v) =>
                                (double.tryParse(
                                          (v ?? '').trim().replaceAll(',', '.'),
                                        ) ??
                                        0) >
                                    0
                                ? null
                                : 'Mayor que cero',
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        SizedBox(
                          width: 132,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('transaction-currency-field'),
                            initialValue: _currency,
                            decoration: const InputDecoration(
                              labelText: 'Moneda',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'USD',
                                child: Text('USD'),
                              ),
                              DropdownMenuItem(
                                value: 'EUR',
                                child: Text('EUR'),
                              ),
                              DropdownMenuItem(
                                value: 'CRC',
                                child: Text('CRC'),
                              ),
                            ],
                            onChanged: _isEditing
                                ? null
                                : (v) => setState(() => _currency = v ?? 'USD'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('transaction-date-field'),
                            controller: _date,
                            decoration: const InputDecoration(
                              labelText: 'Fecha (YYYY-MM-DD)',
                            ),
                            validator: (v) => Date.tryParse(v?.trim()) == null
                                ? 'Usa el formato YYYY-MM-DD'
                                : null,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('transaction-category-field'),
                            controller: _category,
                            decoration: const InputDecoration(
                              labelText: 'Categoría',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    DropdownButtonFormField<PaymentStatus>(
                      key: const ValueKey('transaction-status-field'),
                      initialValue: _status,
                      decoration: const InputDecoration(labelText: 'Estado'),
                      items: PaymentStatus.values
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(v.label),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _status = v ?? _status),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    InfoCard(
                      text: _isEditing
                          ? 'El importe y la moneda de un movimiento existente no se pueden modificar; el resto de datos sí.'
                          : 'El importe histórico es inmutable: se guarda una vez y no se reescribe.',
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.lg),
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    FilledButton(
                      key: const ValueKey('transaction-save-button'),
                      onPressed: _saving ? null : _submit,
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _isEditing
                                  ? 'Guardar cambios'
                                  : 'Guardar movimiento',
                            ),
                    ),
                    if (_isEditing) ...[
                      const SizedBox(height: AppSpacing.md),
                      OutlinedButton(
                        key: const ValueKey('transaction-cancel-button'),
                        onPressed: _saving ? null : () => context.pop(),
                        child: const Text('Cancelar'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: p.accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class SubscriptionFormScreen extends ConsumerStatefulWidget {
  const SubscriptionFormScreen({this.subscriptionId, super.key});

  final String? subscriptionId;

  @override
  ConsumerState<SubscriptionFormScreen> createState() =>
      _SubscriptionFormScreenState();
}

class _SubscriptionFormScreenState
    extends ConsumerState<SubscriptionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _provider = TextEditingController();
  final _amount = TextEditingController();
  final _nextPayment = TextEditingController();
  BillingCycle _cycle = BillingCycle.monthly;
  bool _shared = true;
  bool _saving = false;
  String? _error;
  Subscription? _existing;
  bool _loadingExisting = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    if (widget.subscriptionId != null) {
      _loadingExisting = true;
      _load();
    }
  }

  Future<void> _load() async {
    final retrying = _loadError != null;
    if (!_loadingExisting || retrying) {
      setState(() {
        _loadingExisting = true;
        _loadError = null;
      });
    }
    if (retrying) ref.invalidate(subscriptionsProvider);
    try {
      final subs = await ref.read(subscriptionsProvider.future);
      if (!mounted) return;
      final found = subs
          .where((s) => s.id == widget.subscriptionId)
          .cast<Subscription?>()
          .firstOrNull;
      if (found == null) {
        setState(() {
          _loadingExisting = false;
          _loadError =
              'No encontramos esa suscripción o ya no tienes acceso a ella.';
        });
        return;
      }
      _existing = found;
      _name.text = found.name;
      _provider.text = found.provider;
      _amount.text = found.amount.toStringAsFixed(2);
      _nextPayment.text = found.nextPaymentDate?.iso ?? '';
      _cycle = found.billingCycle;
      _shared = found.isShared;
      setState(() => _loadingExisting = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingExisting = false;
        _loadError = errorMessageFor(e);
      });
    }
  }

  Future<void> _confirmDelete() async {
    final existing = _existing;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar suscripción'),
        content: const Text(
          'Se borrarán también sus distribuciones relacionadas. '
          'Esta acción no se puede deshacer.',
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
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(financeActionsProvider.notifier)
          .deleteSubscription(existing.id);
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Suscripción eliminada.')),
      );
      context.pop();
    } catch (e) {
      final message = errorMessageFor(e);
      if (mounted) setState(() => _error = message);
      messenger.showSnackBar(
        SnackBar(content: Text('No se pudo eliminar: $message')),
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _provider.dispose();
    _amount.dispose();
    _nextPayment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final amount = double.tryParse(_amount.text.trim().replaceAll(',', '.'));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Importe no válido.');
      return;
    }
    final nextPayment = Date.tryParse(_nextPayment.text.trim());
    if (_nextPayment.text.trim().isNotEmpty && nextPayment == null) {
      setState(() => _error = 'La fecha de próximo pago no es válida.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final userId = ref.read(currentUserProvider)?.id ?? '';
      final subscription = Subscription(
        id: _existing?.id ?? '',
        ownerId: _existing?.ownerId ?? userId,
        name: _name.text.trim(),
        provider: _provider.text.trim(),
        amount: amount,
        currency: _existing?.currency ?? 'USD',
        billingCycle: _cycle,
        status: _existing?.status ?? 'active',
        isShared: _shared,
        createdAt: _existing?.createdAt ?? DateTime.now(),
        projectId: _existing?.projectId,
        nextPaymentDate: nextPayment,
        distributionCount: _existing?.distributionCount,
      );
      if (_existing == null) {
        final created = await ref
            .read(financeActionsProvider.notifier)
            .createSubscription(subscription);
        if (!mounted) return;
        context.go('/shared/distributions/subscription/${created.id}');
      } else {
        final messenger = ScaffoldMessenger.of(context);
        await ref
            .read(financeActionsProvider.notifier)
            .updateSubscription(subscription);
        if (!mounted) return;
        messenger.showSnackBar(
          const SnackBar(content: Text('Suscripción actualizada.')),
        );
        context.pop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorMessageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _existing == null
        ? 'Nueva suscripción'
        : 'Editar suscripción';
    if (widget.subscriptionId != null && _loadingExisting) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: const SkeletonForm(fieldCount: 5),
              ),
            ),
          ),
        ),
      );
    }
    if (widget.subscriptionId != null && _loadError != null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: LoadErrorView(message: _loadError!, onRetry: _load),
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (_existing != null)
            IconButton(
              key: const ValueKey('subscription-delete-button'),
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Eliminar',
              onPressed: _confirmDelete,
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Form(
            key: _formKey,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('subscription-name-field'),
                      controller: _name,
                      autofocus: _existing == null,
                      decoration: const InputDecoration(labelText: 'Nombre'),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Requerido' : null,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      key: const ValueKey('subscription-provider-field'),
                      controller: _provider,
                      decoration: const InputDecoration(labelText: 'Proveedor'),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      key: const ValueKey('subscription-amount-field'),
                      controller: _amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'Importe'),
                      validator: (v) =>
                          (double.tryParse(
                                    (v ?? '').trim().replaceAll(',', '.'),
                                  ) ??
                                  0) >
                              0
                          ? null
                          : 'Mayor que cero',
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    DropdownButtonFormField<BillingCycle>(
                      initialValue: _cycle,
                      decoration: const InputDecoration(labelText: 'Ciclo'),
                      items: BillingCycle.values
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(v.label),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _cycle = v ?? _cycle),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      controller: _nextPayment,
                      decoration: const InputDecoration(
                        labelText: 'Próximo pago (YYYY-MM-DD)',
                      ),
                      validator: (v) {
                        final text = v?.trim() ?? '';
                        if (text.isEmpty) return null;
                        return Date.tryParse(text) == null
                            ? 'Usa el formato YYYY-MM-DD'
                            : null;
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Compartida'),
                      subtitle: const Text(
                        'Permite distribuir el coste entre proyectos/personas.',
                      ),
                      value: _shared,
                      onChanged: (v) => setState(() => _shared = v),
                    ),
                    const InfoCard(
                      text:
                          'La suscripción se registra una sola vez. Las distribuciones reparten ese importe; no crean gastos nuevos.',
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.lg),
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    FilledButton(
                      key: const ValueKey('subscription-save-button'),
                      onPressed: _saving ? null : _submit,
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _existing == null
                                  ? 'Guardar suscripción'
                                  : 'Guardar cambios',
                            ),
                    ),
                    if (_existing != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      OutlinedButton(
                        key: const ValueKey('subscription-cancel-button'),
                        onPressed: _saving ? null : () => context.pop(),
                        child: const Text('Cancelar'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DistributionScreen extends ConsumerStatefulWidget {
  const DistributionScreen({
    required this.sourceType,
    required this.sourceId,
    super.key,
  });

  final String sourceType;
  final String sourceId;

  @override
  ConsumerState<DistributionScreen> createState() => _DistributionScreenState();
}

class _DistributionScreenState extends ConsumerState<DistributionScreen> {
  final _entries =
      <(String label, double value, String? projectId, String? userId)>[];
  final _value = TextEditingController();
  final _search = TextEditingController();
  DistributionMode _mode = DistributionMode.equal;
  bool _targetIsProject = true;
  String? _selectedId;
  String? _selectedName;
  List<(String id, String name)> _profiles = [];
  int _profilesVersion = 0;
  Timer? _searchDebounce;
  int _searchSeq = 0;
  bool _searching = false;
  String? _searchError;
  double _total = 0;
  String _currency = 'USD';
  bool _loaded = false;
  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  String? _error;
  String? _entryError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final retrying = _loadError != null;
    if (!_loading || retrying) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    if (retrying) {
      if (widget.sourceType == 'subscription') {
        ref.invalidate(subscriptionsProvider);
      } else {
        ref.invalidate(transactionsProvider);
      }
    }
    try {
      double? total;
      String currency = 'USD';
      late final String notFoundMessage;
      if (widget.sourceType == 'subscription') {
        notFoundMessage =
            'No encontramos esa suscripción o ya no tienes acceso a ella.';
        final subs = await ref.read(subscriptionsProvider.future);
        for (final s in subs) {
          if (s.id == widget.sourceId) {
            total = s.amount;
            currency = s.currency;
            break;
          }
        }
      } else {
        notFoundMessage =
            'No encontramos ese movimiento o ya no tienes acceso a él.';
        final list = await ref.read(
          transactionsProvider((from: null, to: null)).future,
        );
        for (final t in list) {
          if (t.id == widget.sourceId) {
            total = t.amount;
            currency = t.currency;
            break;
          }
        }
      }
      if (!mounted) return;
      if (total == null) {
        setState(() {
          _loaded = false;
          _loading = false;
          _total = 0;
          _loadError = notFoundMessage;
        });
        return;
      }
      setState(() {
        _total = total!;
        _currency = currency;
        _loaded = true;
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loaded = false;
        _loadError = errorMessageFor(e);
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _value.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    final query = _search.text.trim();
    _searchSeq++;
    if (query.length < 2) {
      setState(() {
        _profiles = [];
        _profilesVersion++;
        _searching = false;
        _searchError = null;
        _selectedId = null;
        _selectedName = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _searchPeople(query);
    });
  }

  Future<void> _searchPeople(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.length < 2) return;
    final seq = ++_searchSeq;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await ref
          .read(financeRepositoryProvider)
          .searchDistributionProfiles(query);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _profiles = found;
        _profilesVersion++;
        _searching = false;
        if (_selectedId != null && !found.any((p) => p.$1 == _selectedId)) {
          _selectedId = null;
          _selectedName = null;
        }
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _profiles = [];
        _profilesVersion++;
        _searching = false;
        _searchError = errorMessageFor(e);
        _selectedId = null;
        _selectedName = null;
      });
    }
  }

  void _switchTarget(bool toProject) {
    _searchDebounce?.cancel();
    _searchSeq++;
    setState(() {
      _targetIsProject = toProject;
      _selectedId = null;
      _selectedName = null;
      _profiles = [];
      _profilesVersion++;
      _searching = false;
      _searchError = null;
      _entryError = null;
      _search.clear();
    });
  }

  void _addEntry() {
    final id = _selectedId;
    final name = _selectedName;
    if (id == null || name == null) {
      setState(() => _entryError = 'Elige un proyecto o una persona.');
      return;
    }
    final double value;
    if (_mode == DistributionMode.equal) {
      value = 1.0;
    } else {
      final parsed = double.tryParse(_value.text.trim().replaceAll(',', '.'));
      if (parsed == null || parsed <= 0) {
        setState(
          () => _entryError = _mode == DistributionMode.amount
              ? 'Indica un importe mayor que cero.'
              : 'Indica un porcentaje mayor que cero.',
        );
        return;
      }
      if (_mode == DistributionMode.percent && parsed > 100) {
        setState(
          () => _entryError = 'El porcentaje no puede superar el 100 %.',
        );
        return;
      }
      value = parsed;
    }
    final projectId = _targetIsProject ? id : null;
    final userId = _targetIsProject ? null : id;
    if (_entries.any((e) => e.$3 == projectId && e.$4 == userId)) {
      setState(() => _entryError = 'Ese destinatario ya está añadido.');
      return;
    }
    setState(() {
      _entries.add((name, value, projectId, userId));
      _selectedId = null;
      _selectedName = null;
      _value.clear();
      _entryError = null;
      _error = null;
    });
  }

  List<(String, double)> get _calculationEntries =>
      _entries.map((e) => (e.$1, e.$2)).toList();

  /// Ids reales: el backend rechaza filas sin proyecto ni persona.
  List<({String? projectId, String? userId, double value})> get _shares =>
      _entries
          .map((e) => (projectId: e.$3, userId: e.$4, value: e.$2))
          .toList();

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final shares = calculateDistribution(
        total: _total,
        mode: _mode,
        entries: _calculationEntries,
      );
      // Validación local adicional: nunca enviar destinatarios sin id real.
      if (shares.length != _shares.length ||
          _shares.any(
            (s) =>
                (s.projectId == null && s.userId == null) ||
                (s.projectId != null && s.userId != null),
          )) {
        throw const ValidationFailure(
          'Cada participante debe ser un proyecto o una persona real.',
        );
      }
      final messenger = ScaffoldMessenger.of(context);
      await ref
          .read(financeActionsProvider.notifier)
          .saveDistribution(
            sourceType: widget.sourceType,
            sourceId: widget.sourceId,
            mode: _mode,
            shares: _shares,
          );
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Distribución guardada.')),
      );
      context.pop();
    } on ValidationFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _projectPicker() {
    final projects = ref.watch(projectsProvider);
    return AsyncView(
      value: projects,
      onRetry: () => ref.invalidate(projectsProvider),
      skeleton: const SkeletonBox(height: 56, radius: AppRadius.sm),
      builder: (context, list) {
        // Si el proyecto elegido desaparece de la lista, nunca se pasa un
        // valor ausente a los items del desplegable.
        final selected = list.any((p) => p.id == _selectedId)
            ? _selectedId
            : null;
        return DropdownButtonFormField<String>(
          key: ValueKey(
            'project-picker-${selected ?? 'none'}-${list.length}-'
            '${list.map((p) => p.id).join(',')}',
          ),
          decoration: const InputDecoration(
            labelText: 'Proyecto',
            prefixIcon: Icon(Icons.folder_outlined),
          ),
          initialValue: selected,
          items: [
            for (final p in list)
              DropdownMenuItem<String>(value: p.id, child: Text(p.name)),
          ],
          onChanged: (v) {
            String? name;
            for (final p in list) {
              if (p.id == v) name = p.name;
            }
            setState(() {
              _selectedId = v;
              _selectedName = name;
              _entryError = null;
            });
          },
        );
      },
    );
  }

  Widget _personPicker() {
    final selected = _profiles.any((p) => p.$1 == _selectedId)
        ? _selectedId
        : null;
    final p = paletteFor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _search,
          decoration: const InputDecoration(
            labelText: 'Buscar persona por nombre visible',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: _onSearchChanged,
        ),
        if (_searching)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.sm),
            child: LinearProgressIndicator(),
          ),
        if (_searchError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              _searchError!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: p.error),
            ),
          ),
        if (_profiles.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey(
              'person-picker-${selected ?? 'none'}-$_profilesVersion',
            ),
            decoration: const InputDecoration(labelText: 'Persona'),
            initialValue: selected,
            items: [
              for (final person in _profiles)
                DropdownMenuItem<String>(
                  value: person.$1,
                  child: Text(person.$2),
                ),
            ],
            onChanged: (v) {
              String? name;
              for (final person in _profiles) {
                if (person.$1 == v) name = person.$2;
              }
              setState(() {
                _selectedId = v;
                _selectedName = name;
                _entryError = null;
              });
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && !_loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('Distribuir coste')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: const SkeletonForm(fieldCount: 4),
              ),
            ),
          ),
        ),
      );
    }
    if (_loadError != null && !_loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('Distribuir coste')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: LoadErrorView(message: _loadError!, onRetry: _load),
              ),
            ),
          ),
        ),
      );
    }
    List<DistributionShare> preview = [];
    String? previewError;
    try {
      preview = calculateDistribution(
        total: _total,
        mode: _mode,
        entries: _calculationEntries,
      );
    } on ValidationFailure catch (e) {
      previewError = e.message;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Distribuir coste')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InfoCard(
                    text:
                        'Total a repartir: ${formatMoney(_total, currency: _currency)}. El gasto original no se duplica.',
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  SegmentedButton<DistributionMode>(
                    segments: DistributionMode.values
                        .map(
                          (m) => ButtonSegment(value: m, label: Text(m.label)),
                        )
                        .toList(),
                    selected: {_mode},
                    onSelectionChanged: (v) => setState(() {
                      _mode = v.first;
                      _entryError = null;
                    }),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  const Text('Destinatario real'),
                  const SizedBox(height: AppSpacing.sm),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: true,
                        label: Text('Proyecto'),
                        icon: Icon(Icons.folder_outlined),
                      ),
                      ButtonSegment(
                        value: false,
                        label: Text('Persona'),
                        icon: Icon(Icons.person_outline),
                      ),
                    ],
                    selected: {_targetIsProject},
                    onSelectionChanged: (v) => _switchTarget(v.first),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (_targetIsProject) _projectPicker() else _personPicker(),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: _value,
                          enabled: _mode != DistributionMode.equal,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: _mode == DistributionMode.amount
                                ? 'Importe'
                                : _mode == DistributionMode.percent
                                ? '%'
                                : '1 parte',
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      IconButton.filled(
                        tooltip: 'Añadir',
                        onPressed: _selectedId == null ? null : _addEntry,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  if (_entryError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Text(
                        _entryError!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.lg),
                  if (_entries.isEmpty)
                    const EmptyState(
                      icon: Icons.group_outlined,
                      title: 'Sin participantes',
                      message:
                          'Añade al menos una persona o proyecto para repartir el coste.',
                    )
                  else
                    Column(
                      children: _entries.asMap().entries.map((entry) {
                        final index = entry.key;
                        final item = entry.value;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(item.$1),
                          subtitle: Text(
                            _mode == DistributionMode.equal
                                ? '1 parte'
                                : _mode == DistributionMode.percent
                                ? '${item.$2} %'
                                : formatMoney(item.$2, currency: _currency),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () =>
                                setState(() => _entries.removeAt(index)),
                          ),
                        );
                      }).toList(),
                    ),
                  if (previewError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: Text(
                        previewError,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    )
                  else if (preview.isNotEmpty) ...[
                    const Divider(height: AppSpacing.xl),
                    Text(
                      'Vista previa',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    ...preview.map(
                      (s) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(s.label),
                        trailing: Text(
                          formatMoney(s.amount, currency: _currency),
                        ),
                      ),
                    ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.xl),
                  FilledButton(
                    onPressed:
                        _saving || previewError != null || _entries.isEmpty
                        ? null
                        : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Guardar distribución'),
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
