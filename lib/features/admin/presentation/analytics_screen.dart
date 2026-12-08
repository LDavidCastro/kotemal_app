import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/share_image_file.dart';

/// Pantalla de estadísticas y análisis operativo del restaurante.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  String _selectedRange = 'Últimos 7 días';

  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _profiles = [];
  List<Map<String, dynamic>> _products = [];

  /// Etiquetas legibles de zonas geocodificadas (caché en memoria por sector).
  final Map<String, String> _zoneLabels = {};

  /// Claves de captura para compartir cada tarjeta como imagen.
  final _summaryKey = GlobalKey();
  final _paymentsKey = GlobalKey();
  final _topCustomersKey = GlobalKey();
  final _topProductsKey = GlobalKey();
  final _bottomProductsKey = GlobalKey();
  final _hourlyKey = GlobalKey();
  final _dailyKey = GlobalKey();
  final _extrasKey = GlobalKey();
  final _zonesKey = GlobalKey();

  static const _rangeOptions = [
    'Últimos 7 días',
    'Últimos 30 días',
    'Este Mes',
    'Todo el historial',
  ];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  DateTimeRange? _dateRangeFor(String range) {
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

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final range = _dateRangeFor(_selectedRange);
      final startIso = range?.start.toUtc().toIso8601String();
      final endIso = range?.end.toUtc().toIso8601String();

      var ordersQuery = _supabase
          .from('orders')
          .select(
            'id, customer_id, customer_phone, total, delivery_type, '
            'payment_method, created_at, delivery_latitude, delivery_longitude, '
            'order_items(quantity, unit_price, notes, products(id, name, category))',
          )
          .eq('status', 'entregado');

      if (startIso != null) {
        ordersQuery = ordersQuery.gte('created_at', startIso);
      }
      if (endIso != null) {
        ordersQuery = ordersQuery.lte('created_at', endIso);
      }

      final results = await Future.wait([
        ordersQuery.order('created_at', ascending: false),
        _supabase.from('profiles').select('id, full_name, phone, points'),
        _supabase.from('products').select('id, name, category, is_available'),
      ]);

      if (!mounted) return;
      setState(() {
        _orders = (results[0] as List).cast<Map<String, dynamic>>();
        _profiles = (results[1] as List).cast<Map<String, dynamic>>();
        _products = (results[2] as List).cast<Map<String, dynamic>>();
        _loading = false;
      });
      _loadZoneLabels();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppNotifications.translateToSpanish(e);
        _loading = false;
      });
    }
  }

  DateTime? _parseLocal(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  List<Map<String, dynamic>> get _orderItems {
    final items = <Map<String, dynamic>>[];
    for (final order in _orders) {
      final rawItems = order['order_items'];
      if (rawItems is! List) continue;
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        items.add(Map<String, dynamic>.from(raw));
      }
    }
    return items;
  }

  double get _totalRevenue {
    return _orders.fold(
      0.0,
      (sum, o) => sum + ((o['total'] as num?)?.toDouble() ?? 0),
    );
  }

  int get _totalOrders => _orders.length;

  double get _averageTicket =>
      _totalOrders > 0 ? _totalRevenue / _totalOrders : 0;

  Map<String, double> get _channelDistribution {
    final counts = <String, int>{};
    for (final order in _orders) {
      final type = order['delivery_type']?.toString() ?? 'otro';
      counts[type] = (counts[type] ?? 0) + 1;
    }
    if (counts.isEmpty) return {};
    final total = counts.values.fold(0, (a, b) => a + b);
    return counts.map((key, value) => MapEntry(key, value / total));
  }

  double get _recurrentRate {
    if (_orders.isEmpty) return 0;
    final ids = <String?, int>{};
    for (final order in _orders) {
      final key =
          order['customer_id']?.toString() ??
          order['customer_phone']?.toString();
      ids[key] = (ids[key] ?? 0) + 1;
    }
    final recurrents = ids.values.where((c) => c >= 2).length;
    final uniqueCustomers = ids.length;
    return uniqueCustomers > 0 ? recurrents / uniqueCustomers : 0;
  }

  /// Monto vendido por método de pago (`efectivo`, `transferencia`, ...).
  Map<String, double> get _paymentDistribution {
    final totals = <String, double>{};
    for (final order in _orders) {
      final method = order['payment_method']?.toString() ?? 'otro';
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      totals[method] = (totals[method] ?? 0) + total;
    }
    return totals;
  }

  /// Ventas agrupadas por `products.category`.
  List<_CategorySummary> get _categorySales {
    final map = <String, _CategorySummary>{};
    for (final item in _orderItems) {
      final product = item['products'];
      if (product is! Map) continue;
      final rawCategory = product['category']?.toString().trim() ?? '';
      final category = rawCategory.isEmpty ? 'Sin categoría' : rawCategory;
      final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
      final unitPrice = (item['unit_price'] as num?)?.toDouble() ?? 0;
      final existing = map[category];
      if (existing == null) {
        map[category] = _CategorySummary(
          category: category,
          quantity: quantity,
          revenue: quantity * unitPrice,
        );
      } else {
        map[category] = existing.copyWith(
          quantity: existing.quantity + quantity,
          revenue: existing.revenue + quantity * unitPrice,
        );
      }
    }
    final list = map.values.toList()
      ..sort((a, b) => b.revenue.compareTo(a.revenue));
    return list;
  }

  String _customerName(Map<String, dynamic> order) {
    final customerId = order['customer_id']?.toString();
    final phone = order['customer_phone']?.toString();
    if (customerId != null) {
      final profile = _profiles.firstWhere(
        (p) => p['id']?.toString() == customerId,
        orElse: () => <String, dynamic>{},
      );
      final name = profile['full_name']?.toString().trim();
      if (name != null && name.isNotEmpty) return name;
    }
    if (phone != null && phone.isNotEmpty) return phone;
    return 'Invitado';
  }

  List<_CustomerSummary> get _topCustomers {
    final map = <String?, _CustomerSummary>{};
    for (final order in _orders) {
      final key =
          order['customer_id']?.toString() ??
          order['customer_phone']?.toString();
      final existing = map[key];
      final name = _customerName(order);
      final phone = order['customer_phone']?.toString() ?? '';
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      if (existing == null) {
        map[key] = _CustomerSummary(
          name: name,
          phone: phone,
          orders: 1,
          total: total,
        );
      } else {
        map[key] = existing.copyWith(
          orders: existing.orders + 1,
          total: existing.total + total,
        );
      }
    }
    final list = map.values.toList()
      ..sort((a, b) => b.total.compareTo(a.total));
    return list.take(10).toList();
  }

  List<_ProductSummary> get _productSales {
    final map = <String, _ProductSummary>{};

    // Sumar ventas reales.
    for (final item in _orderItems) {
      final product = item['products'];
      if (product is! Map) continue;
      final id = product['id']?.toString() ?? '';
      final name = product['name']?.toString() ?? 'Producto';
      final category = product['category']?.toString() ?? '';
      final quantity = (item['quantity'] as num?)?.toInt() ?? 1;
      final unitPrice = (item['unit_price'] as num?)?.toDouble() ?? 0;
      final existing = map[id];
      if (existing == null) {
        map[id] = _ProductSummary(
          id: id,
          name: name,
          category: category,
          quantity: quantity,
          revenue: quantity * unitPrice,
        );
      } else {
        map[id] = existing.copyWith(
          quantity: existing.quantity + quantity,
          revenue: existing.revenue + quantity * unitPrice,
        );
      }
    }

    // Incluir productos activos sin ventas para detectar baja rotación.
    for (final product in _products) {
      final id = product['id']?.toString() ?? '';
      if (id.isEmpty || map.containsKey(id)) continue;
      final isAvailable = product['is_available'] as bool? ?? true;
      if (!isAvailable) continue;
      map[id] = _ProductSummary(
        id: id,
        name: product['name']?.toString() ?? 'Producto',
        category: product['category']?.toString() ?? '',
        quantity: 0,
        revenue: 0,
      );
    }

    return map.values.toList();
  }

  List<_ProductSummary> get _top5Products {
    final list = _productSales.where((p) => p.quantity > 0).toList()
      ..sort((a, b) => b.quantity.compareTo(a.quantity));
    return list.take(5).toList();
  }

  List<_ProductSummary> get _bottom5Products {
    final list = _productSales.toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    return list.take(5).toList();
  }

  Map<int, _HourSummary> get _hourlyDistribution {
    final map = <int, _HourSummary>{};
    for (final order in _orders) {
      final date = _parseLocal(order['created_at']);
      if (date == null) continue;
      final hour = date.hour;
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      map[hour] = _HourSummary(
        hour: hour,
        orders: (map[hour]?.orders ?? 0) + 1,
        revenue: (map[hour]?.revenue ?? 0) + total,
      );
    }
    return map;
  }

  Map<int, _DaySummary> get _dailyDistribution {
    final map = <int, _DaySummary>{};
    for (var i = 1; i <= 7; i++) {
      map[i] = _DaySummary(dayIndex: i, orders: 0, revenue: 0);
    }
    for (final order in _orders) {
      final date = _parseLocal(order['created_at']);
      if (date == null) continue;
      final day = date.weekday;
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      map[day] = _DaySummary(
        dayIndex: day,
        orders: (map[day]?.orders ?? 0) + 1,
        revenue: (map[day]?.revenue ?? 0) + total,
      );
    }
    return map;
  }

  List<_ExtraSummary> get _topExtras {
    final map = <String, int>{};
    for (final item in _orderItems) {
      final notes = item['notes']?.toString() ?? '';
      final upper = notes.toUpperCase();
      const prefix = 'CON EXTRA:';
      final idx = upper.indexOf(prefix);
      if (idx == -1) continue;
      final raw = notes.substring(idx + prefix.length).trim();
      // Tomar solo la parte antes de "->" o "|" para limpiar precios.
      final cleaned = raw
          .split(RegExp(r'[|]'))
          .first
          .replaceAll(RegExp(r'->.*'), '')
          .trim();
      if (cleaned.isNotEmpty) {
        map[cleaned] =
            (map[cleaned] ?? 0) + ((item['quantity'] as num?)?.toInt() ?? 1);
      }
    }
    final list =
        map.entries
            .map((e) => _ExtraSummary(name: e.key, count: e.value))
            .toList()
          ..sort((a, b) => b.count.compareTo(a.count));
    return list.take(5).toList();
  }

  double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  /// Agrupa los domicilios por sector (~110-250 m) redondeando a 3 decimales.
  List<_ZoneSummary> get _deliveryZones {
    final accumulators = <String, _ZoneAccumulator>{};

    for (final order in _orders) {
      if (order['delivery_type']?.toString() != 'domicilio') continue;
      final lat = _toDouble(order['delivery_latitude']);
      final lng = _toDouble(order['delivery_longitude']);
      if (lat == null || lng == null) continue;
      if (lat == 0 && lng == 0) continue;

      final key = '${lat.toStringAsFixed(3)}_${lng.toStringAsFixed(3)}';
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      (accumulators[key] ??= _ZoneAccumulator()).add(lat, lng, total);
    }

    final zones =
        accumulators.entries
            .map((entry) => entry.value.toSummary(entry.key))
            .toList()
          ..sort((a, b) {
            final byOrders = b.orders.compareTo(a.orders);
            return byOrders != 0 ? byOrders : b.revenue.compareTo(a.revenue);
          });
    return zones;
  }

  String _sectorFallback(_ZoneSummary zone) {
    return _sectorText(zone.latitude, zone.longitude);
  }

  String _zoneLabel(_ZoneSummary zone) {
    final cached = _zoneLabels[zone.key];
    if (cached != null && cached.isNotEmpty) return cached;
    return _sectorFallback(zone);
  }

  /// Intenta etiquetar el Top 5 de zonas con Nominatim (OpenStreetMap).
  ///
  /// Las etiquetas se guardan en memoria por sector para no repetir llamadas.
  /// Si no hay internet o la consulta falla se conserva el texto de respaldo.
  Future<void> _loadZoneLabels() async {
    final topZones = _deliveryZones.take(5).toList();
    if (topZones.isEmpty) return;

    final pending = <_ZoneSummary>[];
    for (final zone in topZones) {
      if (_zoneLabels.containsKey(zone.key)) continue;
      _zoneLabels[zone.key] = _sectorFallback(zone);
      pending.add(zone);
    }
    if (pending.isEmpty) return;

    if (mounted) setState(() {});

    for (var i = 0; i < pending.length; i++) {
      final zone = pending[i];
      final label = await _fetchZoneLabel(zone);
      if (!mounted) return;
      if (label != null && label.isNotEmpty) {
        setState(() => _zoneLabels[zone.key] = label);
      }
      // Respetar el límite de 1 solicitud por segundo de Nominatim.
      if (i < pending.length - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 1100));
      }
    }
  }

  Future<String?> _fetchZoneLabel(_ZoneSummary zone) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': zone.latitude.toStringAsFixed(6),
        'lon': zone.longitude.toStringAsFixed(6),
        'zoom': '17',
        'addressdetails': '1',
        'accept-language': 'es',
      });

      final response = await http
          .get(
            uri,
            headers: const {
              'User-Agent': 'KotemalApp/1.0',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;

      final address = decoded['address'];
      if (address is Map) {
        final parts = <String>[];
        for (final field in const [
          'road',
          'pedestrian',
          'neighbourhood',
          'suburb',
          'hamlet',
          'village',
          'town',
          'city',
          'municipality',
          'county',
        ]) {
          final value = address[field]?.toString().trim();
          if (value == null || value.isEmpty) continue;
          if (parts.contains(value)) continue;
          parts.add(value);
        }
        if (parts.isNotEmpty) return parts.take(3).join(', ');
      }

      final display = decoded['display_name']?.toString().trim();
      if (display != null && display.isNotEmpty) {
        return display.split(',').take(3).join(',').trim();
      }
    } catch (_) {
      // Sin conexión o respuesta inválida: se usa el texto de respaldo.
    }
    return null;
  }

  Future<void> _openZoneInMaps(_ZoneSummary zone) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query='
      '${zone.latitude.toStringAsFixed(6)},${zone.longitude.toStringAsFixed(6)}',
    );
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      AppNotifications.show(
        context,
        'No se pudo abrir el mapa.',
        type: AppMessageType.error,
      );
    }
  }

  String _hourLabel(int hour) {
    final suffix = hour >= 12 ? 'PM' : 'AM';
    final display = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
    return '$display:00 $suffix';
  }

  String _dayLabel(int index) {
    const days = [
      'Lunes',
      'Martes',
      'Miércoles',
      'Jueves',
      'Viernes',
      'Sábado',
      'Domingo',
    ];
    return days[index - 1];
  }

  Widget _medal(int index) {
    if (index == 0) {
      return const Icon(Icons.emoji_events, color: Colors.amber, size: 20);
    }
    if (index == 1) {
      return const Icon(Icons.emoji_events, color: Colors.grey, size: 20);
    }
    if (index == 2) {
      return const Icon(Icons.emoji_events, color: Color(0xFFCD7F32), size: 20);
    }
    return CircleAvatar(
      radius: 10,
      backgroundColor: Colors.grey.shade200,
      child: Text(
        '${index + 1}',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: Colors.grey.shade700,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F9),
      appBar: AppBar(
        title: const Text('Estadísticas y Análisis'),
        backgroundColor: const Color(0xFFF7F7F9),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.black87),
        titleTextStyle: const TextStyle(
          color: Colors.black87,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
        actions: [
          IconButton(
            tooltip: 'Compartir estadísticas',
            icon: const Icon(Icons.share),
            onPressed: _orders.isEmpty ? null : _showShareOptions,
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

  void _showShareOptions() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Compartir estadísticas',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.deepPurple.withValues(alpha: 0.12),
                  child: const Icon(
                    Icons.collections,
                    color: Colors.deepPurple,
                  ),
                ),
                title: const Text('Compartir TODAS las gráficas'),
                subtitle: const Text('9 imágenes separadas en un solo envío'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _shareCharts(_chartDescriptors);
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: Colors.teal.withValues(alpha: 0.12),
                  child: const Icon(Icons.checklist, color: Colors.teal),
                ),
                title: const Text('Elegir qué gráficas enviar'),
                subtitle: const Text(
                  'Marca las tarjetas con casillas de verificación',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showChartSelection();
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: const Color(
                    0xFF25D366,
                  ).withValues(alpha: 0.15),
                  child: const Icon(Icons.chat, color: Color(0xFF128C7E)),
                ),
                title: const Text('Enviar resumen en texto por WhatsApp'),
                subtitle: const Text('Reporte completo en texto'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _shareAnalyticsWhatsApp();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  List<_ChartDescriptor> get _chartDescriptors => [
    _ChartDescriptor(
      id: 'resumen',
      title: 'Resumen Ejecutivo y Distribución por Canal',
      fileName: '01_resumen_kotemal.png',
      key: _summaryKey,
    ),
    _ChartDescriptor(
      id: 'pagos_categorias',
      title: 'Métodos de Pago y Ventas por Categoría',
      fileName: '02_pagos_categorias.png',
      key: _paymentsKey,
    ),
    _ChartDescriptor(
      id: 'top_clientes',
      title: 'Top 10 Clientes que Más Consumen',
      fileName: '03_top_clientes.png',
      key: _topCustomersKey,
    ),
    _ChartDescriptor(
      id: 'mas_consumidos',
      title: 'Platillos Más Consumidos (Top 5)',
      fileName: '04_mas_consumidos.png',
      key: _topProductsKey,
    ),
    _ChartDescriptor(
      id: 'menos_consumidos',
      title: 'Platillos Menos Consumidos (Top 5)',
      fileName: '05_menos_consumidos.png',
      key: _bottomProductsKey,
    ),
    _ChartDescriptor(
      id: 'horas_pico',
      title: 'Horas Pico y Horas Bajas',
      fileName: '06_horas_pico.png',
      key: _hourlyKey,
    ),
    _ChartDescriptor(
      id: 'dias_semana',
      title: 'Rendimiento por Día de la Semana',
      fileName: '07_dias_semana.png',
      key: _dailyKey,
    ),
    _ChartDescriptor(
      id: 'top_extras',
      title: 'Top Extras Más Pedidos',
      fileName: '08_top_extras.png',
      key: _extrasKey,
    ),
    _ChartDescriptor(
      id: 'zonas_domicilio',
      title: 'Zonas / Lugares que Más Piden (Domicilio)',
      fileName: '09_zonas_domicilio.png',
      key: _zonesKey,
    ),
  ];

  Future<void> _showChartSelection() async {
    final descriptors = _chartDescriptors;
    final selected = <String>{
      for (final descriptor in descriptors) descriptor.id,
    };

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.82,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(
                        'Elegir gráficas para compartir',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        children: descriptors.map((descriptor) {
                          return CheckboxListTile(
                            value: selected.contains(descriptor.id),
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              descriptor.title,
                              style: const TextStyle(fontSize: 13),
                            ),
                            onChanged: (value) {
                              setSheetState(() {
                                if (value == true) {
                                  selected.add(descriptor.id);
                                } else {
                                  selected.remove(descriptor.id);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: selected.isEmpty
                              ? null
                              : () {
                                  final charts = descriptors
                                      .where((d) => selected.contains(d.id))
                                      .toList();
                                  Navigator.pop(sheetContext);
                                  _shareCharts(charts);
                                },
                          icon: const Icon(Icons.share),
                          label: Text(
                            'Compartir ${selected.length} '
                            'gráfica${selected.length == 1 ? '' : 's'}',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _shareCharts(List<_ChartDescriptor> charts) async {
    if (charts.isEmpty) return;

    var dialogVisible = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ShareProgressDialog(),
    ).whenComplete(() => dialogVisible = false);

    try {
      // Asegurar que los RepaintBoundary estén montados y pintados.
      await WidgetsBinding.instance.endOfFrame;

      final files = <XFile>[];
      for (final chart in charts) {
        final file = await _renderChart(chart);
        if (file != null) files.add(file);
      }

      if (!mounted) return;
      if (files.isEmpty) {
        throw Exception('No se pudieron generar las imágenes.');
      }

      if (dialogVisible) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogVisible = false;
      }

      final text = charts.length == 1
          ? '📊 ${charts.first.title} — K\'OTEMAL ($_selectedRange)'
          : '📊 Reporte Gráfico K\'OTEMAL ($_selectedRange)';

      await SharePlus.instance.share(
        ShareParams(
          files: files,
          fileNameOverrides: [for (final file in files) file.name],
          text: text,
          subject: 'Estadísticas K\'OTEMAL',
          title: 'Estadísticas K\'OTEMAL',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      if (dialogVisible) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      AppNotifications.show(
        context,
        'No se pudieron compartir las gráficas: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<XFile?> _renderChart(_ChartDescriptor chart) async {
    final renderObject = chart.key.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return null;

    if (renderObject.debugNeedsPaint) {
      await WidgetsBinding.instance.endOfFrame;
    }

    final image = await renderObject.toImage(pixelRatio: 2.5);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = byteData?.buffer.asUint8List();
      if (bytes == null) return null;
      return createShareImageFile(
        bytes: bytes,
        fileName: chart.fileName,
        mimeType: 'image/png',
      );
    } finally {
      image.dispose();
    }
  }

  String _buildWhatsAppSummary() {
    final buffer = StringBuffer()
      ..writeln('*📈 ESTADÍSTICAS K\'OTEMAL ($_selectedRange)*')
      ..writeln()
      ..writeln('*💰 Total vendido:* ${Formatters.currency(_totalRevenue)}')
      ..writeln('*🧾 Órdenes entregadas:* $_totalOrders')
      ..writeln(
        '*🎟️ Ticket promedio:* ${Formatters.currency(_averageTicket)}',
      );

    final channels = _channelDistribution.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (channels.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('*🚚 Distribución por modalidad*');
      for (final entry in channels) {
        buffer.writeln(
          '• ${_channelLabel(entry.key)}: ${(entry.value * 100).toStringAsFixed(0)}%',
        );
      }
    }

    final payments = _paymentDistribution.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (payments.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('*💳 Métodos de pago*');
      for (final entry in payments) {
        buffer.writeln(
          '• ${_paymentLabelOf(entry.key)}: ${Formatters.currency(entry.value)}',
        );
      }
    }

    final categories = _categorySales.take(3).toList();
    if (categories.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('*🍱 Top categorías*');
      for (final category in categories) {
        buffer.writeln(
          '• ${category.category}: ${Formatters.currency(category.revenue)}',
        );
      }
    }

    final topProducts = _top5Products.take(3).toList();
    if (topProducts.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('*🍽️ Top 3 platillos*');
      for (var i = 0; i < topProducts.length; i++) {
        final product = topProducts[i];
        buffer.writeln(
          '${i + 1}. ${product.name} — ${product.quantity} uds '
          '(${Formatters.currency(product.revenue)})',
        );
      }
    }

    final hourly = _hourlyDistribution;
    if (hourly.isNotEmpty) {
      final peak = hourly.values.reduce((a, b) => a.orders >= b.orders ? a : b);
      buffer
        ..writeln()
        ..writeln(
          '*⏰ Hora pico:* ${_hourLabel(peak.hour)} '
          '(${peak.orders} pedido${peak.orders == 1 ? '' : 's'})',
        );
    }

    final days = _dailyDistribution.values.where((d) => d.orders > 0).toList()
      ..sort((a, b) => b.orders.compareTo(a.orders));
    if (days.isNotEmpty) {
      final best = days.first;
      buffer.writeln(
        '*📅 Mejor día:* ${_dayLabel(best.dayIndex)} '
        '(${best.orders} pedidos · ${Formatters.currency(best.revenue)})',
      );
    }

    final zones = _deliveryZones;
    if (zones.isNotEmpty) {
      final topZone = zones.first;
      buffer.writeln(
        '*📍 Zona más pedida:* ${_zoneLabel(topZone)} '
        '(${topZone.orders} pedido${topZone.orders == 1 ? '' : 's'} · '
        '${Formatters.currency(topZone.revenue)})',
      );
    } else {
      buffer.writeln('*📍 Zona más pedida:* Sin domicilios geolocalizados');
    }

    buffer
      ..writeln()
      ..writeln('_Generado por K\'OTEMAL_');

    return buffer.toString();
  }

  Future<void> _shareAnalyticsWhatsApp() async {
    final uri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(_buildWhatsAppSummary())}',
    );
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception('No se pudo abrir WhatsApp.');
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo abrir WhatsApp: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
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
              'Error al cargar estadísticas: $_error',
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
    final topCustomers = _topCustomers;
    final topProducts = _top5Products;
    final bottomProducts = _bottom5Products;
    final hourly = _hourlyDistribution;
    final daily = _dailyDistribution;
    final extras = _topExtras;
    final channel = _channelDistribution;
    final zones = _deliveryZones;
    final payments = _paymentDistribution;
    final categories = _categorySales;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _buildRangeSelector(),
            const SizedBox(height: 20),
            _buildShareableCard(
              chartKey: _summaryKey,
              chartId: 'resumen',
              child: _buildSummaryContent(channel),
            ),
            _buildShareableCard(
              chartKey: _paymentsKey,
              chartId: 'pagos_categorias',
              child: _buildPaymentsAndCategoriesContent(payments, categories),
            ),
            _buildShareableCard(
              chartKey: _topCustomersKey,
              chartId: 'top_clientes',
              child: _buildTopCustomersCard(topCustomers),
            ),
            _buildShareableCard(
              chartKey: _topProductsKey,
              chartId: 'mas_consumidos',
              child: _buildProductRankingCard(topProducts, isTop: true),
            ),
            _buildShareableCard(
              chartKey: _bottomProductsKey,
              chartId: 'menos_consumidos',
              child: _buildProductRankingCard(bottomProducts, isTop: false),
            ),
            _buildShareableCard(
              chartKey: _hourlyKey,
              chartId: 'horas_pico',
              child: _buildHourlyCard(hourly),
            ),
            _buildShareableCard(
              chartKey: _dailyKey,
              chartId: 'dias_semana',
              child: _buildDailyCard(daily),
            ),
            _buildShareableCard(
              chartKey: _extrasKey,
              chartId: 'top_extras',
              child: _buildExtrasCard(extras),
            ),
            _buildShareableCard(
              chartKey: _zonesKey,
              chartId: 'zonas_domicilio',
              child: _buildZonesCard(zones),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildShareableCard({
    required GlobalKey chartKey,
    required String chartId,
    required Widget child,
  }) {
    final descriptor = _chartDescriptors.firstWhere(
      (chart) => chart.id == chartId,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _ShareableChartCard(
        repaintKey: chartKey,
        title: descriptor.title,
        period: _selectedRange,
        onShare: () => _shareCharts([descriptor]),
        child: child,
      ),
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
                _loadData();
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildSummaryContent(Map<String, double> channel) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _KpiCard(
                  label: 'Total Vendido',
                  value: Formatters.currency(_totalRevenue),
                  icon: Icons.attach_money,
                  color: Colors.green,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _KpiCard(
                  label: 'Órdenes Entregadas',
                  value: '$_totalOrders',
                  icon: Icons.receipt_long,
                  color: Colors.deepPurple,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _KpiCard(
                  label: 'Ticket Promedio',
                  value: Formatters.currency(_averageTicket),
                  icon: Icons.trending_up,
                  color: Colors.teal,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _KpiCard(
                  label: 'Clientes Recurrentes',
                  value: '${(_recurrentRate * 100).toStringAsFixed(0)}%',
                  icon: Icons.repeat,
                  color: Colors.orange,
                ),
              ),
            ],
          ),
          if (channel.isNotEmpty) ...[
            const SizedBox(height: 18),
            _buildChannelDistribution(channel),
          ],
        ],
      ),
    );
  }

  Widget _buildChannelDistribution(Map<String, double> channel) {
    final entries = channel.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Distribución por Canal',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        ...entries.map((entry) {
          final percent = entry.value * 100;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: _channelColor(entry.key),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _channelLabel(entry.key),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(
                      '${percent.toStringAsFixed(0)}%',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: entry.value,
                    minHeight: 8,
                    backgroundColor: Colors.grey.shade200,
                    valueColor: AlwaysStoppedAnimation(
                      _channelColor(entry.key),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildPaymentsAndCategoriesContent(
    Map<String, double> payments,
    List<_CategorySummary> categories,
  ) {
    // Mostrar siempre Efectivo y Transferencia para comparar ambos métodos.
    final paymentTotals = Map<String, double>.from(payments);
    paymentTotals.putIfAbsent('efectivo', () => 0);
    paymentTotals.putIfAbsent('transferencia', () => 0);

    final paymentEntries = paymentTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxPayment = paymentEntries.isEmpty
        ? 0.0
        : paymentEntries.first.value;
    final maxCategory = categories.isEmpty ? 0.0 : categories.first.revenue;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Métodos de Pago',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          ...paymentEntries.map((entry) {
            final isCash = entry.key == 'efectivo';
            return _MetricBar(
              label: _paymentLabelOf(entry.key),
              value: Formatters.currency(entry.value),
              progress: maxPayment > 0 ? entry.value / maxPayment : 0,
              color: isCash ? Colors.green : Colors.blue,
              icon: isCash
                  ? Icons.payments_outlined
                  : Icons.account_balance_outlined,
            );
          }),
          const Divider(height: 28),
          const Text(
            'Ventas por Categoría',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          if (categories.isEmpty)
            Text(
              'No hay ventas por categoría en este período.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            )
          else
            ...categories.map((category) {
              return _MetricBar(
                label: category.category,
                value:
                    '${category.quantity} uds · '
                    '${Formatters.currency(category.revenue)}',
                progress: maxCategory > 0 ? category.revenue / maxCategory : 0,
                color: Colors.deepPurple,
                icon: Icons.category_outlined,
              );
            }),
        ],
      ),
    );
  }

  Widget _buildZonesCard(List<_ZoneSummary> zones) {
    if (zones.isEmpty) {
      return _EmptyCard(
        message:
            'No hay pedidos a domicilio con ubicación registrada en este período.',
      );
    }

    final topZones = zones.take(5).toList();
    final maxOrders = topZones.first.orders;
    final totalDeliveries = zones.fold(0, (sum, zone) => sum + zone.orders);

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.place_outlined,
                  size: 18,
                  color: Colors.green.shade700,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$totalDeliveries domicilio${totalDeliveries == 1 ? '' : 's'} '
                    'geolocalizado${totalDeliveries == 1 ? '' : 's'}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...topZones.asMap().entries.map((entry) {
              final index = entry.key;
              final zone = entry.value;
              final progress = maxOrders > 0 ? zone.orders / maxOrders : 0.0;
              final label = _zoneLabel(zone);

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 12,
                          backgroundColor: Colors.green.shade50,
                          child: Text(
                            '${index + 1}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${zone.orders} pedido${zone.orders == 1 ? '' : 's'} · '
                                '${Formatters.currency(zone.revenue)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Ver en Google Maps',
                          visualDensity: VisualDensity.compact,
                          iconSize: 20,
                          color: Colors.green.shade700,
                          icon: const Icon(Icons.map_outlined),
                          onPressed: () => _openZoneInMaps(zone),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress.toDouble(),
                        minHeight: 8,
                        backgroundColor: Colors.grey.shade200,
                        valueColor: AlwaysStoppedAnimation(
                          Colors.green.shade400,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildTopCustomersCard(List<_CustomerSummary> customers) {
    if (customers.isEmpty) {
      return _EmptyCard(message: 'No hay clientes en este período.');
    }

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: customers.asMap().entries.map((entry) {
            final index = entry.key;
            final customer = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  _medal(index),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          customer.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          '${customer.orders} pedido${customer.orders == 1 ? '' : 's'}',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    Formatters.currency(customer.total),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Colors.green,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildProductRankingCard(
    List<_ProductSummary> products, {
    required bool isTop,
  }) {
    if (products.isEmpty) {
      return _EmptyCard(message: 'No hay datos de platillos en este período.');
    }

    final maxQuantity = products
        .map((p) => p.quantity)
        .fold(0, (a, b) => a > b ? a : b);

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: products.asMap().entries.map((entry) {
            final index = entry.key;
            final product = entry.value;
            final progress = maxQuantity > 0
                ? product.quantity / maxQuantity
                : 0.0;

            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: isTop
                            ? Colors.green.shade50
                            : Colors.red.shade50,
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isTop
                                ? Colors.green.shade800
                                : Colors.red.shade700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          product.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      Text(
                        '${product.quantity} uds',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isTop ? Colors.green : Colors.red,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress.toDouble(),
                      minHeight: 8,
                      backgroundColor: Colors.grey.shade200,
                      valueColor: AlwaysStoppedAnimation(
                        isTop ? Colors.green.shade400 : Colors.red.shade300,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Total generado: ${Formatters.currency(product.revenue)}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildHourlyCard(Map<int, _HourSummary> hourly) {
    final sortedHours = hourly.values.toList()
      ..sort((a, b) => a.hour.compareTo(b.hour));

    if (sortedHours.isEmpty) {
      return _EmptyCard(message: 'No hay datos de horarios en este período.');
    }

    final peak = sortedHours.reduce((a, b) => a.orders > b.orders ? a : b);
    final lowest = sortedHours.reduce((a, b) => a.orders < b.orders ? a : b);
    final maxOrders = peak.orders;

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: sortedHours.map((hour) {
            final isPeak = hour.hour == peak.hour;
            final isLowest =
                hour.hour == lowest.hour && hour.orders < peak.orders;
            final progress = maxOrders > 0 ? hour.orders / maxOrders : 0.0;

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(
                      _hourLabel(hour.hour),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress.toDouble(),
                        minHeight: 10,
                        backgroundColor: Colors.grey.shade200,
                        valueColor: AlwaysStoppedAnimation(
                          isPeak
                              ? Colors.green.shade500
                              : isLowest
                              ? Colors.amber.shade500
                              : Colors.deepPurple.shade200,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${hour.orders}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (isPeak) ...[
                    const SizedBox(width: 4),
                    _Badge(text: 'Pico', color: Colors.green),
                  ] else if (isLowest) ...[
                    const SizedBox(width: 4),
                    _Badge(text: 'Bajo', color: Colors.amber.shade700),
                  ],
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildDailyCard(Map<int, _DaySummary> daily) {
    final sortedDays = List<_DaySummary>.generate(
      7,
      (i) =>
          daily[i + 1] ?? _DaySummary(dayIndex: i + 1, orders: 0, revenue: 0),
    );

    if (_orders.isEmpty) {
      return _EmptyCard(message: 'No hay datos por día en este período.');
    }

    final peak = sortedDays.reduce((a, b) => a.orders > b.orders ? a : b);
    final lowest = sortedDays.reduce((a, b) => a.orders < b.orders ? a : b);
    final maxOrders = peak.orders;

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: sortedDays.map((day) {
            final isPeak = day.dayIndex == peak.dayIndex;
            final isLowest =
                day.dayIndex == lowest.dayIndex && day.orders < peak.orders;
            final progress = maxOrders > 0 ? day.orders / maxOrders : 0.0;

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(
                      _dayLabel(day.dayIndex),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress.toDouble(),
                        minHeight: 10,
                        backgroundColor: Colors.grey.shade200,
                        valueColor: AlwaysStoppedAnimation(
                          isPeak
                              ? Colors.green.shade500
                              : isLowest
                              ? Colors.amber.shade500
                              : Colors.deepPurple.shade200,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${day.orders} ped.',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        Formatters.currency(day.revenue),
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                  if (isPeak) ...[
                    const SizedBox(width: 4),
                    _Badge(text: 'Mejor', color: Colors.green),
                  ] else if (isLowest) ...[
                    const SizedBox(width: 4),
                    _Badge(text: 'Bajo', color: Colors.amber.shade700),
                  ],
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildExtrasCard(List<_ExtraSummary> extras) {
    if (extras.isEmpty) {
      return _EmptyCard(message: 'No hay extras registrados en este período.');
    }

    final maxCount = extras.first.count;

    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: extras.asMap().entries.map((entry) {
            final index = entry.key;
            final extra = entry.value;
            final progress = maxCount > 0 ? extra.count / maxCount : 0.0;

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: Colors.deepPurple.shade50,
                    child: Text(
                      '${index + 1}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.deepPurple.shade800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          extra.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: progress.toDouble(),
                            minHeight: 6,
                            backgroundColor: Colors.grey.shade200,
                            valueColor: AlwaysStoppedAnimation(
                              Colors.deepPurple.shade300,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${extra.count}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _KpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFFFAF8F5),
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFEDE6DE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 10),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  final String message;

  const _EmptyCard({required this.message});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;

  const _Badge({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }
}

class _CustomerSummary {
  final String name;
  final String phone;
  final int orders;
  final double total;

  const _CustomerSummary({
    required this.name,
    required this.phone,
    required this.orders,
    required this.total,
  });

  _CustomerSummary copyWith({int? orders, double? total}) {
    return _CustomerSummary(
      name: name,
      phone: phone,
      orders: orders ?? this.orders,
      total: total ?? this.total,
    );
  }
}

class _ProductSummary {
  final String id;
  final String name;
  final String category;
  final int quantity;
  final double revenue;

  const _ProductSummary({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.revenue,
  });

  _ProductSummary copyWith({int? quantity, double? revenue}) {
    return _ProductSummary(
      id: id,
      name: name,
      category: category,
      quantity: quantity ?? this.quantity,
      revenue: revenue ?? this.revenue,
    );
  }
}

class _HourSummary {
  final int hour;
  final int orders;
  final double revenue;

  const _HourSummary({
    required this.hour,
    required this.orders,
    required this.revenue,
  });
}

class _DaySummary {
  final int dayIndex;
  final int orders;
  final double revenue;

  const _DaySummary({
    required this.dayIndex,
    required this.orders,
    required this.revenue,
  });
}

class _ExtraSummary {
  final String name;
  final int count;

  const _ExtraSummary({required this.name, required this.count});
}

String _channelLabel(String type) {
  switch (type) {
    case 'local':
      return 'En local';
    case 'para_llevar':
      return 'Para llevar';
    case 'domicilio':
      return 'Domicilio';
    default:
      return 'Otro';
  }
}

Color _channelColor(String type) {
  switch (type) {
    case 'local':
      return Colors.orange;
    case 'para_llevar':
      return Colors.blue;
    case 'domicilio':
      return Colors.green;
    default:
      return Colors.grey;
  }
}

String _sectorText(double latitude, double longitude) {
  return 'Sector (${latitude.toStringAsFixed(4)}, '
      '${longitude.toStringAsFixed(4)})';
}

class _ZoneAccumulator {
  int orders = 0;
  double revenue = 0;
  double _latSum = 0;
  double _lngSum = 0;

  void add(double latitude, double longitude, double total) {
    orders++;
    revenue += total;
    _latSum += latitude;
    _lngSum += longitude;
  }

  _ZoneSummary toSummary(String key) {
    return _ZoneSummary(
      key: key,
      latitude: orders == 0 ? 0 : _latSum / orders,
      longitude: orders == 0 ? 0 : _lngSum / orders,
      orders: orders,
      revenue: revenue,
    );
  }
}

class _ZoneSummary {
  final String key;
  final double latitude;
  final double longitude;
  final int orders;
  final double revenue;

  const _ZoneSummary({
    required this.key,
    required this.latitude,
    required this.longitude,
    required this.orders,
    required this.revenue,
  });
}

class _MetricBar extends StatelessWidget {
  final String label;
  final String value;
  final double progress;
  final Color color;
  final IconData icon;

  const _MetricBar({
    required this.label,
    required this.value,
    required this.progress,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.clamp(0, 1).toDouble(),
              minHeight: 8,
              backgroundColor: Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Contenedor de tarjeta con cabecera de marca y captura individual.
class _ShareableChartCard extends StatelessWidget {
  final GlobalKey repaintKey;
  final String title;
  final String period;
  final VoidCallback onShare;
  final Widget child;

  const _ShareableChartCard({
    required this.repaintKey,
    required this.title,
    required this.period,
    required this.onShare,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7E3EC)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          RepaintBoundary(
            key: repaintKey,
            child: ColoredBox(
              color: Colors.white,
              child: Theme(
                data: theme.copyWith(
                  cardTheme: const CardThemeData(
                    color: Colors.white,
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 52, 12),
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3ECE4),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'K',
                              style: TextStyle(
                                color: Color(0xFF4B2618),
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black87,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'K\'OTEMAL · $period',
                                  style: TextStyle(
                                    fontSize: 10,
                                    letterSpacing: 0.3,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    child,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 6,
            right: 4,
            child: IconButton(
              tooltip: 'Compartir esta gráfica',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              color: Colors.grey.shade600,
              icon: const Icon(Icons.ios_share),
              onPressed: onShare,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartDescriptor {
  final String id;
  final String title;
  final String fileName;
  final GlobalKey key;

  const _ChartDescriptor({
    required this.id,
    required this.title,
    required this.fileName,
    required this.key,
  });
}

class _ShareProgressDialog extends StatelessWidget {
  const _ShareProgressDialog();

  @override
  Widget build(BuildContext context) {
    return const Dialog(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 16),
            Flexible(child: Text('Generando imágenes…')),
          ],
        ),
      ),
    );
  }
}

class _CategorySummary {
  final String category;
  final int quantity;
  final double revenue;

  const _CategorySummary({
    required this.category,
    required this.quantity,
    required this.revenue,
  });

  _CategorySummary copyWith({int? quantity, double? revenue}) {
    return _CategorySummary(
      category: category,
      quantity: quantity ?? this.quantity,
      revenue: revenue ?? this.revenue,
    );
  }
}

String _paymentLabelOf(String method) {
  switch (method) {
    case 'efectivo':
      return 'Efectivo';
    case 'transferencia':
      return 'Transferencia';
    default:
      final cleaned = method.trim();
      if (cleaned.isEmpty || cleaned == 'otro') return 'Sin definir';
      return cleaned[0].toUpperCase() + cleaned.substring(1);
  }
}
