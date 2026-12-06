import 'package:flutter/material.dart';

import '../services/store_hours_service.dart';

abstract final class StoreHoursOrderGuard {
  /// Devuelve el estado vigente solo cuando el pedido puede continuar.
  static Future<StoreHoursStatus?> validate(BuildContext context) async {
    final status = await StoreHoursService().getCurrentStatus(
      forceRefresh: true,
    );
    if (!context.mounted) return null;

    if (status.isClosed) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Local cerrado'),
          content: Text(
            'El local está cerrado en este momento. Nuestro horario es de '
            '${status.openingTimeLabel} a ${status.closingTimeLabel}. '
            'Por favor, vuelve durante nuestro horario de atención.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
      return null;
    }

    if (status.isEarly) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Local aún cerrado'),
          content: Text(
            'Abrimos a las ${status.openingTimeLabel} '
            '(faltan ${status.timeUntilOpenLabel}). Si envías tu pedido ahora, '
            'comenzará a prepararse al abrir y estará listo aprox. a las '
            '${status.estimatedReadyTimeLabel}. ¿Deseas continuar?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Sí, dejar pedido'),
            ),
          ],
        ),
      );
      return confirmed == true ? status : null;
    }

    return status;
  }
}
