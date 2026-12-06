abstract final class Formatters {
  static String currency(num value, {String symbol = 'Q'}) {
    final parts = value.toStringAsFixed(2).split('.');
    final whole = parts.first;
    final isNegative = whole.startsWith('-');
    final digits = isNegative ? whole.substring(1) : whole;
    final buffer = StringBuffer();

    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }

    return '${isNegative ? '-' : ''}$symbol$buffer.${parts.last}';
  }

  static String dateTime(DateTime value) {
    final local = value.toLocal();
    String twoDigits(int number) => number.toString().padLeft(2, '0');

    return '${twoDigits(local.day)}/${twoDigits(local.month)}/${local.year} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }

  static String time12h(DateTime value) {
    final local = value.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour < 12 ? 'AM' : 'PM';

    return '$hour:$minute $period';
  }

  static DateTime calculateEstimatedReadyAt({
    required int totalItems,
    required String deliveryType,
    DateTime? startAt,
  }) {
    final extraItems = (totalItems - 2).clamp(0, 100);
    final prepMinutes = (15 + extraItems * 3).clamp(15, 45);
    final deliveryMinutes = deliveryType == 'domicilio' ? 10 : 0;

    return (startAt ?? DateTime.now()).toUtc().add(
      Duration(minutes: prepMinutes + deliveryMinutes),
    );
  }
}
