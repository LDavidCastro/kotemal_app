import 'package:flutter_test/flutter_test.dart';
import 'package:kotemal_app/core/services/store_hours_service.dart';

void main() {
  group('StoreHoursService.evaluate', () {
    const settings = StoreHoursSettings();

    test('usa el horario predeterminado de 5:00 PM a 10:00 PM', () {
      expect(settings.openHour, 17);
      expect(settings.openMinute, 0);
      expect(settings.closeHour, 22);
      expect(settings.closeMinute, 0);
      expect(settings.manualOverride, 'auto');
    });

    test('marca pre-orden antes de abrir y calcula los tiempos', () {
      final status = StoreHoursService.evaluate(
        settings,
        DateTime(2026, 12, 6, 15, 30),
      );

      expect(status.state, StoreHoursState.early);
      expect(status.timeUntilOpen, const Duration(minutes: 90));
      expect(status.timeUntilOpenLabel, '1 h 30 min');
      expect(status.openingTimeLabel, '5:00 PM');
      expect(status.estimatedReadyAt, DateTime(2026, 12, 6, 17, 20));
      expect(status.preOrderNotePrefix, '[PRE-ORDEN · Apertura 5:00 PM]');
    });

    test('el intervalo incluye apertura y excluye cierre', () {
      expect(
        StoreHoursService.evaluate(settings, DateTime(2026, 12, 6, 17)).state,
        StoreHoursState.open,
      );
      expect(
        StoreHoursService.evaluate(
          settings,
          DateTime(2026, 12, 6, 21, 59),
        ).state,
        StoreHoursState.open,
      );
      expect(
        StoreHoursService.evaluate(settings, DateTime(2026, 12, 6, 22)).state,
        StoreHoursState.closed,
      );
    });

    test('soporta cierre a medianoche', () {
      const midnightSettings = StoreHoursSettings(closeHour: 0);

      expect(
        StoreHoursService.evaluate(
          midnightSettings,
          DateTime(2026, 12, 6, 23, 59),
        ).state,
        StoreHoursState.open,
      );
      expect(
        StoreHoursService.evaluate(
          midnightSettings,
          DateTime(2026, 12, 7),
        ).state,
        StoreHoursState.early,
      );
      expect(
        StoreHoursService.evaluate(
          midnightSettings,
          DateTime(2026, 12, 7, 16, 59),
        ).state,
        StoreHoursState.early,
      );
      expect(
        StoreHoursService.evaluate(
          midnightSettings,
          DateTime(2026, 12, 7, 17),
        ).state,
        StoreHoursState.open,
      );
    });

    test(
      'mantiene abierto después de medianoche y calcula la próxima apertura',
      () {
        const overnightSettings = StoreHoursSettings(closeHour: 1);

        final afterMidnight = StoreHoursService.evaluate(
          overnightSettings,
          DateTime(2026, 12, 7, 0, 30),
        );
        expect(afterMidnight.state, StoreHoursState.open);
        expect(afterMidnight.openingAt, DateTime(2026, 12, 6, 17));
        expect(afterMidnight.closingAt, DateTime(2026, 12, 7, 1));

        final beforeOpening = StoreHoursService.evaluate(
          overnightSettings,
          DateTime(2026, 12, 7, 2),
        );
        expect(beforeOpening.state, StoreHoursState.early);
        expect(beforeOpening.openingAt, DateTime(2026, 12, 7, 17));
        expect(beforeOpening.timeUntilOpen, const Duration(hours: 15));
        expect(beforeOpening.estimatedReadyAt, DateTime(2026, 12, 7, 17, 20));
      },
    );

    test('los controles manuales tienen prioridad sobre el horario', () {
      const forcedOpen = StoreHoursSettings(manualOverride: 'open');
      const forcedClosed = StoreHoursSettings(manualOverride: 'closed');

      expect(
        StoreHoursService.evaluate(forcedOpen, DateTime(2026, 12, 6, 8)).state,
        StoreHoursState.open,
      );
      expect(
        StoreHoursService.evaluate(
          forcedClosed,
          DateTime(2026, 12, 6, 18),
        ).state,
        StoreHoursState.closed,
      );
    });
  });
}
