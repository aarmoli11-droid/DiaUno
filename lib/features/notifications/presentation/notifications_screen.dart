import 'package:flutter/material.dart';

import '../../../core/providers/core_providers.dart';
import '../../../core/theme/tokens.dart';

/// Estado informativo: las notificaciones todavía no están disponibles.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = paletteFor(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Notificaciones')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - AppSpacing.xl * 2).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        size: 56,
                        color: p.textSecondary,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'Notificaciones en camino',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: p.text,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Estamos trabajando para que recibas avisos de tus '
                        'proyectos, tareas y pagos en un solo lugar. ¡Muy '
                        'pronto estarán disponibles!',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
