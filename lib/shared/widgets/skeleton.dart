import 'package:flutter/material.dart';

import '../../core/providers/core_providers.dart';
import '../../core/theme/tokens.dart';

/// Bloques base de carga. Son estáticos a propósito: comunican la espera sin
/// animaciones infinitas que consuman recursos ni impidan `pumpAndSettle`.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = AppRadius.sm,
    this.margin,
  });

  final double? width;
  final double height;
  final double radius;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        color: p.surfaceMuted,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: p.border.withValues(alpha: 0.55)),
      ),
    );
  }
}

/// Línea de texto simulada que ocupa una fracción del ancho disponible.
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.widthFactor = 1, this.height = 12});

  final double widthFactor;
  final double height;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor.clamp(0.05, 1.0),
      child: SkeletonBox(height: height, radius: 6),
    );
  }
}

class _SkeletonSemantics extends StatelessWidget {
  const _SkeletonSemantics({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Cargando contenido',
      container: true,
      child: ExcludeSemantics(child: child),
    );
  }
}

/// Lista genérica: icono, dos líneas y un valor a la derecha.
class SkeletonList extends StatelessWidget {
  const SkeletonList({
    super.key,
    this.itemCount = 6,
    this.dense = false,
    this.padding = EdgeInsets.zero,
  });

  final int itemCount;
  final bool dense;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final avatar = dense ? 28.0 : 40.0;
    return _SkeletonSemantics(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < itemCount; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i == itemCount - 1 ? 0 : AppSpacing.md,
                ),
                child: Row(
                  children: [
                    SkeletonBox(
                      width: avatar,
                      height: avatar,
                      radius: AppRadius.pill,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonLine(widthFactor: 0.72, height: 13),
                          SizedBox(height: 8),
                          SkeletonLine(widthFactor: 0.46, height: 10),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    const SkeletonBox(width: 56, height: 14, radius: 6),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    return Container(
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
              const SkeletonBox(width: 40, height: 40, radius: AppRadius.pill),
              const SizedBox(width: AppSpacing.md),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLine(widthFactor: 0.58, height: 14),
                    SizedBox(height: 8),
                    SkeletonLine(widthFactor: 0.36, height: 10),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              const SkeletonBox(width: 58, height: 16, radius: 6),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          const SkeletonLine(widthFactor: 0.82, height: 10),
          const SizedBox(height: AppSpacing.sm),
          const SkeletonLine(widthFactor: 0.42, height: 10),
        ],
      ),
    );
  }
}

/// Tarjetas de suscripciones/proyectos. Con [grid] imita el `Wrap` responsive
/// de dos columnas en escritorio y una sola columna en móvil.
class SkeletonCards extends StatelessWidget {
  const SkeletonCards({super.key, this.itemCount = 3, this.grid = false});

  final int itemCount;
  final bool grid;

  @override
  Widget build(BuildContext context) {
    if (!grid) {
      return _SkeletonSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < itemCount; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i == itemCount - 1 ? 0 : AppSpacing.md,
                ),
                child: const _SkeletonCard(),
              ),
          ],
        ),
      );
    }
    return _SkeletonSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth >= 740
              ? (constraints.maxWidth - AppSpacing.md) / 2
              : constraints.maxWidth;
          return Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: [
              for (var i = 0; i < itemCount; i++)
                SizedBox(width: width, child: const _SkeletonCard()),
            ],
          );
        },
      ),
    );
  }
}

/// Cabecera + secciones + listas para pantallas agregadas como Inicio o Jardín.
class SkeletonDashboard extends StatelessWidget {
  const SkeletonDashboard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    return _SkeletonSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: p.border),
            ),
            child: const Row(
              children: [
                SkeletonBox(width: 48, height: 48, radius: AppRadius.pill),
                SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine(widthFactor: 0.55, height: 15),
                      SizedBox(height: 8),
                      SkeletonLine(widthFactor: 0.78, height: 10),
                    ],
                  ),
                ),
                SizedBox(width: AppSpacing.md),
                SkeletonBox(width: 52, height: 52, radius: AppRadius.sm),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          const SkeletonLine(widthFactor: 0.3, height: 18),
          const SizedBox(height: AppSpacing.md),
          const SkeletonList(itemCount: 3, dense: true),
          const SizedBox(height: AppSpacing.xl),
          const SkeletonLine(widthFactor: 0.36, height: 18),
          const SizedBox(height: AppSpacing.md),
          const SkeletonCards(itemCount: 2, grid: true),
          const SizedBox(height: AppSpacing.xl),
          const SkeletonLine(widthFactor: 0.32, height: 18),
          const SizedBox(height: AppSpacing.md),
          const SkeletonList(itemCount: 2, dense: true),
        ],
      ),
    );
  }
}

/// Detalle genérico (tareas, proyectos) con cabecera, chips y secciones.
class SkeletonDetail extends StatelessWidget {
  const SkeletonDetail({super.key});

  @override
  Widget build(BuildContext context) {
    return const _SkeletonSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLine(widthFactor: 0.55, height: 26),
          SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              SkeletonBox(width: 92, height: 26, radius: AppRadius.sm),
              SkeletonBox(width: 124, height: 26, radius: AppRadius.sm),
              SkeletonBox(width: 82, height: 26, radius: AppRadius.sm),
            ],
          ),
          SizedBox(height: AppSpacing.lg),
          SkeletonLine(widthFactor: 0.92, height: 12),
          SizedBox(height: AppSpacing.sm),
          SkeletonLine(widthFactor: 0.68, height: 12),
          SizedBox(height: AppSpacing.xl),
          SkeletonBox(width: 176, height: 44, radius: AppRadius.sm),
          SizedBox(height: AppSpacing.xxl),
          SkeletonLine(widthFactor: 0.34, height: 18),
          SizedBox(height: AppSpacing.md),
          SkeletonList(itemCount: 3, dense: true),
        ],
      ),
    );
  }
}

/// Campos de formulario mientras se precargan datos existentes.
class SkeletonForm extends StatelessWidget {
  const SkeletonForm({super.key, this.fieldCount = 4});

  final int fieldCount;

  @override
  Widget build(BuildContext context) {
    return _SkeletonSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < fieldCount; i++) ...[
            const SkeletonLine(widthFactor: 0.28, height: 10),
            const SizedBox(height: AppSpacing.sm),
            const SkeletonBox(height: 52, radius: AppRadius.sm),
            const SizedBox(height: AppSpacing.lg),
          ],
          const SizedBox(height: AppSpacing.sm),
          const SkeletonBox(height: 48, radius: AppRadius.sm),
        ],
      ),
    );
  }
}
