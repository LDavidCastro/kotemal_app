import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/excel_report_service.dart';
import '../../../core/services/store_hours_service.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/share_excel_file.dart';
import '../../../core/utils/share_pdf_file.dart';

const _ordersWithItemsSelect =
    'id, total, payment_method, paid_at, delivery_type, customer_phone, '
    'order_items(quantity, unit_price, notes, products(name))';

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
      return 'En local';
    case 'para_llevar':
      return 'Para llevar';
    case 'domicilio':
      return 'Domicilio';
    default:
      return 'Sin modalidad';
  }
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}

DateTime _closureCutoff(Map<String, dynamic> closure) {
  return _parseDate(
        closure['closed_at'] ??
            closure['created_at'] ??
            closure['closure_date'],
      ) ??
      DateTime.now();
}

String _fileDate(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}$month$day';
}

String _shortDate(DateTime value) =>
    Formatters.dateTime(value).split(' ').first;

const _rangeOptions = [
  'Últimos 7 días',
  'Últimos 30 días',
  'Este Mes',
  'Todo el historial',
];

DateTimeRange? _dateRangeForOption(String range) {
  final now = DateTime.now();
  switch (range) {
    case 'Últimos 7 días':
      return DateTimeRange(
        start: DateTime(now.year, now.month, now.day - 6),
        end: DateTime(now.year, now.month, now.day, 23, 59, 59),
      );
    case 'Últimos 30 días':
      return DateTimeRange(
        start: DateTime(now.year, now.month, now.day - 29),
        end: DateTime(now.year, now.month, now.day, 23, 59, 59),
      );
    case 'Este Mes':
      return DateTimeRange(
        start: DateTime(now.year, now.month, 1),
        end: DateTime(now.year, now.month, now.day, 23, 59, 59),
      );
    case 'Todo el historial':
      return null;
  }
  return null;
}

bool _closureInRange(Map<String, dynamic> closure, DateTimeRange? range) {
  if (range == null) return true;

  final date = _parseDate(closure['closure_date']);
  if (date == null) return false;

  final day = DateTime(date.year, date.month, date.day);
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final end = DateTime(range.end.year, range.end.month, range.end.day);
  return !day.isBefore(start) && !day.isAfter(end);
}

String _closureDateRangeLabel(List<Map<String, dynamic>> closures) {
  DateTime? oldest;
  DateTime? newest;
  for (final closure in closures) {
    final date = _parseDate(closure['closure_date']);
    if (date == null) continue;
    if (oldest == null || date.isBefore(oldest)) oldest = date;
    if (newest == null || date.isAfter(newest)) newest = date;
  }
  return oldest != null && newest != null
      ? '${_shortDate(oldest)} al ${_shortDate(newest)}'
      : 'Sin fechas registradas';
}

Future<List<Map<String, dynamic>>> _fetchOrdersWithItems(
  List<Object?> orderIds,
) async {
  if (orderIds.isEmpty) return [];

  final data = await Supabase.instance.client
      .from('orders')
      .select(_ordersWithItemsSelect)
      .inFilter('id', orderIds)
      .order('paid_at', ascending: true);

  return (data as List).cast<Map<String, dynamic>>();
}

String _orderDishes(Map<String, dynamic> order) {
  final items = order['order_items'];
  if (items is! List || items.isEmpty) return 'Sin platillos';

  final dishes = <String>[];
  for (final raw in items) {
    final item = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
    final product = item['products'];
    final productName = product is Map
        ? (product['name']?.toString() ?? 'Producto')
        : 'Producto';
    final notes = item['notes']?.toString().trim() ?? '';

    dishes.add('${quantity}x $productName${notes.isEmpty ? '' : ' ($notes)'}');
  }

  return dishes.join(' | ');
}

({String sin, String extras}) _parseItemNotesForCsv(String? notes) {
  final text = notes?.trim() ?? '';
  if (text.isEmpty) return (sin: '', extras: '');

  final upper = text.toUpperCase();
  const sinPrefix = 'SIN:';
  const extraPrefix = 'CON EXTRA:';

  final sinIndex = upper.indexOf(sinPrefix);
  final extraIndex = upper.indexOf(extraPrefix);

  if (sinIndex != -1 && extraIndex != -1) {
    final sinValue = text
        .substring(sinIndex + sinPrefix.length, extraIndex)
        .trim()
        .replaceAll(RegExp(r'^[|]\s*'), '');
    final extraValue = text.substring(extraIndex + extraPrefix.length).trim();
    return (sin: sinValue, extras: extraValue);
  }

  if (sinIndex != -1) {
    final sinValue = text.substring(sinIndex + sinPrefix.length).trim();
    return (sin: sinValue, extras: '');
  }

  if (extraIndex != -1) {
    final extraValue = text.substring(extraIndex + extraPrefix.length).trim();
    return (sin: '', extras: extraValue);
  }

  return (sin: '', extras: text);
}

String _buildDailyWhatsAppReport({
  required DateTime date,
  required List<Map<String, dynamic>> orders,
  required List<Map<String, dynamic>> expenses,
}) {
  final completedOrders = orders
      .where(
        (order) => order['status']?.toString().toLowerCase() != 'cancelado',
      )
      .toList();
  final cancelledCount = orders.length - completedOrders.length;
  final stats = _ReportStats.fromOrders(completedOrders);
  final expensesTotal = expenses.fold<double>(
    0,
    (total, expense) => total + ((expense['amount'] as num?)?.toDouble() ?? 0),
  );
  final topProducts = _pdfTopProducts(completedOrders).take(3).toList();

  final buffer = StringBuffer()
    ..writeln('📊 *REPORTE DIARIO - K\'OTEMAL*')
    ..writeln('📅 Fecha: ${_shortDate(date)}')
    ..writeln()
    ..writeln('💰 *RESUMEN FINANCIERO*')
    ..writeln('Ventas Totales: ${Formatters.currency(stats.revenue)}')
    ..writeln('💵 Efectivo: ${Formatters.currency(stats.cash)}')
    ..writeln('🏦 Transferencia: ${Formatters.currency(stats.transfer)}')
    ..writeln('📉 Gastos del día: ${Formatters.currency(expensesTotal)}');

  for (final expense in expenses) {
    final category = expense['category']?.toString().trim() ?? '';
    final description = expense['description']?.toString().trim() ?? '';
    final concept = category.isEmpty
        ? (description.isEmpty ? 'Gasto' : description)
        : description.isEmpty
        ? category
        : '$category - $description';
    final amount = (expense['amount'] as num?)?.toDouble() ?? 0;
    buffer.writeln('  • $concept: ${Formatters.currency(amount)}');
  }

  buffer
    ..writeln(
      '✅ *Ganancia Neta en Caja: '
      '${Formatters.currency(stats.revenue - expensesTotal)}*',
    )
    ..writeln()
    ..writeln('🧾 *PEDIDOS DEL DÍA*')
    ..writeln('Total completados: ${stats.totalOrders}')
    ..writeln(
      '🍽️ En Local: ${stats.localCount} | '
      '🛍️ Para Llevar: ${stats.takeawayCount} | '
      '🛵 A Domicilio: ${stats.deliveryCount}',
    )
    ..writeln('❌ Cancelados: $cancelledCount')
    ..writeln()
    ..writeln('🏆 *TOP 3 PLATILLOS MÁS VENDIDOS DEL DÍA*');

  if (topProducts.isEmpty) {
    buffer.writeln('Sin platillos vendidos.');
  } else {
    for (var index = 0; index < topProducts.length; index++) {
      final product = topProducts[index];
      buffer.writeln('${index + 1}. ${product.name} (${product.quantity} uds)');
    }
  }

  return buffer.toString().trimRight();
}

Future<String> _fetchDailyWhatsAppReport(DateTime date) async {
  final day = DateTime(date.year, date.month, date.day);
  final nextDay = day.add(const Duration(days: 1));
  final startIso = day.toUtc().toIso8601String();
  final endIso = nextDay.toUtc().toIso8601String();
  final supabase = Supabase.instance.client;

  final results = await Future.wait([
    supabase
        .from('orders')
        .select(
          'id, total, status, payment_method, delivery_type, created_at, '
          'order_items(quantity, unit_price, products(name))',
        )
        .gte('created_at', startIso)
        .lt('created_at', endIso)
        .order('created_at', ascending: true),
    supabase
        .from('expenses')
        .select('amount, category, description, created_at')
        .gte('created_at', startIso)
        .lt('created_at', endIso)
        .order('created_at', ascending: true),
  ]);

  return _buildDailyWhatsAppReport(
    date: day,
    orders: (results[0] as List).cast<Map<String, dynamic>>(),
    expenses: (results[1] as List).cast<Map<String, dynamic>>(),
  );
}

Future<void> _launchWhatsAppReport(String report, String phone) async {
  final normalizedPhone = StoreHoursService.normalizeWhatsAppPhone(phone);
  if (normalizedPhone == null) {
    throw Exception('El número de WhatsApp no es válido.');
  }

  final uri = Uri.parse(
    'https://wa.me/$normalizedPhone?text=${Uri.encodeComponent(report)}',
  );
  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!launched) {
    throw Exception('No se pudo abrir WhatsApp.');
  }
}

Future<void> _shareDailyWhatsAppReport(String report) {
  return SharePlus.instance.share(
    ShareParams(text: report, subject: 'Reporte Diario - K\'OTEMAL'),
  );
}

enum _DailyReportAction { phone1, phone2, share }

Future<void> _showDailyWhatsAppOptions({
  required BuildContext context,
  required DateTime date,
  required StoreHoursSettings settings,
}) async {
  final phone1 = StoreHoursService.normalizeWhatsAppPhone(
    settings.reportPhone1,
  );
  final phone2 = StoreHoursService.normalizeWhatsAppPhone(
    settings.reportPhone2,
  );
  final action = await showModalBottomSheet<_DailyReportAction>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Reporte Diario WhatsApp',
              style: Theme.of(
                sheetContext,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              _shortDate(date),
              style: const TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 20),
            if (phone1 == null && phone2 == null)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Colors.black54),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Pide al administrador configurar los números de '
                        'reporte en el Panel de Control.',
                      ),
                    ),
                  ],
                ),
              ),
            if (phone1 != null) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                onPressed: () =>
                    Navigator.pop(sheetContext, _DailyReportAction.phone1),
                icon: const Icon(Icons.chat),
                label: const Text('Enviar a Número 1'),
              ),
              const SizedBox(height: 10),
            ],
            if (phone2 != null) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                onPressed: () =>
                    Navigator.pop(sheetContext, _DailyReportAction.phone2),
                icon: const Icon(Icons.chat),
                label: const Text('Enviar a Número 2'),
              ),
              const SizedBox(height: 10),
            ],
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              onPressed: () =>
                  Navigator.pop(sheetContext, _DailyReportAction.share),
              icon: const Icon(Icons.share),
              label: const Text('Compartir WhatsApp'),
            ),
          ],
        ),
      ),
    ),
  );

  if (action == null || !context.mounted) return;
  final report = await _fetchDailyWhatsAppReport(date);
  if (!context.mounted) return;
  switch (action) {
    case _DailyReportAction.phone1:
      if (phone1 != null) await _launchWhatsAppReport(report, phone1);
    case _DailyReportAction.phone2:
      if (phone2 != null) await _launchWhatsAppReport(report, phone2);
    case _DailyReportAction.share:
      await _shareDailyWhatsAppReport(report);
  }
}

ExcelClosingSummary _excelSummary(_ReportStats stats, double expenses) {
  return ExcelClosingSummary(
    totalOrders: stats.totalOrders,
    cash: stats.cash,
    transfer: stats.transfer,
    localCount: stats.localCount,
    localTotal: stats.localTotal,
    takeawayCount: stats.takeawayCount,
    takeawayTotal: stats.takeawayTotal,
    deliveryCount: stats.deliveryCount,
    deliveryTotal: stats.deliveryTotal,
    expenses: expenses,
  );
}

Future<void> _exportExcelCsv({
  required List<Map<String, dynamic>> orders,
  required DateTime cutoff,
  Object? closureId,
  _ReportStats? stats,
  double expenses = 0,
  List<Map<String, dynamic>> expensesList = const [],
}) async {
  final report = stats ?? _ReportStats.fromOrders(orders);
  final bytes = ExcelReportService().generateDailyClosingXlsx(
    orders: orders,
    cutoff: cutoff,
    closureId: closureId,
    summary: _excelSummary(report, expenses),
  );
  final fileName = 'cierre_kotemal_${_fileDate(cutoff)}.xlsx';
  final file = await createShareExcelFile(bytes: bytes, fileName: fileName);

  await SharePlus.instance.share(
    ShareParams(
      files: [file],
      fileNameOverrides: [file.name],
      subject: 'Cierre de caja K\'OTEMAL',
      title: 'Detalle del cierre de caja en Excel',
      text: 'Detalle del cierre de caja K\'OTEMAL en formato Excel.',
    ),
  );
}

Future<void> _exportCompletePdfReport({
  required List<Map<String, dynamic>> orders,
  required DateTime cutoff,
  _ReportStats? stats,
  double expenses = 0,
  List<Map<String, dynamic>> expensesList = const [],
  Object? closureId,
  String? title,
  String? periodLabel,
  String? notes,
  List<Map<String, dynamic>> closures = const [],
}) async {
  final report = stats ?? _ReportStats.fromOrders(orders);
  final reportTitle =
      title ??
      (closureId != null
          ? 'Cierre #$closureId - ${_shortDate(cutoff)}'
          : 'Cierre de Caja Activo');
  final bytes = await _buildCompletePdfReport(
    orders: orders,
    generatedAt: cutoff,
    title: reportTitle,
    periodLabel: periodLabel,
    notes: notes,
    stats: report,
    expenses: expenses,
    expensesList: expensesList,
    closures: closures,
  );
  final fileName = 'reporte_kotemal_${_fileDate(cutoff)}.pdf';
  final file = await createSharePdfFile(bytes: bytes, fileName: fileName);

  await SharePlus.instance.share(
    ShareParams(
      files: [file],
      fileNameOverrides: [file.name],
      subject: 'Reporte completo K\'OTEMAL',
      title: 'Reporte PDF completo K\'OTEMAL',
      text:
          '📄 $reportTitle — K\'OTEMAL\n'
          'Total recaudado: ${Formatters.currency(report.revenue)}\n'
          'Gastos: ${Formatters.currency(expenses)}\n'
          'Balance neto: ${Formatters.currency(report.revenue - expenses)}',
    ),
  );
}

Future<Uint8List> _buildCompletePdfReport({
  required List<Map<String, dynamic>> orders,
  required DateTime generatedAt,
  required String title,
  required _ReportStats stats,
  required double expenses,
  required List<Map<String, dynamic>> expensesList,
  required List<Map<String, dynamic>> closures,
  String? periodLabel,
  String? notes,
}) async {
  final document = pw.Document();
  final revenue = stats.revenue;
  final topProducts = _pdfTopProducts(orders);
  final includeClosureId = closures.isNotEmpty;
  final orderRows = _pdfOrderRows(orders, includeClosureId: includeClosureId);
  final trimmedNotes = notes?.trim() ?? '';

  document.addPage(
    pw.MultiPage(
      pageTheme: const pw.PageTheme(
        pageFormat: PdfPageFormat.letter,
        margin: pw.EdgeInsets.all(24),
      ),
      maxPages: 1000,
      footer: (context) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'K\'OTEMAL · Reporte de cierre de caja',
            style: pw.TextStyle(
              fontSize: 7,
              color: PdfColor.fromHex('#616161'),
            ),
          ),
          pw.Text(
            'Página ${context.pageNumber} de ${context.pagesCount}',
            style: pw.TextStyle(
              fontSize: 7,
              color: PdfColor.fromHex('#616161'),
            ),
          ),
        ],
      ),
      build: (context) => [
        _pdfReportHeader(
          title: title,
          generatedAt: generatedAt,
          periodLabel: periodLabel,
        ),
        pw.SizedBox(height: 14),
        _pdfKpiRow(stats: stats, expenses: expenses),
        pw.SizedBox(height: 16),
        _pdfChartTitle('Métodos de Pago'),
        _pdfBarRow(
          label: 'Efectivo',
          valueText: Formatters.currency(stats.cash),
          secondaryText: _pdfPercent(stats.cash, revenue),
          ratio: _pdfRatio(stats.cash, revenue),
          color: PdfColor.fromHex('#2E7D32'),
        ),
        _pdfBarRow(
          label: 'Transferencia',
          valueText: Formatters.currency(stats.transfer),
          secondaryText: _pdfPercent(stats.transfer, revenue),
          ratio: _pdfRatio(stats.transfer, revenue),
          color: PdfColor.fromHex('#1565C0'),
        ),
        pw.SizedBox(height: 14),
        _pdfChartTitle('Modalidad de Consumo'),
        _pdfBarRow(
          label: 'En Local',
          valueText: Formatters.currency(stats.localTotal),
          secondaryText: '${stats.localCount} órd.',
          ratio: _pdfRatio(stats.localTotal, revenue),
          color: PdfColor.fromHex('#EF6C00'),
        ),
        _pdfBarRow(
          label: 'Para Llevar',
          valueText: Formatters.currency(stats.takeawayTotal),
          secondaryText: '${stats.takeawayCount} órd.',
          ratio: _pdfRatio(stats.takeawayTotal, revenue),
          color: PdfColor.fromHex('#00838F'),
        ),
        _pdfBarRow(
          label: 'Domicilio',
          valueText: Formatters.currency(stats.deliveryTotal),
          secondaryText: '${stats.deliveryCount} órd.',
          ratio: _pdfRatio(stats.deliveryTotal, revenue),
          color: PdfColor.fromHex('#6A3AB2'),
        ),
        pw.SizedBox(height: 14),
        _pdfChartTitle('Top 5 Platillos Más Vendidos del Corte'),
        if (topProducts.isEmpty)
          _pdfEmptyText('No hay platillos vendidos en este corte.')
        else
          ...topProducts.map((product) {
            final maxQuantity = topProducts.first.quantity;
            return _pdfBarRow(
              label: product.name,
              valueText: Formatters.currency(product.revenue),
              secondaryText: '${product.quantity} uds.',
              ratio: _pdfRatio(product.quantity, maxQuantity),
              color: PdfColor.fromHex('#C25229'),
              labelWidth: 118,
              barWidth: 180,
            );
          }),
        if (trimmedNotes.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#FAF6F1'),
              border: pw.Border.all(color: PdfColor.fromHex('#E0D6CC')),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Text(
              'Notas del turno / arqueo de caja:\n$trimmedNotes',
              style: pw.TextStyle(
                fontSize: 9,
                color: PdfColor.fromHex('#4B2618'),
              ),
            ),
          ),
        ],
        pw.NewPage(),
        _pdfTableSectionTitle('Desglose Completo de Órdenes y Platillos'),
        pw.SizedBox(height: 8),
        if (orderRows.isEmpty)
          _pdfEmptyText('No hay órdenes registradas en este reporte.')
        else
          _pdfStyledTable(
            headers: [
              if (includeClosureId) 'Cierre #',
              'Orden #',
              'Fecha/Hora',
              'Modalidad',
              'Pago',
              'Cant.',
              'Platillo',
              'Sin / Extras',
              'P. Unit',
              'Subtotal',
              'Total Orden',
            ],
            rows: orderRows,
            columnWidths: _pdfOrderColumnWidths(includeClosureId),
            rightAlignedColumns: {
              4 + (includeClosureId ? 1 : 0),
              7 + (includeClosureId ? 1 : 0),
              8 + (includeClosureId ? 1 : 0),
              9 + (includeClosureId ? 1 : 0),
            },
          ),
        if (expensesList.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _pdfTableSectionTitle('Registro Detallado de Gastos'),
          pw.SizedBox(height: 8),
          _pdfStyledTable(
            headers: const [
              'Fecha/Hora',
              'Concepto / Descripción',
              'Categoría',
              'Monto (Q)',
            ],
            rows: [
              ...expensesList.map((expense) {
                final description =
                    expense['description']?.toString().trim() ?? '';
                return [
                  _pdfDateTime(_parseDate(expense['created_at'])),
                  description.isEmpty ? 'Sin descripción' : description,
                  expense['category']?.toString() ?? 'Gasto',
                  Formatters.currency(
                    (expense['amount'] as num?)?.toDouble() ?? 0,
                  ),
                ];
              }),
              ['', 'TOTAL GASTOS', '', Formatters.currency(expenses)],
            ],
            columnWidths: const {
              0: pw.FixedColumnWidth(82),
              1: pw.FlexColumnWidth(2),
              2: pw.FlexColumnWidth(1),
              3: pw.FixedColumnWidth(70),
            },
            rightAlignedColumns: const {3},
            highlightLastRow: true,
          ),
        ],
        if (closures.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _pdfTableSectionTitle('Resumen por Cada Cierre'),
          pw.SizedBox(height: 8),
          _pdfStyledTable(
            headers: const [
              'Cierre #',
              'Fecha',
              'Órdenes',
              'Efectivo',
              'Transferencia',
              'Gastos',
              'Balance Neto',
              'Notas',
            ],
            rows: _pdfClosureRows(closures),
            columnWidths: const {
              0: pw.FixedColumnWidth(40),
              1: pw.FixedColumnWidth(54),
              2: pw.FixedColumnWidth(36),
              3: pw.FixedColumnWidth(48),
              4: pw.FixedColumnWidth(55),
              5: pw.FixedColumnWidth(46),
              6: pw.FixedColumnWidth(54),
              7: pw.FlexColumnWidth(1),
            },
            rightAlignedColumns: const {2, 3, 4, 5, 6},
            highlightLastRow: true,
          ),
        ],
      ],
    ),
  );

  return document.save();
}

class CashClosingScreen extends StatefulWidget {
  const CashClosingScreen({super.key});

  @override
  State<CashClosingScreen> createState() => _CashClosingScreenState();
}

class _CashClosingScreenState extends State<CashClosingScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  bool _closing = false;
  String? _error;
  List<Map<String, dynamic>> _paidOrders = [];
  List<Map<String, dynamic>> _openExpenses = [];
  double _cashTotal = 0;
  double _transferTotal = 0;
  double _revenueTotal = 0;
  double _expensesTotal = 0;
  double _expensesCash = 0;
  double _expensesTransfer = 0;
  StoreHoursSettings _reportSettings = const StoreHoursSettings();

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  String get _dateOnly {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final dayOfMonth = now.day.toString().padLeft(2, '0');
    return '${now.year}-$month-$dayOfMonth';
  }

  Future<void> _loadSummary() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final data = await _supabase
          .from('orders')
          .select('id, total, payment_method, paid_at, delivery_type')
          .eq('payment_status', 'pagado')
          .isFilter('closure_id', null)
          .order('paid_at', ascending: false);

      final orders = (data as List).cast<Map<String, dynamic>>();

      var cash = 0.0;
      var transfer = 0.0;
      for (final order in orders) {
        final total = (order['total'] ?? 0).toDouble();
        final method = order['payment_method'];
        if (method == 'efectivo') {
          cash += total;
        } else if (method == 'transferencia') {
          transfer += total;
        }
      }

      final expensesData = await _supabase
          .from('expenses')
          .select(
            'id, amount, payment_method, category, description, '
            'created_at, registered_by_name',
          )
          .isFilter('closure_id', null)
          .order('created_at', ascending: false);

      final expenses = (expensesData as List).cast<Map<String, dynamic>>();
      var expTotal = 0.0;
      var expCash = 0.0;
      var expTransfer = 0.0;
      for (final expense in expenses) {
        final amount = (expense['amount'] ?? 0).toDouble();
        final method = expense['payment_method'];
        expTotal += amount;
        if (method == 'efectivo') {
          expCash += amount;
        } else if (method == 'transferencia') {
          expTransfer += amount;
        }
      }

      final reportSettings = await StoreHoursService().getSettings(
        forceRefresh: true,
      );

      if (!mounted) return;
      setState(() {
        _paidOrders = orders;
        _openExpenses = expenses;
        _cashTotal = cash;
        _transferTotal = transfer;
        _revenueTotal = cash + transfer;
        _expensesTotal = expTotal;
        _expensesCash = expCash;
        _expensesTransfer = expTransfer;
        _reportSettings = reportSettings;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppNotifications.translateToSpanish(e);
        _loading = false;
      });
    }
  }

  Future<void> _runReportAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo generar el reporte: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _shareActiveSummary() async {
    await _runReportAction(
      () => _showDailyWhatsAppOptions(
        context: context,
        date: DateTime.now(),
        settings: _reportSettings,
      ),
    );
  }

  Future<void> _exportActiveCsv() async {
    if (_paidOrders.isEmpty) return;

    await _runReportAction(() async {
      final orders = await _fetchOrdersWithItems(
        _paidOrders.map((order) => order['id']).toList(),
      );
      await _exportExcelCsv(
        orders: orders,
        cutoff: DateTime.now(),
        expenses: _expensesTotal,
        expensesList: _openExpenses,
      );
    });
  }

  Future<void> _exportActivePdf() async {
    if (_paidOrders.isEmpty) return;

    await _runReportAction(() async {
      final orders = await _fetchOrdersWithItems(
        _paidOrders.map((order) => order['id']).toList(),
      );
      await _exportCompletePdfReport(
        orders: orders,
        cutoff: DateTime.now(),
        expenses: _expensesTotal,
        expensesList: _openExpenses,
        title: 'Cierre de Caja Activo',
      );
    });
  }

  Future<void> _closeCashRegister() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      AppNotifications.show(
        context,
        'Debes iniciar sesión como administrador.',
        type: AppMessageType.warning,
      );
      return;
    }

    if (_paidOrders.isEmpty) {
      AppNotifications.show(
        context,
        'No hay órdenes abiertas para cerrar.',
        type: AppMessageType.info,
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar Caja'),
        content: Text(
          'Se registrará un cierre con ${_paidOrders.length} orden(es) pagada(s) '
          'por un total de ${Formatters.currency(_revenueTotal)}.\n\n'
          'Efectivo: ${Formatters.currency(_cashTotal)}\n'
          'Transferencia: ${Formatters.currency(_transferTotal)}\n\n'
          'Gastos del turno: ${Formatters.currency(_expensesTotal)}\n'
          'Balance neto: ${Formatters.currency(_revenueTotal - _expensesTotal)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.secondary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar Caja'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    final closedOrders = List<Map<String, dynamic>>.from(_paidOrders);
    final closedOrderIds = closedOrders.map((order) => order['id']).toList();
    final closedRevenue = _revenueTotal;
    final closedExpenses = _expensesTotal;
    final closedExpensesList = List<Map<String, dynamic>>.from(_openExpenses);
    const closureNotes = 'Cierre generado desde la aplicación.';

    setState(() => _closing = true);

    try {
      final inserted = await _supabase
          .from('cash_register_closures')
          .insert({
            'closed_by': user.id,
            'closure_date': _dateOnly,
            'total_orders': closedOrders.length,
            'total_cash': _cashTotal,
            'total_transfer': _transferTotal,
            'total_revenue': _revenueTotal,
            'total_expenses': _expensesTotal,
            'expenses_cash': _expensesCash,
            'expenses_transfer': _expensesTransfer,
            'notes': closureNotes,
          })
          .select('id')
          .single();

      final newClosureId = inserted['id'];

      if (closedOrderIds.isNotEmpty) {
        await _supabase
            .from('orders')
            .update({'closure_id': newClosureId})
            .inFilter('id', closedOrderIds);
      }

      if (_openExpenses.isNotEmpty) {
        final expenseIds = _openExpenses
            .map((expense) => expense['id'])
            .whereType<int>()
            .toList();
        if (expenseIds.isNotEmpty) {
          await _supabase
              .from('expenses')
              .update({'closure_id': newClosureId})
              .inFilter('id', expenseIds);
        }
      }

      if (!mounted) return;
      setState(() => _closing = false);
      await _loadSummary();
      if (!mounted) return;

      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Caja cerrada'),
          content: Text(
            'Se cerró la caja con ${closedOrders.length} orden(es) '
            'por ${Formatters.currency(closedRevenue)}.\n\n'
            'Gastos: ${Formatters.currency(closedExpenses)}\n'
            'Balance neto: ${Formatters.currency(closedRevenue - closedExpenses)}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'history'),
              child: const Text('Ver historial'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(ctx, 'excel'),
              icon: const Icon(Icons.table_view, size: 18),
              label: const Text('Excel'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(ctx, 'pdf'),
              icon: const Icon(Icons.picture_as_pdf, size: 18),
              label: const Text('Reporte PDF'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade600,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, 'whatsapp'),
              icon: const Icon(Icons.chat, size: 18),
              label: const Text('WhatsApp'),
            ),
          ],
        ),
      );

      if (!mounted || action == null) return;

      if (action == 'whatsapp') {
        await _shareActiveSummary();
      } else if (action == 'excel') {
        await _runReportAction(() async {
          final orders = await _fetchOrdersWithItems(closedOrderIds);
          await _exportExcelCsv(
            orders: orders,
            cutoff: DateTime.now(),
            closureId: newClosureId,
            expenses: closedExpenses,
            expensesList: closedExpensesList,
          );
        });
      } else if (action == 'pdf') {
        await _runReportAction(() async {
          final orders = await _fetchOrdersWithItems(closedOrderIds);
          await _exportCompletePdfReport(
            orders: orders,
            cutoff: DateTime.now(),
            closureId: newClosureId,
            notes: closureNotes,
            expenses: closedExpenses,
            expensesList: closedExpensesList,
          );
        });
      } else if (action == 'history') {
        await _openHistory();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _closing = false);
      AppNotifications.show(
        context,
        'Error al cerrar la caja: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _openHistory() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const _ClosureHistoryScreen()));
    if (!mounted) return;
    await _loadSummary();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Cierre de Caja',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: AppColors.secondary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Historial de Cierres',
            onPressed: _openHistory,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
            onPressed: _loading ? null : _loadSummary,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _buildError()
          : _buildContent(),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(
              'Error al cargar el resumen: $_error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadSummary,
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Caja activa',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _SummaryCard(
                title: 'Efectivo',
                amount: _cashTotal,
                icon: Icons.payments,
                color: Colors.green,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _SummaryCard(
                title: 'Transferencia',
                amount: _transferTotal,
                icon: Icons.account_balance,
                color: Colors.blue,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppColors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total de la caja',
                      style: TextStyle(fontSize: 16, color: AppColors.primary),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Órdenes abiertas',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Formatters.currency(_revenueTotal),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.secondary,
                      ),
                    ),
                    Text(
                      '${_paidOrders.length} orden(es)',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildExpensesCard(),
        if (_openExpenses.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildExpensesBreakdown(),
        ],
        const SizedBox(height: 12),
        _buildNetBalanceCard(),
        const SizedBox(height: 20),
        if (_paidOrders.isNotEmpty)
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.secondary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _closing ? null : _closeCashRegister,
              icon: _closing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.lock_clock),
              label: Text(_closing ? 'Cerrando...' : 'Cerrar Caja'),
            ),
          ),
        const SizedBox(height: 8),
        _ClosingReportButtons(
          onWhatsApp: _shareActiveSummary,
          onExcel: _paidOrders.isEmpty ? null : _exportActiveCsv,
          onPdf: _paidOrders.isEmpty ? null : _exportActivePdf,
        ),
        const SizedBox(height: 24),
        const Text(
          'Órdenes en caja activa',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (_paidOrders.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'No hay órdenes pendientes de cierre.',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          ..._paidOrders.asMap().entries.map(
            (entry) => _buildOrderTile(entry.value, entry.key + 1),
          ),
      ],
    );
  }

  Widget _buildExpensesCard() {
    return Card(
      color: Colors.red.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.red.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Gastos del turno', style: TextStyle(fontSize: 16)),
                SizedBox(height: 4),
                Text(
                  'Efectivo / Transferencia',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Formatters.currency(_expensesTotal),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
                Text(
                  '${Formatters.currency(_expensesCash)} / ${Formatters.currency(_expensesTransfer)}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpensesBreakdown() {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.receipt_long, size: 18, color: Colors.red),
                SizedBox(width: 8),
                Text(
                  'Desglose de gastos',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const Divider(height: 20),
            ..._openExpenses.map(_buildExpenseRow),
          ],
        ),
      ),
    );
  }

  Widget _buildExpenseRow(Map<String, dynamic> expense) {
    final amount = (expense['amount'] ?? 0).toDouble();
    final method = expense['payment_method']?.toString() ?? 'efectivo';
    final isCash = method == 'efectivo';
    final registeredBy =
        expense['registered_by_name']?.toString().trim() ?? '—';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expense['category']?.toString() ?? 'Gasto',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  expense['description']?.toString().trim().isNotEmpty == true
                      ? expense['description'].toString()
                      : 'Sin descripción',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 2),
                Text(
                  'Por: $registeredBy',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Formatters.currency(amount),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isCash
                      ? Colors.green.withValues(alpha: 0.12)
                      : Colors.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isCash ? 'Efectivo' : 'Transferencia',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isCash ? Colors.green : Colors.blue,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNetBalanceCard() {
    final netBalance = _revenueTotal - _expensesTotal;
    final netCash = _cashTotal - _expensesCash;

    return Card(
      color: Colors.green.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.green.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Balance neto en caja',
                  style: TextStyle(fontSize: 16),
                ),
                Text(
                  Formatters.currency(netBalance),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: netBalance >= 0 ? Colors.green.shade800 : Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Efectivo neto esperado en gaveta',
                  style: TextStyle(fontSize: 13, color: Colors.black54),
                ),
                Text(
                  Formatters.currency(netCash),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: netCash >= 0 ? Colors.green.shade700 : Colors.red,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderTile(Map<String, dynamic> order, int dailyNumber) {
    final id = order['id'];
    final total = (order['total'] ?? 0).toDouble();
    final method = order['payment_method'];
    final paidAt = _parseDate(order['paid_at']);
    final isCash = method == 'efectivo';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: isCash
              ? Colors.green.shade100
              : Colors.blue.shade100,
          child: Icon(
            isCash ? Icons.payments : Icons.account_balance,
            color: isCash ? Colors.green : Colors.blue,
          ),
        ),
        title: Text('#$dailyNumber · Global #$id'),
        subtitle: Text(
          '${_paymentLabel(method)} · ${_deliveryLabel(order['delivery_type'])}'
          '${paidAt != null ? ' · ${Formatters.dateTime(paidAt)}' : ''}',
        ),
        trailing: Text(
          Formatters.currency(total),
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: Colors.green,
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String title;
  final double amount;
  final IconData icon;
  final Color color;

  const _SummaryCard({
    required this.title,
    required this.amount,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 4),
            Text(
              Formatters.currency(amount),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportStats {
  const _ReportStats({
    required this.totalOrders,
    required this.cash,
    required this.transfer,
    required this.localCount,
    required this.localTotal,
    required this.takeawayCount,
    required this.takeawayTotal,
    required this.deliveryCount,
    required this.deliveryTotal,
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

  double get revenue => cash + transfer;

  factory _ReportStats.fromOrders(List<Map<String, dynamic>> orders) {
    var cash = 0.0;
    var transfer = 0.0;
    var localCount = 0;
    var localTotal = 0.0;
    var takeawayCount = 0;
    var takeawayTotal = 0.0;
    var deliveryCount = 0;
    var deliveryTotal = 0.0;

    for (final order in orders) {
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      final method = order['payment_method']?.toString();
      final deliveryType = order['delivery_type']?.toString();

      if (method == 'efectivo') {
        cash += total;
      } else if (method == 'transferencia') {
        transfer += total;
      }

      if (deliveryType == 'local') {
        localCount++;
        localTotal += total;
      } else if (deliveryType == 'para_llevar') {
        takeawayCount++;
        takeawayTotal += total;
      } else if (deliveryType == 'domicilio') {
        deliveryCount++;
        deliveryTotal += total;
      }
    }

    return _ReportStats(
      totalOrders: orders.length,
      cash: cash,
      transfer: transfer,
      localCount: localCount,
      localTotal: localTotal,
      takeawayCount: takeawayCount,
      takeawayTotal: takeawayTotal,
      deliveryCount: deliveryCount,
      deliveryTotal: deliveryTotal,
    );
  }

  factory _ReportStats.fromClosure(Map<String, dynamic> closure) {
    return _ReportStats(
      totalOrders: (closure['total_orders'] as num?)?.toInt() ?? 0,
      cash: (closure['total_cash'] as num?)?.toDouble() ?? 0,
      transfer: (closure['total_transfer'] as num?)?.toDouble() ?? 0,
      localCount: 0,
      localTotal: 0,
      takeawayCount: 0,
      takeawayTotal: 0,
      deliveryCount: 0,
      deliveryTotal: 0,
    );
  }
}

class _HistoryTotals {
  const _HistoryTotals({
    required this.closures,
    required this.orders,
    required this.cash,
    required this.transfer,
    required this.revenue,
    required this.expenses,
  });

  final int closures;
  final int orders;
  final double cash;
  final double transfer;
  final double revenue;
  final double expenses;

  double get netRevenue => revenue - expenses;

  factory _HistoryTotals.fromClosures(List<Map<String, dynamic>> closures) {
    var orders = 0;
    var cash = 0.0;
    var transfer = 0.0;
    var revenue = 0.0;
    var expenses = 0.0;

    for (final closure in closures) {
      orders += (closure['total_orders'] as num?)?.toInt() ?? 0;
      cash += (closure['total_cash'] as num?)?.toDouble() ?? 0;
      transfer += (closure['total_transfer'] as num?)?.toDouble() ?? 0;
      revenue += (closure['total_revenue'] as num?)?.toDouble() ?? 0;
      expenses += (closure['total_expenses'] as num?)?.toDouble() ?? 0;
    }

    return _HistoryTotals(
      closures: closures.length,
      orders: orders,
      cash: cash,
      transfer: transfer,
      revenue: revenue,
      expenses: expenses,
    );
  }
}

class _ClosureHistoryScreen extends StatefulWidget {
  const _ClosureHistoryScreen();

  @override
  State<_ClosureHistoryScreen> createState() => _ClosureHistoryScreenState();
}

class _ClosureHistoryScreenState extends State<_ClosureHistoryScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  String _selectedRange = 'Todo el historial';
  List<Map<String, dynamic>> _closures = [];
  StoreHoursSettings _reportSettings = const StoreHoursSettings();

  List<Map<String, dynamic>> get _filteredClosures {
    final range = _dateRangeForOption(_selectedRange);
    if (range == null) return _closures;
    return _closures
        .where((closure) => _closureInRange(closure, range))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _loadClosures();
  }

  Future<void> _loadClosures() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final data = await _supabase
          .from('cash_register_closures')
          .select()
          .order('closure_date', ascending: false)
          .order('id', ascending: false);

      final reportSettings = await StoreHoursService().getSettings(
        forceRefresh: true,
      );

      if (!mounted) return;
      setState(() {
        _closures = (data as List).cast<Map<String, dynamic>>();
        _reportSettings = reportSettings;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppNotifications.translateToSpanish(e);
        _loading = false;
      });
    }
  }

  void _reload() {
    _loadClosures();
  }

  Future<void> _runReportAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo generar el reporte: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _shareDailyClosureReport(Map<String, dynamic> closure) async {
    final date = _parseDate(closure['closure_date']) ?? _closureCutoff(closure);
    await _runReportAction(
      () => _showDailyWhatsAppOptions(
        context: context,
        date: date,
        settings: _reportSettings,
      ),
    );
  }

  Future<void> _shareAllHistoryWhatsApp() async {
    final closures = _filteredClosures;
    if (closures.isEmpty) return;

    await _runReportAction(() async {
      final totals = _HistoryTotals.fromClosures(closures);
      final rangeLabel = _closureDateRangeLabel(closures);

      final buffer = StringBuffer()
        ..writeln('*📊 HISTORIAL CONSOLIDADO DE CAJA - K\'OTEMAL*')
        ..writeln()
        ..writeln('📅 Período: $_selectedRange ($rangeLabel)')
        ..writeln(
          '🧾 Total de cierres: ${totals.closures} | '
          'Total de órdenes: ${totals.orders}',
        )
        ..writeln()
        ..writeln('💵 Efectivo acumulado: ${Formatters.currency(totals.cash)}')
        ..writeln(
          '🏦 Transferencia acumulada: ${Formatters.currency(totals.transfer)}',
        )
        ..writeln(
          '💸 Gastos acumulados: ${Formatters.currency(totals.expenses)}',
        )
        ..writeln()
        ..writeln(
          '*💰 TOTAL GENERAL RECAUDADO: ${Formatters.currency(totals.revenue)}*',
        )
        ..writeln(
          '*🏦 BALANCE NETO ACUMULADO: ${Formatters.currency(totals.netRevenue)}*',
        )
        ..writeln()
        ..writeln('*Desglose por corte:*');

      for (final closure in closures) {
        final date = _parseDate(closure['closure_date']);
        final dateLabel = date != null
            ? _shortDate(date)
            : (closure['closure_date']?.toString() ?? 'Sin fecha');
        final orders = (closure['total_orders'] as num?)?.toInt() ?? 0;
        final total = (closure['total_revenue'] as num?)?.toDouble() ?? 0;

        buffer.writeln(
          '• Cierre #${closure['id']} ($dateLabel): '
          '$orders órd. - ${Formatters.currency(total)}',
        );
      }

      final uri = Uri.parse(
        'https://wa.me/?text=${Uri.encodeComponent(buffer.toString())}',
      );
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw Exception('No se pudo abrir WhatsApp.');
      }
    });
  }

  Future<void> _exportAllHistoryExcelCsv() async {
    final closures = _filteredClosures;
    if (closures.isEmpty) return;

    await _runReportAction(() async {
      final closureIds = closures.map((closure) => closure['id']).toList();
      final results = await Future.wait([
        _supabase
            .from('orders')
            .select(
              'id, closure_id, created_at, paid_at, delivery_type, '
              'customer_phone, payment_method, total, '
              'order_items(quantity, unit_price, notes, products(name))',
            )
            .inFilter('closure_id', closureIds)
            .order('closure_id', ascending: true)
            .order('id', ascending: true),
        _supabase
            .from('expenses')
            .select(
              'id, closure_id, amount, payment_method, category, description, '
              'created_at, registered_by_name',
            )
            .inFilter('closure_id', closureIds)
            .order('created_at', ascending: true),
      ]);

      final orders = (results[0] as List).cast<Map<String, dynamic>>();
      final expenses = (results[1] as List).cast<Map<String, dynamic>>();
      final totals = _HistoryTotals.fromClosures(closures);
      final orderStats = _ReportStats.fromOrders(orders);
      final stats = _ReportStats(
        totalOrders: totals.orders,
        cash: totals.cash,
        transfer: totals.transfer,
        localCount: orderStats.localCount,
        localTotal: orderStats.localTotal,
        takeawayCount: orderStats.takeawayCount,
        takeawayTotal: orderStats.takeawayTotal,
        deliveryCount: orderStats.deliveryCount,
        deliveryTotal: orderStats.deliveryTotal,
      );
      final bytes = ExcelReportService().generateConsolidatedXlsx(
        orders: orders,
        closures: closures,
        expenses: expenses,
        generatedAt: DateTime.now(),
        periodLabel: '$_selectedRange (${_closureDateRangeLabel(closures)})',
        summary: _excelSummary(stats, totals.expenses),
      );
      final fileName =
          'historial_cierres_kotemal_${_fileDate(DateTime.now())}.xlsx';
      final file = await createShareExcelFile(bytes: bytes, fileName: fileName);

      await SharePlus.instance.share(
        ShareParams(
          files: [file],
          fileNameOverrides: [file.name],
          subject: 'Historial consolidado de caja K\'OTEMAL',
          title: 'Historial consolidado de caja en Excel',
          text: 'Historial consolidado de cierres K\'OTEMAL en formato Excel.',
        ),
      );
    });
  }

  Future<void> _exportAllHistoryPdf() async {
    final closures = _filteredClosures;
    if (closures.isEmpty) return;

    await _runReportAction(() async {
      final closureIds = closures.map((closure) => closure['id']).toList();
      final results = await Future.wait([
        _supabase
            .from('orders')
            .select(
              'id, closure_id, total, payment_method, paid_at, created_at, '
              'delivery_type, customer_phone, '
              'order_items(quantity, unit_price, notes, products(name))',
            )
            .inFilter('closure_id', closureIds)
            .order('closure_id', ascending: true)
            .order('id', ascending: true),
        _supabase
            .from('expenses')
            .select(
              'id, closure_id, amount, payment_method, category, description, '
              'created_at, registered_by_name',
            )
            .inFilter('closure_id', closureIds)
            .order('created_at', ascending: true),
      ]);

      final orders = (results[0] as List).cast<Map<String, dynamic>>();
      final expenses = (results[1] as List).cast<Map<String, dynamic>>();
      final totals = _HistoryTotals.fromClosures(closures);
      final orderStats = _ReportStats.fromOrders(orders);
      final stats = _ReportStats(
        totalOrders: totals.orders,
        cash: totals.cash,
        transfer: totals.transfer,
        localCount: orderStats.localCount,
        localTotal: orderStats.localTotal,
        takeawayCount: orderStats.takeawayCount,
        takeawayTotal: orderStats.takeawayTotal,
        deliveryCount: orderStats.deliveryCount,
        deliveryTotal: orderStats.deliveryTotal,
      );
      final rangeLabel = _closureDateRangeLabel(closures);

      await _exportCompletePdfReport(
        orders: orders,
        cutoff: DateTime.now(),
        stats: stats,
        expenses: totals.expenses,
        expensesList: expenses,
        title: 'Historial Consolidado ($rangeLabel)',
        periodLabel: _selectedRange,
        closures: closures,
      );
    });
  }

  Future<void> _openClosureDetail(Map<String, dynamic> closure) async {
    final reopened = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _ClosureDetailView(closure: closure)),
    );

    if (!mounted) return;
    if (reopened == true) _reload();
  }

  Future<void> _reopenClosure(Map<String, dynamic> closure) async {
    final closureId = closure['id'];

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reabrir cierre'),
        content: const Text(
          '¿Reabrir este cierre? Las órdenes volverán a la caja activa '
          'para que puedas agregar pedidos de última hora.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.secondary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reabrir'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    try {
      await _supabase
          .from('cash_register_closures')
          .delete()
          .eq('id', closureId);

      if (!mounted) return;
      AppNotifications.show(
        context,
        'Cierre reabierto. Las órdenes volvieron a la caja activa.',
        type: AppMessageType.success,
      );
      _reload();
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'Error al reabrir el cierre: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Historial de Cierres',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: AppColors.secondary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
            onPressed: _reload,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _buildHistoryError()
          : _buildHistoryContent(),
    );
  }

  Widget _buildHistoryError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(
              'Error al cargar el historial: $_error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: _reload, child: const Text('Reintentar')),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryContent() {
    final closures = _filteredClosures;
    final totals = _HistoryTotals.fromClosures(closures);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildRangeSelector(),
        const SizedBox(height: 12),
        _buildAccumulatedCard(totals),
        const SizedBox(height: 16),
        if (closures.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                _closures.isEmpty
                    ? 'Aún no hay cierres registrados.'
                    : 'No hay cierres en $_selectedRange.',
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          ...closures.map(
            (closure) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildClosureCard(closure),
            ),
          ),
      ],
    );
  }

  Widget _buildRangeSelector() {
    return Card(
      color: Colors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: _rangeOptions.map((range) {
            final selected = range == _selectedRange;
            return ChoiceChip(
              label: Text(range),
              selected: selected,
              selectedColor: Colors.deepPurple.shade100,
              backgroundColor: Colors.grey.shade100,
              labelStyle: TextStyle(
                color: selected ? Colors.deepPurple.shade800 : Colors.black87,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                fontSize: 13,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: selected
                      ? Colors.deepPurple.shade300
                      : Colors.transparent,
                ),
              ),
              onSelected: (_) {
                if (_selectedRange == range) return;
                setState(() => _selectedRange = range);
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildAccumulatedCard(_HistoryTotals totals) {
    return Card(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.summarize, color: AppColors.secondary),
                SizedBox(width: 8),
                Text(
                  'Resumen acumulado',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            _buildHistoryRow('Cierres registrados', '${totals.closures}'),
            _buildHistoryRow('Total de órdenes', '${totals.orders}'),
            _buildHistoryRow(
              'Efectivo acumulado',
              Formatters.currency(totals.cash),
            ),
            _buildHistoryRow(
              'Transferencia acumulada',
              Formatters.currency(totals.transfer),
            ),
            _buildHistoryRow(
              'Gastos acumulados',
              Formatters.currency(totals.expenses),
            ),
            _buildHistoryRow(
              'Total general recaudado',
              Formatters.currency(totals.revenue),
            ),
            _buildHistoryRow(
              'Balance neto acumulado',
              Formatters.currency(totals.netRevenue),
              bold: true,
            ),
            const SizedBox(height: 12),
            _ClosingReportButtons(
              onWhatsApp: _filteredClosures.isEmpty
                  ? null
                  : _shareAllHistoryWhatsApp,
              onExcel: _filteredClosures.isEmpty
                  ? null
                  : _exportAllHistoryExcelCsv,
              onPdf: _filteredClosures.isEmpty ? null : _exportAllHistoryPdf,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClosureCard(Map<String, dynamic> closure) {
    final totalOrders = (closure['total_orders'] ?? 0) as num;
    final totalCash = (closure['total_cash'] ?? 0).toDouble();
    final totalTransfer = (closure['total_transfer'] ?? 0).toDouble();
    final totalRevenue = (closure['total_revenue'] ?? 0).toDouble();
    final totalExpenses = (closure['total_expenses'] ?? 0).toDouble();
    final netBalance = totalRevenue - totalExpenses;
    final closureDate = _parseDate(closure['closure_date']);
    final dateLabel = closureDate != null
        ? Formatters.dateTime(closureDate).split(' ').first
        : (closure['closure_date']?.toString() ?? 'Sin fecha');

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openClosureDetail(closure),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.event,
                        size: 18,
                        color: AppColors.secondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        dateLabel,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$totalOrders orden(es)',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      ),
                      IconButton(
                        onPressed: () => _shareDailyClosureReport(closure),
                        icon: const Icon(Icons.chat, color: Colors.green),
                        tooltip: 'Enviar Reporte Diario WhatsApp',
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ],
              ),
              const Divider(height: 20),
              _buildHistoryRow('Total de órdenes', '$totalOrders'),
              _buildHistoryRow('Efectivo', Formatters.currency(totalCash)),
              _buildHistoryRow(
                'Transferencia',
                Formatters.currency(totalTransfer),
              ),
              _buildHistoryRow(
                'Total ingresado',
                Formatters.currency(totalRevenue),
              ),
              _buildHistoryRow(
                'Gastos del turno',
                Formatters.currency(totalExpenses),
              ),
              _buildHistoryRow(
                'Balance neto',
                Formatters.currency(netBalance),
                bold: true,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _reopenClosure(closure),
                  icon: const Icon(Icons.undo, size: 18),
                  label: const Text('Reabrir cierre'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.secondary,
                  ),
                ),
              ),
              const Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Tocar para ver pedidos y reportes ›',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.secondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHistoryRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              color: bold ? Colors.green.shade800 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}

class _ClosureDetailView extends StatefulWidget {
  const _ClosureDetailView({required this.closure});

  final Map<String, dynamic> closure;

  @override
  State<_ClosureDetailView> createState() => _ClosureDetailViewState();
}

class _ClosureDetailViewState extends State<_ClosureDetailView> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  bool _reopening = false;
  String? _error;
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _expenses = [];
  StoreHoursSettings _reportSettings = const StoreHoursSettings();

  DateTime get _cutoff => _closureCutoff(widget.closure);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        _supabase
            .from('orders')
            .select(_ordersWithItemsSelect)
            .eq('closure_id', widget.closure['id'])
            .order('paid_at', ascending: true),
        _supabase
            .from('expenses')
            .select(
              'id, amount, payment_method, category, description, '
              'created_at, registered_by_name',
            )
            .eq('closure_id', widget.closure['id'])
            .order('created_at', ascending: false),
      ]);

      final reportSettings = await StoreHoursService().getSettings(
        forceRefresh: true,
      );

      if (!mounted) return;
      setState(() {
        _orders = (results[0] as List).cast<Map<String, dynamic>>();
        _expenses = (results[1] as List).cast<Map<String, dynamic>>();
        _reportSettings = reportSettings;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppNotifications.translateToSpanish(e);
        _loading = false;
      });
    }
  }

  Future<void> _runReportAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo generar el reporte: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  _ReportStats get _stats => _orders.isNotEmpty
      ? _ReportStats.fromOrders(_orders)
      : _ReportStats.fromClosure(widget.closure);

  Future<void> _shareSummary() async {
    final date = _parseDate(widget.closure['closure_date']) ?? _cutoff;
    await _runReportAction(
      () => _showDailyWhatsAppOptions(
        context: context,
        date: date,
        settings: _reportSettings,
      ),
    );
  }

  Future<void> _exportCsv() async {
    final totalExpenses =
        (widget.closure['total_expenses'] as num?)?.toDouble() ?? 0;
    await _runReportAction(
      () => _exportExcelCsv(
        orders: _orders,
        cutoff: _cutoff,
        closureId: widget.closure['id'],
        stats: _stats,
        expenses: totalExpenses,
        expensesList: _expenses,
      ),
    );
  }

  Future<void> _exportPdf() async {
    final totalExpenses =
        (widget.closure['total_expenses'] as num?)?.toDouble() ?? 0;
    await _runReportAction(
      () => _exportCompletePdfReport(
        orders: _orders,
        cutoff: _cutoff,
        closureId: widget.closure['id'],
        notes: widget.closure['notes']?.toString(),
        stats: _stats,
        expenses: totalExpenses,
        expensesList: _expenses,
      ),
    );
  }

  Future<void> _reopen() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reabrir cierre'),
        content: const Text(
          '¿Reabrir este cierre? Las órdenes volverán a la caja activa '
          'para que puedas agregar pedidos de última hora.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.secondary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reabrir'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _reopening = true);

    try {
      await _supabase
          .from('cash_register_closures')
          .delete()
          .eq('id', widget.closure['id']);

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _reopening = false);
      AppNotifications.show(
        context,
        'Error al reabrir el cierre: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Detalle del cierre',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: AppColors.secondary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
            onPressed: _loading ? null : _loadData,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _buildError()
          : _buildContent(),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(
              'Error al cargar las órdenes del cierre: $_error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadData,
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final stats = _stats;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildHeaderCard(stats),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade600,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _shareSummary,
            icon: const Icon(Icons.chat),
            label: const Text('Enviar Reporte Diario WhatsApp'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade600,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _exportCsv,
            icon: const Icon(Icons.table_view),
            label: const Text('Exportar Detalle Excel'),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.secondary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _exportPdf,
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('Exportar Reporte PDF'),
          ),
        ),
        const SizedBox(height: 16),
        _buildModalityCard(stats),
        if (_expenses.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildClosureExpensesCard(),
        ],
        const SizedBox(height: 16),
        const Text(
          'Órdenes incluidas en este cierre',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (_orders.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                'No se encontraron órdenes para este cierre.',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          ..._orders.asMap().entries.map(
            (entry) => _buildOrderCard(entry.value, entry.key + 1),
          ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.secondary,
            side: const BorderSide(color: AppColors.secondary),
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onPressed: _reopening ? null : _reopen,
          icon: const Icon(Icons.undo),
          label: Text(_reopening ? 'Reabriendo...' : 'Reabrir cierre'),
        ),
      ],
    );
  }

  Widget _buildHeaderCard(_ReportStats stats) {
    final closureDate = _cutoff;
    final totalOrders =
        (widget.closure['total_orders'] as num?)?.toInt() ?? stats.totalOrders;
    final totalCash =
        (widget.closure['total_cash'] as num?)?.toDouble() ?? stats.cash;
    final totalTransfer =
        (widget.closure['total_transfer'] as num?)?.toDouble() ??
        stats.transfer;
    final totalRevenue =
        (widget.closure['total_revenue'] as num?)?.toDouble() ?? stats.revenue;
    final totalExpenses =
        (widget.closure['total_expenses'] as num?)?.toDouble() ?? 0;
    final netBalance = totalRevenue - totalExpenses;
    final notes = widget.closure['notes']?.toString().trim() ?? '';

    return Card(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cierre #${widget.closure['id']}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text('Fecha del corte: ${Formatters.dateTime(closureDate)}'),
            Text('Órdenes cerradas: $totalOrders'),
            const Divider(height: 20),
            _buildDetailRow('Efectivo', Formatters.currency(totalCash)),
            _buildDetailRow(
              'Transferencia',
              Formatters.currency(totalTransfer),
            ),
            _buildDetailRow(
              'Total recaudado',
              Formatters.currency(totalRevenue),
            ),
            _buildDetailRow(
              'Gastos del turno',
              Formatters.currency(totalExpenses),
            ),
            _buildDetailRow(
              'Balance neto',
              Formatters.currency(netBalance),
              bold: true,
            ),
            if (notes.isNotEmpty) ...[
              const Divider(height: 20),
              Text('Notas: $notes', style: const TextStyle(fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              color: bold ? Colors.green.shade800 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModalityCard(_ReportStats stats) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Desglose por modalidad',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const Divider(height: 20),
            _buildModalityRow(
              '🍽️ En local',
              stats.localCount,
              stats.localTotal,
            ),
            _buildModalityRow(
              '🥡 Para llevar',
              stats.takeawayCount,
              stats.takeawayTotal,
            ),
            _buildModalityRow(
              '🛵 Domicilio',
              stats.deliveryCount,
              stats.deliveryTotal,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModalityRow(String label, int count, double total) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('$label ($count)', style: const TextStyle(fontSize: 13)),
          Text(
            Formatters.currency(total),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildClosureExpensesCard() {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.receipt_long, size: 18, color: Colors.red),
                SizedBox(width: 8),
                Text(
                  'Desglose de gastos',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const Divider(height: 20),
            ..._expenses.map(_buildClosureExpenseRow),
          ],
        ),
      ),
    );
  }

  Widget _buildClosureExpenseRow(Map<String, dynamic> expense) {
    final amount = (expense['amount'] ?? 0).toDouble();
    final method = expense['payment_method']?.toString() ?? 'efectivo';
    final isCash = method == 'efectivo';
    final registeredBy =
        expense['registered_by_name']?.toString().trim() ?? '—';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  expense['category']?.toString() ?? 'Gasto',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  expense['description']?.toString().trim().isNotEmpty == true
                      ? expense['description'].toString()
                      : 'Sin descripción',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 2),
                Text(
                  'Por: $registeredBy',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Formatters.currency(amount),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isCash
                      ? Colors.green.withValues(alpha: 0.12)
                      : Colors.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isCash ? 'Efectivo' : 'Transferencia',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isCash ? Colors.green : Colors.blue,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> order, int dailyNumber) {
    final paidAt = _parseDate(order['paid_at']);
    final total = (order['total'] as num?)?.toDouble() ?? 0;
    final isCash = order['payment_method'] == 'efectivo';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: isCash
                      ? Colors.green.shade100
                      : Colors.blue.shade100,
                  child: Icon(
                    isCash ? Icons.payments : Icons.account_balance,
                    size: 18,
                    color: isCash ? Colors.green : Colors.blue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#$dailyNumber · Global #${order['id']}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${_paymentLabel(order['payment_method'])} · '
                        '${_deliveryLabel(order['delivery_type'])}'
                        '${paidAt != null ? ' · ${Formatters.dateTime(paidAt)}' : ''}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  Formatters.currency(total),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const Divider(height: 16),
            Text(_orderDishes(order), style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _PdfProductSale {
  const _PdfProductSale({
    required this.name,
    required this.quantity,
    required this.revenue,
  });

  final String name;
  final int quantity;
  final double revenue;
}

List<_PdfProductSale> _pdfTopProducts(List<Map<String, dynamic>> orders) {
  final sales = <String, _PdfProductSale>{};

  for (final order in orders) {
    final rawItems = order['order_items'];
    if (rawItems is! List) continue;
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final product = raw['products'];
      final name = product is Map
          ? product['name']?.toString() ?? 'Producto'
          : 'Producto';
      final quantity = (raw['quantity'] as num?)?.toInt() ?? 1;
      final unitPrice = (raw['unit_price'] as num?)?.toDouble() ?? 0;
      final previous = sales[name];
      sales[name] = _PdfProductSale(
        name: name,
        quantity: (previous?.quantity ?? 0) + quantity,
        revenue: (previous?.revenue ?? 0) + quantity * unitPrice,
      );
    }
  }

  final result = sales.values.toList()
    ..sort((a, b) {
      final byQuantity = b.quantity.compareTo(a.quantity);
      return byQuantity != 0 ? byQuantity : b.revenue.compareTo(a.revenue);
    });
  return result.take(5).toList();
}

List<List<String>> _pdfOrderRows(
  List<Map<String, dynamic>> orders, {
  required bool includeClosureId,
}) {
  final rows = <List<String>>[];

  for (final order in orders) {
    final orderTotal = (order['total'] as num?)?.toDouble() ?? 0;
    final paidAt = _parseDate(order['paid_at'] ?? order['created_at']);
    final rawItems = order['order_items'];
    final items = rawItems is List ? rawItems : const [];

    if (items.isEmpty) {
      rows.add([
        if (includeClosureId) '${order['closure_id'] ?? ''}',
        '#${order['id']}',
        _pdfDateTime(paidAt),
        _deliveryLabel(order['delivery_type']),
        _paymentLabel(order['payment_method']),
        '',
        'Sin platillos',
        '',
        '',
        '',
        Formatters.currency(orderTotal),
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
      final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
      final unitPrice = (item['unit_price'] as num?)?.toDouble() ?? 0;
      final notes = _parseItemNotesForCsv(item['notes']?.toString());
      final sinExtras = [
        if (notes.sin.isNotEmpty) 'Sin: ${notes.sin}',
        if (notes.extras.isNotEmpty) 'Extras: ${notes.extras}',
      ].join('\n');

      rows.add([
        if (includeClosureId) '${order['closure_id'] ?? ''}',
        '#${order['id']}',
        i == 0 ? _pdfDateTime(paidAt) : '',
        i == 0 ? _deliveryLabel(order['delivery_type']) : '',
        i == 0 ? _paymentLabel(order['payment_method']) : '',
        '$quantity',
        productName,
        sinExtras,
        Formatters.currency(unitPrice),
        Formatters.currency(quantity * unitPrice),
        i == 0 ? Formatters.currency(orderTotal) : '',
      ]);
    }
  }

  return rows;
}

List<List<String>> _pdfClosureRows(List<Map<String, dynamic>> closures) {
  final totals = _HistoryTotals.fromClosures(closures);
  return [
    ...closures.map((closure) {
      final date = _parseDate(closure['closure_date']);
      final revenue = (closure['total_revenue'] as num?)?.toDouble() ?? 0;
      final expenses = (closure['total_expenses'] as num?)?.toDouble() ?? 0;
      return [
        '${closure['id']}',
        date != null ? _shortDate(date) : '',
        '${(closure['total_orders'] as num?)?.toInt() ?? 0}',
        Formatters.currency((closure['total_cash'] as num?)?.toDouble() ?? 0),
        Formatters.currency(
          (closure['total_transfer'] as num?)?.toDouble() ?? 0,
        ),
        Formatters.currency(expenses),
        Formatters.currency(revenue - expenses),
        closure['notes']?.toString() ?? '',
      ];
    }),
    [
      'TOTAL',
      '',
      '${totals.orders}',
      Formatters.currency(totals.cash),
      Formatters.currency(totals.transfer),
      Formatters.currency(totals.expenses),
      Formatters.currency(totals.netRevenue),
      '${totals.closures} cierre(s)',
    ],
  ];
}

String _pdfDateTime(DateTime? value) =>
    value == null ? '' : Formatters.dateTime(value);

double _pdfRatio(num value, num total) {
  if (total == 0) return 0;
  final ratio = value / total;
  if (!ratio.isFinite) return 0;
  return ratio.clamp(0.0, 1.0);
}

String _pdfPercent(num value, num total) {
  if (total == 0) return '0.0%';
  return '${((value / total) * 100).toStringAsFixed(1)}%';
}

pw.Widget _pdfReportHeader({
  required String title,
  required DateTime generatedAt,
  String? periodLabel,
}) {
  final subtitle = periodLabel?.trim() ?? '';
  return pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.all(14),
    decoration: pw.BoxDecoration(
      color: PdfColor.fromHex('#4B2618'),
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'K\'OTEMAL',
              style: pw.TextStyle(
                fontSize: 22,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromHex('#FFFFFF'),
              ),
            ),
            pw.Text(
              'REPORTE DE CIERRE',
              style: pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromHex('#FAF6F1'),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Text(
          title,
          style: pw.TextStyle(
            fontSize: 15,
            fontWeight: pw.FontWeight.bold,
            color: PdfColor.fromHex('#FFFFFF'),
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(
            subtitle,
            style: pw.TextStyle(
              fontSize: 9,
              color: PdfColor.fromHex('#FAF6F1'),
            ),
          ),
        ],
        pw.SizedBox(height: 4),
        pw.Text(
          'Generado: ${Formatters.dateTime(generatedAt)}',
          style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#FAF6F1')),
        ),
      ],
    ),
  );
}

pw.Widget _pdfKpiRow({required _ReportStats stats, required double expenses}) {
  return pw.Row(
    children: [
      pw.Expanded(
        child: _pdfKpiCard(
          label: 'Total Recaudado (Q)',
          value: Formatters.currency(stats.revenue),
          color: PdfColor.fromHex('#2E7D32'),
        ),
      ),
      pw.SizedBox(width: 6),
      pw.Expanded(
        child: _pdfKpiCard(
          label: 'Gastos (-Q)',
          value: '-${Formatters.currency(expenses)}',
          color: PdfColor.fromHex('#B3261E'),
        ),
      ),
      pw.SizedBox(width: 6),
      pw.Expanded(
        child: _pdfKpiCard(
          label: 'Balance Neto (Q)',
          value: Formatters.currency(stats.revenue - expenses),
          color: PdfColor.fromHex('#1B5E20'),
        ),
      ),
      pw.SizedBox(width: 6),
      pw.Expanded(
        child: _pdfKpiCard(
          label: 'Total Órdenes',
          value: '${stats.totalOrders}',
          color: PdfColor.fromHex('#C25229'),
        ),
      ),
    ],
  );
}

pw.Widget _pdfKpiCard({
  required String label,
  required String value,
  required PdfColor color,
}) {
  return pw.Container(
    height: 62,
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    decoration: pw.BoxDecoration(
      color: PdfColor.fromHex('#FAF6F1'),
      border: pw.Border.all(color: PdfColor.fromHex('#E0D6CC')),
      borderRadius: pw.BorderRadius.circular(6),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Text(
          label,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 7, color: color),
        ),
        pw.Spacer(),
        pw.Text(
          value,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            fontSize: 12,
            fontWeight: pw.FontWeight.bold,
            color: color,
          ),
        ),
      ],
    ),
  );
}

pw.Widget _pdfChartTitle(String title) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 7),
    child: pw.Text(
      title,
      style: pw.TextStyle(
        fontSize: 11,
        fontWeight: pw.FontWeight.bold,
        color: PdfColor.fromHex('#4B2618'),
      ),
    ),
  );
}

pw.Widget _pdfBarRow({
  required String label,
  required String valueText,
  required String secondaryText,
  required double ratio,
  required PdfColor color,
  double labelWidth = 88,
  double barWidth = 210,
}) {
  final normalized = ratio.clamp(0.0, 1.0);
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 7),
    child: pw.Row(
      children: [
        pw.SizedBox(
          width: labelWidth,
          child: pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 8,
              color: PdfColor.fromHex('#4B2618'),
            ),
          ),
        ),
        pw.SizedBox(width: 5),
        pw.Stack(
          children: [
            pw.Container(
              width: barWidth,
              height: 10,
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F3ECE4'),
                borderRadius: pw.BorderRadius.circular(3),
              ),
            ),
            pw.Container(
              width: barWidth * normalized,
              height: 10,
              decoration: pw.BoxDecoration(
                color: color,
                borderRadius: pw.BorderRadius.circular(3),
              ),
            ),
          ],
        ),
        pw.SizedBox(width: 7),
        pw.SizedBox(
          width: 66,
          child: pw.Text(
            valueText,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromHex('#4B2618'),
            ),
          ),
        ),
        pw.SizedBox(width: 5),
        pw.SizedBox(
          width: 45,
          child: pw.Text(
            secondaryText,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(fontSize: 7, color: color),
          ),
        ),
      ],
    ),
  );
}

pw.Widget _pdfTableSectionTitle(String title) {
  return pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 7),
    decoration: pw.BoxDecoration(
      color: PdfColor.fromHex('#C25229'),
      borderRadius: pw.BorderRadius.circular(4),
    ),
    child: pw.Text(
      title,
      style: pw.TextStyle(
        fontSize: 10,
        fontWeight: pw.FontWeight.bold,
        color: PdfColor.fromHex('#FFFFFF'),
      ),
    ),
  );
}

pw.Widget _pdfEmptyText(String text) {
  return pw.Padding(
    padding: const pw.EdgeInsets.all(12),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#616161')),
    ),
  );
}

Map<int, pw.TableColumnWidth> _pdfOrderColumnWidths(bool includeClosureId) {
  final offset = includeClosureId ? 1 : 0;
  return {
    if (includeClosureId) 0: const pw.FixedColumnWidth(38),
    offset: const pw.FixedColumnWidth(40),
    1 + offset: const pw.FixedColumnWidth(64),
    2 + offset: const pw.FixedColumnWidth(46),
    3 + offset: const pw.FixedColumnWidth(46),
    4 + offset: const pw.FixedColumnWidth(25),
    5 + offset: const pw.FlexColumnWidth(1.2),
    6 + offset: const pw.FlexColumnWidth(1.4),
    7 + offset: const pw.FixedColumnWidth(42),
    8 + offset: const pw.FixedColumnWidth(44),
    9 + offset: const pw.FixedColumnWidth(47),
  };
}

pw.Widget _pdfStyledTable({
  required List<String> headers,
  required List<List<String>> rows,
  required Map<int, pw.TableColumnWidth> columnWidths,
  Set<int> rightAlignedColumns = const {},
  bool highlightLastRow = false,
}) {
  final borderColor = PdfColor.fromHex('#E0D6CC');
  return pw.Table(
    border: pw.TableBorder.all(color: borderColor, width: 0.35),
    columnWidths: columnWidths,
    children: [
      pw.TableRow(
        decoration: pw.BoxDecoration(color: PdfColor.fromHex('#C25229')),
        children: [
          for (final header in headers)
            _pdfTableCell(
              header,
              color: PdfColor.fromHex('#FFFFFF'),
              bold: true,
              align: pw.TextAlign.center,
            ),
        ],
      ),
      for (var index = 0; index < rows.length; index++)
        pw.TableRow(
          decoration: pw.BoxDecoration(
            color: highlightLastRow && index == rows.length - 1
                ? PdfColor.fromHex('#E8F5E9')
                : index.isEven
                ? PdfColor.fromHex('#FFFFFF')
                : PdfColor.fromHex('#FAF6F1'),
          ),
          children: [
            for (var column = 0; column < headers.length; column++)
              _pdfTableCell(
                column < rows[index].length ? rows[index][column] : '',
                color: highlightLastRow && index == rows.length - 1
                    ? PdfColor.fromHex('#1B5E20')
                    : PdfColor.fromHex('#4B2618'),
                bold: highlightLastRow && index == rows.length - 1,
                align: rightAlignedColumns.contains(column)
                    ? pw.TextAlign.right
                    : pw.TextAlign.left,
              ),
          ],
        ),
    ],
  );
}

pw.Widget _pdfTableCell(
  String text, {
  required PdfColor color,
  required bool bold,
  required pw.TextAlign align,
}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 2.5, vertical: 3.5),
    child: pw.Text(
      text,
      textAlign: align,
      style: pw.TextStyle(
        fontSize: 6.4,
        color: color,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    ),
  );
}

class _ClosingReportButtons extends StatelessWidget {
  const _ClosingReportButtons({
    required this.onWhatsApp,
    required this.onExcel,
    required this.onPdf,
  });

  final VoidCallback? onWhatsApp;
  final VoidCallback? onExcel;
  final VoidCallback? onPdf;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        final whatsapp = _buildButton(
          label: 'Resumen WhatsApp',
          icon: Icons.chat,
          foreground: Colors.green.shade700,
          border: Colors.green.shade400,
          onPressed: onWhatsApp,
        );
        final excel = _buildButton(
          label: 'Detalle Excel',
          icon: Icons.table_view,
          foreground: Colors.teal.shade700,
          border: Colors.teal.shade400,
          onPressed: onExcel,
        );
        final pdf = _buildButton(
          label: 'Reporte PDF',
          icon: Icons.picture_as_pdf,
          foreground: AppColors.secondary,
          border: AppColors.secondary,
          onPressed: onPdf,
        );

        if (wide) {
          return Row(
            children: [
              Expanded(child: whatsapp),
              const SizedBox(width: 12),
              Expanded(child: excel),
              const SizedBox(width: 12),
              Expanded(child: pdf),
            ],
          );
        }

        return Column(
          children: [
            Row(
              children: [
                Expanded(child: whatsapp),
                const SizedBox(width: 12),
                Expanded(child: excel),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: pdf),
          ],
        );
      },
    );
  }

  Widget _buildButton({
    required String label,
    required IconData icon,
    required Color foreground,
    required Color border,
    required VoidCallback? onPressed,
  }) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: foreground,
        side: BorderSide(color: border),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
