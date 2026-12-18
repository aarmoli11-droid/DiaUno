import 'package:flutter/material.dart';

import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/async_view.dart';

/// Pantalla de Tiempo en modo mantenimiento.
///
/// No consulta el temporizador activo ni los registros, no crea ni modifica
/// datos y no programa temporizadores en segundo plano. Cualquier registro ya
/// persistido en `time_entries` con `ended_at IS NULL` (temporizador activo)
/// permanece intacto, sin detenerse ni actualizarse, y requerirá revisión manual
/// cuando se reactive la función.
class TimeScreen extends StatelessWidget {
  const TimeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tiempo')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: const EmptyState(
                icon: Icons.timer_outlined,
                title: 'Temporizador',
                message:
                    'El temporizador está temporalmente en mantenimiento. '
                    'Estamos trabajando en esta funcionalidad para ofrecerte '
                    'una mejor experiencia',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
