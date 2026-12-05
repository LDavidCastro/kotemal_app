import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotemal_app/core/services/excel_report_service.dart';
import 'package:kotemal_app/core/utils/share_excel_file.dart';

void main() {
  final orders = <Map<String, dynamic>>[
    {
      'id': 1,
      'closure_id': 10,
      'customer_phone': '55550001',
      'total': 45.0,
      'payment_method': 'efectivo',
      'delivery_type': 'local',
      'paid_at': '2026-12-04T12:00:00',
      'order_items': [
        {
          'quantity': 2,
          'unit_price': 20.0,
          'notes': 'SIN: cebolla | CON EXTRA: queso',
          'products': {'name': 'Pepián'},
        },
        {
          'quantity': 1,
          'unit_price': 5.0,
          'notes': '',
          'products': {'name': 'Agua'},
        },
      ],
    },
    {
      'id': 2,
      'closure_id': 10,
      'customer_phone': '55550002',
      'total': 30.0,
      'payment_method': 'transferencia',
      'delivery_type': 'domicilio',
      'paid_at': '2026-12-04T13:00:00',
      'order_items': [
        {
          'quantity': 1,
          'unit_price': 30.0,
          'notes': '',
          'products': {'name': 'Combo'},
        },
      ],
    },
  ];

  const summary = ExcelClosingSummary(
    totalOrders: 2,
    cash: 45,
    transfer: 30,
    localCount: 1,
    localTotal: 45,
    takeawayCount: 0,
    takeawayTotal: 0,
    deliveryCount: 1,
    deliveryTotal: 30,
    expenses: 5,
  );

  final closures = <Map<String, dynamic>>[
    {
      'id': 10,
      'closure_date': '2026-12-04',
      'total_orders': 2,
      'total_cash': 45.0,
      'total_transfer': 30.0,
      'total_revenue': 75.0,
      'total_expenses': 5.0,
      'notes': 'Cierre de prueba',
    },
  ];

  final expenses = <Map<String, dynamic>>[
    {
      'closure_id': 10,
      'created_at': '2026-12-04T13:30:00',
      'category': 'Compras',
      'description': 'Ingredientes',
      'payment_method': 'efectivo',
      'amount': 5.0,
    },
  ];

  test('genera el cierre individual en una hoja visual', () {
    final bytes = ExcelReportService().generateDailyClosingXlsx(
      orders: orders,
      cutoff: DateTime(2026, 12, 4, 14),
      closureId: 10,
      summary: summary,
    );

    final workbook = Excel.decodeBytes(bytes);
    expect(workbook.sheets.keys, ['Cierre del Día']);

    final text = workbook['Cierre del Día']
        .rows
        .expand((row) => row)
        .map((cell) => cell?.value?.toString() ?? '')
        .join('\n');
    expect(text, contains('Gráfica Visual'));
    expect(text, contains('█'));
    expect(text, contains('Sin: cebolla'));
    expect(text, contains('Extras: queso'));
  });

  test('genera el historial consolidado con cuatro pestañas', () {
    final bytes = ExcelReportService().generateConsolidatedXlsx(
      orders: orders,
      closures: closures,
      expenses: expenses,
      generatedAt: DateTime(2026, 12, 4, 14),
      periodLabel: 'Todo el historial',
      summary: summary,
    );

    final workbook = Excel.decodeBytes(bytes);
    expect(
      workbook.sheets.keys,
      containsAll([
        'Resumen y Gráficas',
        'Detalle de Platillos',
        'Historial de Cierres',
        'Gastos',
      ]),
    );
    expect(workbook.sheets.length, 4);
  });

  test('garantiza el nombre completo del archivo xlsx', () {
    expect(
      normalizeExcelFileName('cierre_kotemal_20261204'),
      'cierre_kotemal_20261204.xlsx',
    );
    expect(
      normalizeExcelFileName('cierre_kotemal_20261204.xlsx'),
      'cierre_kotemal_20261204.xlsx',
    );
  });
}
