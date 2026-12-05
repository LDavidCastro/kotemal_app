import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../utils/formatters.dart';

/// Totales y distribuciones que alimentan los reportes de cierre.
class ExcelClosingSummary {
  const ExcelClosingSummary({
    required this.totalOrders,
    required this.cash,
    required this.transfer,
    required this.localCount,
    required this.localTotal,
    required this.takeawayCount,
    required this.takeawayTotal,
    required this.deliveryCount,
    required this.deliveryTotal,
    required this.expenses,
  });

  final int totalOrders;
  final double cash;
  final double transfer;
  final int localCount;
  final double localTotal;
  final int takeawayCount;
  final double takeawayTotal;
  final int deliveryCount;
  final double deliveryTotal;
  final double expenses;

  double get revenue => cash + transfer;
  double get netRevenue => revenue - expenses;
}

/// Genera archivos Excel reales con la identidad visual de K'OTEMAL.
class ExcelReportService {
  static const _primary = '#4B2618';
  static const _accent = '#C25229';
  static const _zebra = '#FAF6F1';
  static const _border = '#D5C8BC';
  static const _totalBackground = '#E9E1D9';
  static const _incomeBackground = '#E8F5E9';
  static const _expenseBackground = '#FFEBEE';

  static final _currencyFormat = NumFormat.custom(
    formatCode: '"Q"#,##0.00',
  );

  /// Reporte simple y visual de caja activa o de un cierre individual.
  Uint8List generateDailyClosingXlsx({
    required List<Map<String, dynamic>> orders,
    required DateTime cutoff,
    required ExcelClosingSummary summary,
    Object? closureId,
  }) {
    final excel = _createWorkbook('Cierre del Día');
    final sheet = excel['Cierre del Día'];
    _setWidths(sheet, [14, 14, 18, 18, 10, 26, 32, 18, 18, 22]);

    var row = _writeTitle(sheet, 0, 'K\'OTEMAL - REPORTE DE CIERRE', 8);
    row = _writeKeyValue(sheet, row, 'Fecha/hora', Formatters.dateTime(cutoff));
    row = _writeKeyValue(
      sheet,
      row,
      'Cierre',
      closureId == null ? 'Caja activa' : '#$closureId',
    );
    row = _writeKeyValue(sheet, row, 'Total de órdenes', '${summary.totalOrders}');
    row++;

    row = _writeSection(sheet, row, 'Resumen financiero visual', 8);
    row = _writeFinancialTable(sheet, row, summary);
    row++;

    row = _writeSection(sheet, row, 'Métodos de Pago', 8);
    row = _writePaymentTable(sheet, row, summary);
    row++;

    row = _writeSection(sheet, row, 'Modalidades de Consumo', 8);
    row = _writeModalityTable(sheet, row, summary);
    row++;

    row = _writeSection(sheet, row, 'Órdenes del Día', 8);
    _writeDailyOrders(sheet, row, orders, summary);

    return _encode(excel);
  }

  /// Reporte consolidado del período filtrado, con cuatro pestañas.
  Uint8List generateConsolidatedXlsx({
    required List<Map<String, dynamic>> orders,
    required List<Map<String, dynamic>> closures,
    required List<Map<String, dynamic>> expenses,
    required DateTime generatedAt,
    required String periodLabel,
    required ExcelClosingSummary summary,
  }) {
    final excel = _createWorkbook('Resumen y Gráficas');
    final summarySheet = excel['Resumen y Gráficas'];
    _setWidths(summarySheet, [12, 28, 16, 18, 18, 24, 16, 16]);

    var row = _writeTitle(
      summarySheet,
      0,
      'K\'OTEMAL - HISTORIAL CONSOLIDADO',
      5,
    );
    row = _writeKeyValue(summarySheet, row, 'Período', periodLabel);
    row = _writeKeyValue(
      summarySheet,
      row,
      'Generado',
      Formatters.dateTime(generatedAt),
    );
    row = _writeKeyValue(
      summarySheet,
      row,
      'Cierres / Órdenes',
      '${closures.length} cierre(s) · ${summary.totalOrders} orden(es)',
    );
    row = _writeKeyValue(
      summarySheet,
      row,
      'Ticket promedio',
      Formatters.currency(
        summary.totalOrders == 0
            ? 0
            : summary.revenue / summary.totalOrders,
      ),
    );
    row++;

    row = _writeSection(summarySheet, row, 'KPIs globales', 5);
    row = _writeFinancialTable(summarySheet, row, summary);
    row++;

    row = _writeSection(summarySheet, row, 'Efectivo vs. Transferencia', 5);
    row = _writePaymentTable(summarySheet, row, summary);
    row++;

    row = _writeSection(summarySheet, row, 'Comparativa por Modalidad', 5);
    row = _writeModalityTable(summarySheet, row, summary);
    row++;

    row = _writeSection(summarySheet, row, 'Top 10 Platillos Más Vendidos', 5);
    _writeTopProducts(summarySheet, row, orders, summary);

    final detail = _createSheet(excel, 'Detalle de Platillos');
    _writeConsolidatedDetail(detail, orders);

    final history = _createSheet(excel, 'Historial de Cierres');
    _writeClosureHistory(history, closures, summary);

    final expensesSheet = _createSheet(excel, 'Gastos');
    _writeExpenses(expensesSheet, expenses, summary.expenses);

    return _encode(excel);
  }

  int _writeFinancialTable(
    Sheet sheet,
    int startRow,
    ExcelClosingSummary summary,
  ) {
    final revenue = summary.revenue;
    return _writeTable(
      sheet,
      startRow,
      ['Concepto', 'Monto Q', '% del Total', 'Gráfica Visual'],
      [
        ['Total Recaudado', revenue, _percent(1), _visualBar(1)],
        [
          'Efectivo',
          summary.cash,
          _percent(_ratio(summary.cash, revenue)),
          _visualBar(_ratio(summary.cash, revenue)),
        ],
        [
          'Transferencia',
          summary.transfer,
          _percent(_ratio(summary.transfer, revenue)),
          _visualBar(_ratio(summary.transfer, revenue)),
        ],
        [
          'Gastos',
          -summary.expenses,
          _percent(_ratio(summary.expenses, revenue)),
          _visualBar(_ratio(summary.expenses, revenue)),
        ],
        [
          'Balance Neto',
          summary.netRevenue,
          _percent(_ratio(summary.netRevenue, revenue)),
          _visualBar(_ratio(summary.netRevenue, revenue)),
        ],
      ],
      currencyColumns: const {1},
      barColumns: const {3},
      greenBarColumns: const {3},
      rightAlignedColumns: const {1, 2},
      rowTones: {
        0: _RowTone.income,
        1: _RowTone.income,
        2: _RowTone.income,
        3: _RowTone.expense,
        4: summary.netRevenue >= 0 ? _RowTone.income : _RowTone.expense,
      },
    );
  }

  int _writePaymentTable(
    Sheet sheet,
    int startRow,
    ExcelClosingSummary summary,
  ) {
    return _writeTable(
      sheet,
      startRow,
      ['Método de Pago', 'Monto Q', '% del Total', 'Gráfica Visual'],
      [
        [
          'Efectivo',
          summary.cash,
          _percent(_ratio(summary.cash, summary.revenue)),
          _visualBar(_ratio(summary.cash, summary.revenue)),
        ],
        [
          'Transferencia',
          summary.transfer,
          _percent(_ratio(summary.transfer, summary.revenue)),
          _visualBar(_ratio(summary.transfer, summary.revenue)),
        ],
      ],
      currencyColumns: const {1},
      barColumns: const {3},
      greenBarColumns: const {3},
      rightAlignedColumns: const {1, 2},
    );
  }

  int _writeModalityTable(
    Sheet sheet,
    int startRow,
    ExcelClosingSummary summary,
  ) {
    return _writeTable(
      sheet,
      startRow,
      ['Modalidad', 'Órdenes', 'Monto Q', '% del Total', 'Gráfica Visual'],
      [
        _modalityRow('Local', summary.localCount, summary.localTotal, summary),
        _modalityRow(
          'Para Llevar',
          summary.takeawayCount,
          summary.takeawayTotal,
          summary,
        ),
        _modalityRow(
          'Domicilio',
          summary.deliveryCount,
          summary.deliveryTotal,
          summary,
        ),
      ],
      currencyColumns: const {2},
      barColumns: const {4},
      rightAlignedColumns: const {1, 2, 3},
    );
  }

  List<Object?> _modalityRow(
    String label,
    int count,
    double total,
    ExcelClosingSummary summary,
  ) {
    return [
      label,
      count,
      total,
      _percent(_ratio(total, summary.revenue)),
      _visualBar(_ratio(total, summary.revenue)),
    ];
  }

  void _writeDailyOrders(
    Sheet sheet,
    int startRow,
    List<Map<String, dynamic>> orders,
    ExcelClosingSummary summary,
  ) {
    final rows = <List<Object?>>[];
    var quantityTotal = 0;
    var subtotalTotal = 0.0;

    for (final order in orders) {
      final rawItems = order['order_items'];
      final items = rawItems is List ? rawItems : const [];
      final orderTotal = _double(order['total']);
      final date = _date(order['paid_at'] ?? order['created_at']);
      final hour = date == null
          ? ''
          : Formatters.dateTime(date).split(' ').last;

      if (items.isEmpty) {
        rows.add([
          '#${order['id']}',
          hour,
          _deliveryLabel(order['delivery_type']),
          _paymentLabel(order['payment_method']),
          0,
          'Sin platillos',
          '',
          0.0,
          orderTotal,
        ]);
        continue;
      }

      for (var i = 0; i < items.length; i++) {
        final raw = items[i];
        final item = raw is Map
            ? Map<String, dynamic>.from(raw)
            : <String, dynamic>{};
        final product = item['products'];
        final productName = product is Map
            ? product['name']?.toString() ?? 'Producto'
            : 'Producto';
        final quantity = _int(item['quantity'], fallback: 1);
        final subtotal = quantity * _double(item['unit_price']);
        final notes = _parseNotes(item['notes']?.toString());
        quantityTotal += quantity;
        subtotalTotal += subtotal;

        rows.add([
          '#${order['id']}',
          i == 0 ? hour : '',
          i == 0 ? _deliveryLabel(order['delivery_type']) : '',
          i == 0 ? _paymentLabel(order['payment_method']) : '',
          quantity,
          productName,
          _notesText(notes),
          subtotal,
          i == 0 ? orderTotal : '',
        ]);
      }
    }

    rows.add([
      'TOTALES',
      '',
      '',
      '',
      quantityTotal,
      '',
      '',
      subtotalTotal,
      summary.revenue,
    ]);

    _writeTable(
      sheet,
      startRow,
      [
        'Orden #',
        'Hora',
        'Modalidad',
        'Pago',
        'Cant.',
        'Platillo',
        'Sin / Extras',
        'Subtotal Q',
        'Total Orden Q',
      ],
      rows,
      currencyColumns: const {7, 8},
      rightAlignedColumns: const {4, 7, 8},
      totalRowIndexes: {rows.length - 1},
      emptyMessage: 'Sin órdenes en este cierre',
    );
  }

  void _writeTopProducts(
    Sheet sheet,
    int startRow,
    List<Map<String, dynamic>> orders,
    ExcelClosingSummary summary,
  ) {
    final products = _productSales(orders).take(10).toList();
    _writeTable(
      sheet,
      startRow,
      ['#', 'Platillo', 'Cant.', 'Venta Q', '% Ventas', 'Gráfica Visual'],
      [
        for (var i = 0; i < products.length; i++)
          [
            i + 1,
            products[i].name,
            products[i].quantity,
            products[i].revenue,
            _percent(_ratio(products[i].revenue, summary.revenue)),
            _visualBar(_ratio(products[i].revenue, summary.revenue)),
          ],
      ],
      currencyColumns: const {3},
      barColumns: const {5},
      rightAlignedColumns: const {0, 2, 3, 4},
      emptyMessage: 'Sin platillos vendidos en este período',
    );
  }

  void _writeConsolidatedDetail(
    Sheet sheet,
    List<Map<String, dynamic>> orders,
  ) {
    _setWidths(sheet, [12, 19, 12, 17, 17, 9, 25, 28, 28, 17, 17]);
    var row = _writeTitle(
      sheet,
      0,
      'DETALLE COMPLETO DE PLATILLOS - K\'OTEMAL',
      10,
    );
    row++;

    final rows = <List<Object?>>[];
    var quantityTotal = 0;
    var subtotalTotal = 0.0;

    for (final order in orders) {
      final rawItems = order['order_items'];
      final items = rawItems is List ? rawItems : const [];
      final date = _dateTimeText(order['paid_at'] ?? order['created_at']);

      if (items.isEmpty) {
        rows.add([
          order['closure_id'],
          date,
          '#${order['id']}',
          _deliveryLabel(order['delivery_type']),
          _paymentLabel(order['payment_method']),
          0,
          'Sin platillos',
          '',
          '',
          0.0,
          0.0,
        ]);
        continue;
      }

      for (var i = 0; i < items.length; i++) {
        final raw = items[i];
        final item = raw is Map
            ? Map<String, dynamic>.from(raw)
            : <String, dynamic>{};
        final product = item['products'];
        final productName = product is Map
            ? product['name']?.toString() ?? 'Producto'
            : 'Producto';
        final quantity = _int(item['quantity'], fallback: 1);
        final unitPrice = _double(item['unit_price']);
        final subtotal = quantity * unitPrice;
        final notes = _parseNotes(item['notes']?.toString());
        quantityTotal += quantity;
        subtotalTotal += subtotal;

        rows.add([
          order['closure_id'],
          i == 0 ? date : '',
          '#${order['id']}',
          i == 0 ? _deliveryLabel(order['delivery_type']) : '',
          i == 0 ? _paymentLabel(order['payment_method']) : '',
          quantity,
          productName,
          notes.sin,
          notes.extras,
          unitPrice,
          subtotal,
        ]);
      }
    }

    rows.add([
      'TOTALES',
      '',
      '',
      '',
      '',
      quantityTotal,
      '',
      '',
      '',
      '',
      subtotalTotal,
    ]);

    _writeTable(
      sheet,
      row,
      [
        'Cierre #',
        'Fecha',
        'Orden #',
        'Modalidad',
        'Pago',
        'Cant.',
        'Platillo',
        'Ingredientes Quitados',
        'Extras',
        'P. Unitario Q',
        'Subtotal Q',
      ],
      rows,
      currencyColumns: const {9, 10},
      rightAlignedColumns: const {5, 9, 10},
      totalRowIndexes: {rows.length - 1},
      emptyMessage: 'Sin platillos en este período',
    );
  }

  void _writeClosureHistory(
    Sheet sheet,
    List<Map<String, dynamic>> closures,
    ExcelClosingSummary summary,
  ) {
    _setWidths(sheet, [12, 16, 12, 17, 19, 16, 18, 42]);
    var row = _writeTitle(sheet, 0, 'HISTORIAL DE CIERRES - K\'OTEMAL', 7);
    row++;

    final rows = <List<Object?>>[
      ...closures.map((closure) {
        final revenue = _double(closure['total_revenue']);
        final expenses = _double(closure['total_expenses']);
        return [
          closure['id'],
          _shortDate(closure['closure_date']),
          _int(closure['total_orders']),
          _double(closure['total_cash']),
          _double(closure['total_transfer']),
          expenses,
          revenue - expenses,
          closure['notes']?.toString() ?? '',
        ];
      }),
      [
        'TOTAL',
        '',
        summary.totalOrders,
        summary.cash,
        summary.transfer,
        summary.expenses,
        summary.netRevenue,
        '${closures.length} cierre(s)',
      ],
    ];

    _writeTable(
      sheet,
      row,
      [
        'Cierre #',
        'Fecha',
        'Órdenes',
        'Efectivo Q',
        'Transferencia Q',
        'Gastos Q',
        'Balance Neto Q',
        'Notas',
      ],
      rows,
      currencyColumns: const {3, 4, 5, 6},
      rightAlignedColumns: const {2, 3, 4, 5, 6},
      totalRowIndexes: {rows.length - 1},
    );
  }

  void _writeExpenses(
    Sheet sheet,
    List<Map<String, dynamic>> expenses,
    double totalExpenses,
  ) {
    _setWidths(sheet, [12, 20, 22, 38, 20, 18]);
    var row = _writeTitle(sheet, 0, 'GASTOS DEL PERÍODO - K\'OTEMAL', 5);
    row++;

    final rows = <List<Object?>>[
      ...expenses.map((expense) => [
            expense['closure_id'],
            _dateTimeText(expense['created_at']),
            expense['category']?.toString() ?? 'Gasto',
            expense['description']?.toString() ?? '',
            _paymentLabel(expense['payment_method']),
            _double(expense['amount']),
          ]),
      ['TOTAL GASTOS', '', '', '', '', totalExpenses],
    ];

    _writeTable(
      sheet,
      row,
      ['Cierre #', 'Fecha', 'Categoría', 'Descripción', 'Método Pago', 'Monto Q'],
      rows,
      currencyColumns: const {5},
      rightAlignedColumns: const {5},
      totalRowIndexes: {rows.length - 1},
    );
  }

  List<_ProductSale> _productSales(List<Map<String, dynamic>> orders) {
    final sales = <String, _ProductSale>{};
    for (final order in orders) {
      final rawItems = order['order_items'];
      if (rawItems is! List) continue;
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final product = raw['products'];
        final name = product is Map
            ? product['name']?.toString() ?? 'Producto'
            : 'Producto';
        final quantity = _int(raw['quantity'], fallback: 1);
        final revenue = quantity * _double(raw['unit_price']);
        final previous = sales[name];
        sales[name] = _ProductSale(
          name,
          (previous?.quantity ?? 0) + quantity,
          (previous?.revenue ?? 0) + revenue,
        );
      }
    }
    final result = sales.values.toList()
      ..sort((a, b) {
        final byQuantity = b.quantity.compareTo(a.quantity);
        return byQuantity != 0 ? byQuantity : b.revenue.compareTo(a.revenue);
      });
    return result;
  }

  Excel _createWorkbook(String firstSheetName) {
    final excel = Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet();
    if (defaultSheet != null && defaultSheet != firstSheetName) {
      excel.rename(defaultSheet, firstSheetName);
    }
    excel.setDefaultSheet(firstSheetName);
    return excel;
  }

  Sheet _createSheet(Excel excel, String name) {
    if (!excel.sheets.containsKey(name)) {
      excel.appendRow(name, [TextCellValue('')]);
    }
    return excel[name];
  }

  int _writeTitle(Sheet sheet, int row, String text, int lastColumn) {
    _writeRow(
      sheet,
      row,
      [text, ...List.filled(lastColumn, '')],
      _style(
        background: _primary,
        foreground: '#FFFFFF',
        bold: true,
        fontSize: 13,
        align: HorizontalAlign.Center,
      ),
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row),
      CellIndex.indexByColumnRow(columnIndex: lastColumn, rowIndex: row),
    );
    sheet.setRowHeight(row, 26);
    return row + 1;
  }

  int _writeSection(Sheet sheet, int row, String text, int lastColumn) {
    _writeRow(
      sheet,
      row,
      [text, ...List.filled(lastColumn, '')],
      _style(
        background: _accent,
        foreground: '#FFFFFF',
        bold: true,
        fontSize: 11,
      ),
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row),
      CellIndex.indexByColumnRow(columnIndex: lastColumn, rowIndex: row),
    );
    return row + 1;
  }

  int _writeKeyValue(Sheet sheet, int row, String key, String value) {
    _writeCell(
      sheet,
      row,
      0,
      TextCellValue(key),
      _style(background: _zebra, bold: true),
    );
    _writeCell(sheet, row, 1, TextCellValue(value), _style());
    return row + 1;
  }

  int _writeTable(
    Sheet sheet,
    int startRow,
    List<String> headers,
    List<List<Object?>> rows, {
    Set<int> currencyColumns = const {},
    Set<int> barColumns = const {},
    Set<int> greenBarColumns = const {},
    Set<int> rightAlignedColumns = const {},
    Set<int> totalRowIndexes = const {},
    Map<int, _RowTone> rowTones = const {},
    String emptyMessage = 'Sin datos',
  }) {
    for (var column = 0; column < headers.length; column++) {
      _writeCell(
        sheet,
        startRow,
        column,
        TextCellValue(headers[column]),
        _style(
          background: _accent,
          foreground: '#FFFFFF',
          bold: true,
          fontSize: 11,
          align: HorizontalAlign.Center,
        ),
      );
    }

    if (rows.isEmpty) {
      _writeRow(
        sheet,
        startRow + 1,
        [emptyMessage, ...List.filled(headers.length - 1, '')],
        _style(background: _zebra, italic: true),
      );
      return startRow + 2;
    }

    var row = startRow + 1;
    for (var index = 0; index < rows.length; index++) {
      final isTotal = totalRowIndexes.contains(index);
      final tone = rowTones[index];
      final background = isTotal
          ? _totalBackground
          : tone == _RowTone.income
              ? _incomeBackground
              : tone == _RowTone.expense
                  ? _expenseBackground
                  : index.isEven
                      ? '#FFFFFF'
                      : _zebra;

      for (var column = 0; column < headers.length; column++) {
        final isBar = barColumns.contains(column);
        final foreground = isBar
            ? greenBarColumns.contains(column)
                ? '#2E7D32'
                : _accent
            : tone == _RowTone.income
                ? '#1B5E20'
                : tone == _RowTone.expense
                    ? '#B3261E'
                    : _primary;
        final value = column < rows[index].length ? rows[index][column] : '';
        _writeCell(
          sheet,
          row,
          column,
          _cellValue(value),
          _style(
            background: background,
            foreground: foreground,
            bold: isTotal || isBar,
            currency: currencyColumns.contains(column),
            align: rightAlignedColumns.contains(column) ||
                    currencyColumns.contains(column)
                ? HorizontalAlign.Right
                : HorizontalAlign.Left,
          ),
        );
      }
      row++;
    }
    return row;
  }

  void _writeRow(
    Sheet sheet,
    int row,
    List<Object?> values,
    CellStyle style,
  ) {
    for (var column = 0; column < values.length; column++) {
      _writeCell(sheet, row, column, _cellValue(values[column]), style);
    }
  }

  void _writeCell(
    Sheet sheet,
    int row,
    int column,
    CellValue value,
    CellStyle style,
  ) {
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row),
      value,
      cellStyle: style,
    );
  }

  CellStyle _style({
    String background = '#FFFFFF',
    String foreground = _primary,
    bool bold = false,
    bool italic = false,
    bool currency = false,
    int fontSize = 11,
    HorizontalAlign align = HorizontalAlign.Left,
  }) {
    final border = Border(
      borderStyle: BorderStyle.Thin,
      borderColorHex: ExcelColor.fromHexString(_border),
    );
    return CellStyle(
      backgroundColorHex: ExcelColor.fromHexString(background),
      fontColorHex: ExcelColor.fromHexString(foreground),
      fontSize: fontSize,
      fontFamily: 'Calibri',
      bold: bold,
      italic: italic,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: border,
      rightBorder: border,
      topBorder: border,
      bottomBorder: border,
      numberFormat: currency ? _currencyFormat : NumFormat.standard_0,
    );
  }

  CellValue _cellValue(Object? value) {
    if (value is CellValue) return value;
    if (value is int) return IntCellValue(value);
    if (value is double) return DoubleCellValue(value);
    if (value is num) return DoubleCellValue(value.toDouble());
    return TextCellValue(value?.toString() ?? '');
  }

  void _setWidths(Sheet sheet, List<double> widths) {
    for (var i = 0; i < widths.length; i++) {
      sheet.setColumnWidth(i, widths[i]);
    }
  }

  String _visualBar(double ratio) {
    final normalized = ratio.isFinite ? ratio.clamp(0.0, 1.0) : 0.0;
    final blocks = (normalized * 20).round();
    return '█' * (normalized > 0 && blocks == 0 ? 1 : blocks);
  }

  double _ratio(num value, num total) => total == 0 ? 0 : value / total;

  String _percent(double ratio) => '${(ratio * 100).toStringAsFixed(1)}%';

  double _double(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  int _int(Object? value, {int fallback = 0}) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  DateTime? _date(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  String _dateTimeText(Object? value) {
    final date = _date(value);
    return date == null ? '' : Formatters.dateTime(date);
  }

  String _shortDate(Object? value) {
    final date = _date(value);
    return date == null ? '' : Formatters.dateTime(date).split(' ').first;
  }

  String _paymentLabel(Object? method) {
    switch (method?.toString()) {
      case 'efectivo':
        return 'Efectivo';
      case 'transferencia':
        return 'Transferencia';
      default:
        return method?.toString() ?? 'Sin método';
    }
  }

  String _deliveryLabel(Object? type) {
    switch (type?.toString()) {
      case 'local':
        return 'Local';
      case 'para_llevar':
        return 'Para Llevar';
      case 'domicilio':
        return 'Domicilio';
      default:
        return 'Sin modalidad';
    }
  }

  ({String sin, String extras}) _parseNotes(String? notes) {
    final text = notes?.trim() ?? '';
    if (text.isEmpty) return (sin: '', extras: '');

    final upper = text.toUpperCase();
    const sinPrefix = 'SIN:';
    const extraPrefix = 'CON EXTRA:';
    final sinIndex = upper.indexOf(sinPrefix);
    final extraIndex = upper.indexOf(extraPrefix);

    if (sinIndex != -1 && extraIndex != -1) {
      return (
        sin: text
            .substring(sinIndex + sinPrefix.length, extraIndex)
            .trim()
            .replaceAll(RegExp(r'^[|]\s*'), ''),
        extras: text.substring(extraIndex + extraPrefix.length).trim(),
      );
    }
    if (sinIndex != -1) {
      return (
        sin: text.substring(sinIndex + sinPrefix.length).trim(),
        extras: '',
      );
    }
    if (extraIndex != -1) {
      return (
        sin: '',
        extras: text.substring(extraIndex + extraPrefix.length).trim(),
      );
    }
    return (sin: '', extras: text);
  }

  String _notesText(({String sin, String extras}) notes) {
    return [
      if (notes.sin.isNotEmpty) 'Sin: ${notes.sin}',
      if (notes.extras.isNotEmpty) 'Extras: ${notes.extras}',
    ].join(' | ');
  }

  Uint8List _encode(Excel excel) {
    final bytes = excel.encode();
    if (bytes == null) {
      throw StateError('No se pudo codificar el archivo Excel.');
    }
    return Uint8List.fromList(bytes);
  }
}

enum _RowTone { income, expense }

class _ProductSale {
  const _ProductSale(this.name, this.quantity, this.revenue);

  final String name;
  final int quantity;
  final double revenue;
}
