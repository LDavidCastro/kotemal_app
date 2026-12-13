import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/order_alert_service.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/alert_settings_sheet.dart';

class DriverOrdersScreen extends StatefulWidget {
  const DriverOrdersScreen({super.key, this.isAdmin = false});

  final bool isAdmin;

  @override
  State<DriverOrdersScreen> createState() => _DriverOrdersScreenState();
}

class _DriverOrdersScreenState extends State<DriverOrdersScreen> {
  final _supabase = Supabase.instance.client;
  // Estáticos: la transmisión sigue viva aunque se cierre/reconstruya esta pantalla.
  static StreamSubscription<Position>? _positionStream;
  static Set<int> _activeOrderIds = <int>{};
  bool _isStarting = false;
  // Descarta lecturas de GPS superpuestas mientras un update va en camino:
  // con red lenta se encolarían peticiones y se bloquearía la UI.
  bool _isSendingLocation = false;
  // Evita dobles toques rápidos en Entregado / Soltar / Tomar / Reactivar y
  // bloquea el re-sync del GPS mientras el pedido se está actualizando.
  bool _isUpdatingOrder = false;
  bool _isAdmin = false;
  String _historyFilter = 'Hoy';
  Map<String, String> _driverNames = <String, String>{};

  final Map<int, String> _lastKnownStatuses = <int, String>{};

  @override
  void initState() {
    super.initState();
    OrderAlertService.instance.init();
    _isAdmin = widget.isAdmin;
    _loadAdminRole();
    _loadDriverNames();
  }

  Future<void> _loadDriverNames() async {
    try {
      final res = await _supabase.from('profiles').select('id, full_name');
      if (!mounted) return;

      final names = <String, String>{};
      for (final row in (res as List).cast<Map<String, dynamic>>()) {
        final id = row['id']?.toString();
        final name = row['full_name']?.toString().trim();
        if (id != null && name != null && name.isNotEmpty) {
          names[id] = name;
        }
      }
      setState(() => _driverNames = names);
    } catch (e) {
      debugPrint('No se pudieron cargar los nombres de repartidores: $e');
    }
  }

  String _driverNameFor(dynamic driverId) {
    if (driverId == null) return 'Sin asignar';
    final name = _driverNames[driverId.toString()];
    if (name == null || name.trim().isEmpty) return 'Repartidor';
    return name.trim();
  }

  bool _matchesHistoryFilter(Map<String, dynamic> order) {
    if (_historyFilter == 'Todo') return true;

    final raw = order['updated_at'] ?? order['created_at'];
    if (raw == null) return false;
    final date = DateTime.tryParse(raw.toString())?.toLocal();
    if (date == null) return false;

    final now = DateTime.now();
    switch (_historyFilter) {
      case 'Hoy':
        return date.year == now.year &&
            date.month == now.month &&
            date.day == now.day;
      case 'Últimos 7 días':
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 7));
        return !date.isBefore(start);
      case 'Este mes':
        return date.year == now.year && date.month == now.month;
      default:
        return true;
    }
  }

  Future<void> _loadAdminRole() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      final res = await _supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _isAdmin = widget.isAdmin || (res?['role'] == 'admin');
        });
      }
    } catch (e) {
      debugPrint('Error consultando rol: $e');
    }
  }

  void _detectReadyForPickupAlerts(
    List<Map<String, dynamic>> orders,
    String? currentDriverId,
  ) {
    if (_isAdmin) return;

    for (final order in orders) {
      final id = order['id'];
      if (id is! int) continue;

      final statusRaw = (order['status'] ?? '').toString().trim().toLowerCase();
      final previousRaw = (_lastKnownStatuses[id] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      final driverId = order['delivery_driver_id'];
      final isMineOrUnassigned =
          driverId == null || driverId == currentDriverId;

      if (previousRaw.isNotEmpty &&
          previousRaw != 'listo' &&
          statusRaw == 'listo' &&
          isMineOrUnassigned) {
        final rawName = (order['customer_name'] ?? '').toString().trim();
        final customerName = rawName.isEmpty ? 'cliente sin nombre' : rawName;
        OrderAlertService.instance.announceCustom(
          message:
              '¡Orden número $id de $customerName está lista para recoger!',
        );
      }
    }

    _lastKnownStatuses.clear();
    for (final order in orders) {
      final id = order['id'];
      if (id is int) {
        _lastKnownStatuses[id] = (order['status'] ?? '').toString();
      }
    }
  }

  bool _isToday(Map<String, dynamic> order) {
    final raw = order['updated_at'] ?? order['created_at'];
    if (raw == null) return false;
    final parsed = DateTime.tryParse(raw.toString())?.toLocal();
    if (parsed == null) return false;
    final now = DateTime.now();
    return parsed.year == now.year &&
        parsed.month == now.month &&
        parsed.day == now.day;
  }

  void _showNotification(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }

  Future<void> _pushPosition(Position position) async {
    final activeIds = _activeOrderIds.toList();
    if (activeIds.isEmpty) return;

    // Ya hay un update en curso: se descarta esta lectura para no encolar
    // peticiones si la red está lenta.
    if (_isSendingLocation) return;

    _isSendingLocation = true;
    try {
      debugPrint(
        'REPARTIDOR GPS -> Lat: ${position.latitude}, '
        'Lng: ${position.longitude}, pedidos: $activeIds',
      );
      await Supabase.instance.client
          .from('orders')
          .update({
            'driver_latitude': position.latitude,
            'driver_longitude': position.longitude,
          })
          .inFilter('id', activeIds);
    } catch (e) {
      debugPrint('Error enviando GPS a Supabase: $e');
    } finally {
      _isSendingLocation = false;
    }
  }

  /// Solicitudes adicionales que no deben retrasar el arranque del GPS cuando
  /// los permisos críticos ya están concedidos.
  Future<void> _requestTrackingExtras() async {
    try {
      // Android 13+: sin este permiso la notificación del servicio no se muestra.
      await Permission.notification.request();

      // Evita que el ahorro de batería mate la transmisión con la pantalla apagada.
      if (!await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    } catch (e) {
      debugPrint('No se pudieron solicitar permisos adicionales: $e');
    }
  }

  Future<bool> _ensureTrackingPermissions() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      _showNotification(
        'Activa el GPS del teléfono para compartir tu ubicación.',
        type: AppMessageType.warning,
      );
      await Geolocator.openLocationSettings();
      return false;
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied) {
      _showNotification(
        'Se necesita el permiso de ubicación para repartir.',
        type: AppMessageType.warning,
      );
      return false;
    }
    if (perm == LocationPermission.deniedForever) {
      _showNotification(
        'Permiso de ubicación bloqueado. Actívalo en Ajustes de la app.',
        type: AppMessageType.warning,
      );
      await Geolocator.openAppSettings();
      return false;
    }

    // No se espera: si ya se concedió, estos diálogos no deben retener el frame.
    unawaited(_requestTrackingExtras());
    return true;
  }

  /// Obtiene una posición puntual acotada a 5 s: nunca puede colgar el hilo
  /// de UI aunque el GPS del equipo no responda.
  Future<void> _pushCurrentPosition() async {
    try {
      final current = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 5),
      ).timeout(const Duration(seconds: 5));
      await _pushPosition(current);
    } catch (e) {
      debugPrint('No se pudo obtener la posición actual: $e');
    }
  }

  /// [silent] prohíbe cualquier diálogo del sistema: solo se consulta el
  /// permiso con `checkPermission()`; si falta, no se abre el stream.
  Future<void> _startSharingLocation(
    Set<int> orderIds, {
    bool silent = false,
  }) async {
    if (orderIds.isEmpty) {
      await _stopSharingLocation();
      return;
    }

    final alreadyStreaming = _positionStream != null;
    final sameOrders = setEquals(_activeOrderIds, orderIds);
    final previousOrders = {..._activeOrderIds};

    // Ya se está transmitiendo para exactamente estos pedidos: reiniciar el
    // stream vuelve a levantar el servicio nativo y congela la UI.
    if (alreadyStreaming && sameOrders) return;

    _activeOrderIds = {...orderIds};

    // Solo se agregaron destinos: no se reinicia el servicio nativo, basta
    // con enviar una posición inmediata para los nuevos pedidos.
    if (alreadyStreaming && orderIds.containsAll(previousOrders)) {
      await _pushCurrentPosition();
      if (mounted) setState(() {});
      return;
    }

    if (_isStarting) return;
    _isStarting = true;
    try {
      // Cancela primero cualquier suscripción previa antes de abrir otra.
      try {
        await _positionStream?.cancel();
      } catch (e) {
        debugPrint('Error cancelando stream GPS previo: $e');
      }
      _positionStream = null;

      // Verificación de permisos: en modo silencioso solo consulta, jamás
      // abre diálogos de permisos ni de optimización de batería.
      final permission = await Geolocator.checkPermission();
      final permissionGranted =
          permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!permissionGranted || !serviceEnabled) {
        if (silent) return;
        if (!await _ensureTrackingPermissions()) return;
      } else if (!silent) {
        // No se espera: estos diálogos no deben retener el frame.
        unawaited(_requestTrackingExtras());
      }

      late LocationSettings locationSettings;

      if (defaultTargetPlatform == TargetPlatform.android) {
        locationSettings = AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
          intervalDuration: const Duration(seconds: 5),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationText:
                "Transmitiendo ruta de entrega en tiempo real al cliente",
            notificationTitle: "K'OTEMAL Reparto Activo",
            enableWakeLock: true,
            setOngoing: true,
            notificationIcon: AndroidResource(
              name: 'ic_launcher',
              defType: 'mipmap',
            ),
          ),
        );
      } else {
        locationSettings = const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        );
      }

      _positionStream =
          Geolocator.getPositionStream(
            locationSettings: locationSettings,
          ).listen(
            _pushPosition,
            onError: (Object e) => debugPrint('Error en stream GPS: $e'),
            cancelOnError: false,
          );

      // Envía una posición inmediata para que los clientes vean al repartidor ya.
      // No se espera: el stream y el foreground service ya están activos.
      unawaited(_pushCurrentPosition());

      if (mounted) {
        setState(() {});
        AppNotifications.show(
          context,
          'Compartiendo ubicación (funciona con pantalla apagada) ✓',
          type: AppMessageType.success,
        );
      }
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _stopSharingLocation() async {
    final hadStream = _positionStream != null;
    final hadOrders = _activeOrderIds.isNotEmpty;
    try {
      await _positionStream?.cancel();
    } catch (e) {
      debugPrint('Error cancelando stream GPS: $e');
    } finally {
      _positionStream = null;
      _activeOrderIds.clear();
    }
    if ((hadStream || hadOrders) && mounted) setState(() {});
  }

  /// Quita el pedido de la transmisión. La cancelación del stream nativo se
  /// lanza en segundo plano: esperarla puede bloquear el frame completo.
  Future<void> _removeActiveOrder(int orderId) async {
    _activeOrderIds.remove(orderId);
    if (_activeOrderIds.isEmpty) {
      unawaited(_stopSharingLocation());
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _claimOrder(int orderId) async {
    if (_isUpdatingOrder) return;
    _isUpdatingOrder = true;
    try {
      final driverId = _supabase.auth.currentUser?.id;
      if (driverId == null) return;

      try {
        await _supabase
            .from('orders')
            .update({'delivery_driver_id': driverId})
            .eq('id', orderId);

        _showNotification(
          'Pedido apartado. Ya aparece en verde en tu lista.',
          type: AppMessageType.success,
        );
      } catch (e) {
        _showNotification(
          'Error al tomar pedido: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      _isUpdatingOrder = false;
    }
  }

  Future<void> _startDelivery(int orderId) async {
    if (_isUpdatingOrder) return;
    _isUpdatingOrder = true;
    try {
      final driverId = _supabase.auth.currentUser?.id;
      if (driverId == null) return;

      try {
        await _supabase
            .from('orders')
            .update({'delivery_driver_id': driverId, 'status': 'en camino'})
            .eq('id', orderId);

        // Deja que el frame actual se pinte antes de tocar canales nativos
        // (GPS / Foreground Service) y de cambiar de pestaña.
        await Future<void>.delayed(const Duration(milliseconds: 80));
        if (!mounted) return;

        await _startSharingLocation({..._activeOrderIds, orderId});
      } catch (e) {
        _showNotification(
          'Error al iniciar entrega: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      _isUpdatingOrder = false;
    }
  }

  Future<void> _releaseOrder(int orderId) async {
    if (_isUpdatingOrder) return;
    _isUpdatingOrder = true;
    try {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Soltar pedido'),
          content: const Text(
            '¿Deseas deseleccionar este pedido para que otro repartidor pueda llevarlo?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Soltar Pedido',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      );

      if (!mounted || confirm != true) return;

      // Espera a que la animación de cierre del diálogo termine limpia.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;

      try {
        await _supabase
            .from('orders')
            .update({'delivery_driver_id': null, 'status': 'listo'})
            .eq('id', orderId);

        await _removeActiveOrder(orderId);

        if (mounted) {
          AppNotifications.show(
            context,
            'Pedido devuelto a la lista general.',
            type: AppMessageType.success,
          );
        }
      } catch (e) {
        if (mounted) {
          AppNotifications.show(
            context,
            'Error al soltar pedido: ${AppNotifications.translateToSpanish(e)}',
            type: AppMessageType.error,
          );
        }
      }
    } finally {
      _isUpdatingOrder = false;
    }
  }

  Future<bool> _confirmCompleteDelivery(int orderId) async {
    if (_isUpdatingOrder) return false;
    _isUpdatingOrder = true;
    try {
      String? paymentStatus;
      try {
        final order = await _supabase
            .from('orders')
            .select('payment_status')
            .eq('id', orderId)
            .maybeSingle()
            .timeout(const Duration(seconds: 8));
        paymentStatus = order?['payment_status'] as String?;
      } catch (e) {
        _showNotification(
          'Error al consultar el pago del pedido: '
          '${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
        return false;
      }

      if (!mounted) return false;

      // Pedido ya pagado: solo se confirma la entrega.
      if (paymentStatus == 'pagado') {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Confirmar Entrega'),
            content: const Text(
              '¿Confirmas que ya entregaste este pedido al cliente?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('No, aún no'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text(
                  'Sí, Entregado',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        );

        if (!mounted || confirm != true) return false;

        // Deja que el diálogo termine de cerrarse antes de tocar canales
        // nativos (GPS / Foreground Service) y cambiar de pestaña.
        await Future<void>.delayed(const Duration(milliseconds: 80));
        if (!mounted) return false;

        try {
          await _supabase
              .from('orders')
              .update({'status': 'entregado'})
              .eq('id', orderId)
              .timeout(const Duration(seconds: 8));

          await _removeActiveOrder(orderId);

          _showNotification(
            '¡Pedido marcado como entregado!',
            type: AppMessageType.success,
          );
          return true;
        } catch (e) {
          _showNotification(
            'Error al completar pedido: ${AppNotifications.translateToSpanish(e)}',
            type: AppMessageType.error,
          );
          return false;
        }
      }

      // Pedido sin pagar: se registra el método de cobro y se marca como pagado.
      final selectedMethod = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Registrar Pago'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('¿Cómo cobraste este pedido?'),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.green.shade800,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => Navigator.of(ctx).pop('efectivo'),
                icon: const Icon(Icons.payments),
                label: const Text('Efectivo'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.blue.shade800,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => Navigator.of(ctx).pop('transferencia'),
                icon: const Icon(Icons.account_balance),
                label: const Text('Transferencia'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      );

      if (!mounted || selectedMethod == null) return false;

      // Espera a que la animación de cierre del diálogo termine limpia.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return false;

      try {
        await _supabase
            .from('orders')
            .update({
              'status': 'entregado',
              'payment_status': 'pagado',
              'payment_method': selectedMethod,
              'paid_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', orderId)
            .timeout(const Duration(seconds: 8));

        await _removeActiveOrder(orderId);

        _showNotification(
          '¡Pedido entregado y cobrado en '
          '${selectedMethod == 'efectivo' ? 'efectivo' : 'transferencia'}!',
          type: AppMessageType.success,
        );
        return true;
      } catch (e) {
        _showNotification(
          'Error al completar pedido: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
        return false;
      }
    } finally {
      _isUpdatingOrder = false;
    }
  }

  Future<void> _revertToOnTheWay(int orderId) async {
    if (_isUpdatingOrder) return;
    _isUpdatingOrder = true;
    try {
      // Diálogo simple: se cierra con Navigator.of(ctx).pop(valor); no hay
      // diálogo de carga ni ModalBarrier adicional que pueda quedar abierto.
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reactivar Pedido'),
          content: const Text(
            '¿Marcaste este pedido como entregado por error? Volverá a estar "En camino".',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Reactivar Entrega'),
            ),
          ],
        ),
      );

      if (!mounted || confirm != true) return;

      // Espera a que la animación de cierre del diálogo termine limpia.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;

      final driverId = _supabase.auth.currentUser?.id;
      try {
        // Única espera del flujo: la actualización en Supabase, acotada a 8 s.
        await _supabase
            .from('orders')
            .update({'delivery_driver_id': driverId, 'status': 'en camino'})
            .eq('id', orderId)
            .timeout(const Duration(seconds: 8));

        if (mounted) {
          AppNotifications.show(
            context,
            'El pedido vuelve a estar en camino.',
            type: AppMessageType.success,
          );
        }

        // El GPS se reanuda después, sin bloquear este método y sin abrir
        // diálogos de permisos ni de optimización de batería (modo silent).
        unawaited(
          _startSharingLocation({..._activeOrderIds, orderId}, silent: true),
        );
      } catch (e) {
        if (mounted) {
          AppNotifications.show(
            context,
            'Error al reactivar pedido: ${AppNotifications.translateToSpanish(e)}',
            type: AppMessageType.error,
          );
        }
      }
    } finally {
      _isUpdatingOrder = false;
    }
  }

  Future<void> _openMaps(double? lat, double? lng) async {
    if (lat == null || lng == null) return;
    final url = Uri.parse(LocationService.getGoogleMapsUrl(lat, lng));
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _showContactOptions(String phone, String customerName) async {
    final cleanPhone = phone.replaceAll(RegExp(r'\D'), '');
    if (cleanPhone.isEmpty || phone == 'Sin número') return;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Contactar a $customerName ($phone)',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.call),
                ),
                title: const Text('Llamar por Teléfono'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final uri = Uri.parse('tel:$cleanPhone');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.chat),
                ),
                title: const Text('Escribir por WhatsApp'),
                onTap: () async {
                  Navigator.pop(ctx);
                  // Prefijo de Guatemala (+502) si tiene 8 dígitos
                  final waNumber = cleanPhone.length == 8
                      ? '502$cleanPhone'
                      : cleanPhone;
                  final uri = Uri.parse(
                    'https://wa.me/$waNumber?text=Hola%20${Uri.encodeComponent(customerName)},%20soy%20tu%20repartidor%20de%20K\'OTEMAL,%20voy%20en%20camino%20con%20tu%20pedido.',
                  );
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentDriverId = _supabase.auth.currentUser?.id;

    return DefaultTabController(
      length: _isAdmin ? 3 : 2,
      child: Scaffold(
        backgroundColor: const Color(0xFFF3ECE4),
        appBar: AppBar(
          title: const Text('Rutas y Entregas'),
          backgroundColor: const Color(0xFF4B2618),
          foregroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          actions: [
            ListenableBuilder(
              listenable: OrderAlertService.instance,
              builder: (context, _) {
                final soundEnabled = OrderAlertService.instance.soundEnabled;
                return IconButton(
                  tooltip: soundEnabled
                      ? 'Silenciar alertas'
                      : 'Activar alertas',
                  icon: Icon(soundEnabled ? Icons.volume_up : Icons.volume_off),
                  onPressed: () => OrderAlertService.instance.toggleSound(),
                );
              },
            ),
            IconButton(
              tooltip: 'Configurar alertas',
              icon: const Icon(Icons.record_voice_over),
              onPressed: () => showAlertSettingsSheet(context),
            ),
          ],
          bottom: TabBar(
            indicatorColor: Colors.white,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            tabs: [
              const Tab(
                icon: Icon(Icons.delivery_dining),
                text: 'Por Entregar',
              ),
              const Tab(icon: Icon(Icons.today), text: 'Entregados Hoy'),
              if (_isAdmin)
                const Tab(icon: Icon(Icons.history), text: 'Historial'),
            ],
          ),
        ),
        body: StreamBuilder<List<Map<String, dynamic>>>(
          stream: _supabase
              .from('orders')
              .stream(primaryKey: ['id'])
              .order('id', ascending: false),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            final allOrders = snapshot.data ?? [];

            // Sincroniza la transmisión GPS con todos los pedidos activos.
            final myActiveIds = <int>{
              for (final o in allOrders)
                if (o['status'] == 'en camino' &&
                    o['delivery_type'] == 'domicilio' &&
                    o['delivery_driver_id'] == currentDriverId)
                  o['id'] as int,
            };
            // Mientras una acción (Entregado / Reactivar / Soltar) actualiza el
            // pedido, el StreamBuilder no dispara start/stop del GPS en bucle.
            if (snapshot.hasData && !_isUpdatingOrder) {
              if (myActiveIds.isNotEmpty) {
                final needsSync =
                    _positionStream == null ||
                    !setEquals(_activeOrderIds, myActiveIds);
                if (needsSync && !_isStarting) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) unawaited(_startSharingLocation(myActiveIds));
                  });
                }
              } else if (_positionStream != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) unawaited(_stopSharingLocation());
                });
              }
            }

            final domicilioOrders = allOrders.where((o) {
              return (o['delivery_type'] ?? 'domicilio') == 'domicilio';
            }).toList();

            final activeStatuses = {
              'pendiente',
              'en cocina',
              'listo',
              'en camino',
            };
            final pendingOrders =
                domicilioOrders.where((o) {
                  final st = o['status'];
                  final assignedId = o['delivery_driver_id'];
                  if (!activeStatuses.contains(st)) return false;
                  if (_isAdmin) return true;
                  return assignedId == null || assignedId == currentDriverId;
                }).toList()..sort((a, b) {
                  final aActive =
                      a['status'] == 'en camino' ||
                      a['delivery_driver_id'] != null;
                  final bActive =
                      b['status'] == 'en camino' ||
                      b['delivery_driver_id'] != null;
                  if (aActive && !bActive) return -1;
                  if (!aActive && bActive) return 1;
                  return (b['id'] as int).compareTo(a['id'] as int);
                });

            final todayDelivered = domicilioOrders
                .where((o) {
                  return o['status'] == 'entregado' && _isToday(o);
                })
                .where((o) {
                  if (_isAdmin) return true;
                  return o['delivery_driver_id'] == currentDriverId;
                })
                .toList();

            final historyOrders = domicilioOrders
                .where((o) {
                  return o['status'] == 'entregado';
                })
                .where((o) {
                  if (_isAdmin) return true;
                  return o['delivery_driver_id'] == currentDriverId;
                })
                .toList();

            _detectReadyForPickupAlerts(domicilioOrders, currentDriverId);

            return TabBarView(
              children: [
                _buildOrderList(
                  pendingOrders,
                  currentDriverId,
                  isDeliveredView: false,
                  showSectionHeaders: true,
                ),
                _buildOrderList(
                  todayDelivered,
                  currentDriverId,
                  isDeliveredView: true,
                  showDeliveryDate: true,
                ),
                if (_isAdmin) _buildHistoryTab(historyOrders, currentDriverId),
              ],
            );
          },
        ),
      ),
    );
  }

  String _normalizeStatus(dynamic status) {
    return (status ?? '').toString().trim().toLowerCase();
  }

  /// Badge tipo píldora suave: fondo tintado, borde y texto del color del estado.
  Widget _buildSoftBadge({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.55)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.2,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// Encabezado de sección con ícono dentro de un cuadro suave de la paleta.
  Widget _buildSectionHeader({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.4,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryTab(
    List<Map<String, dynamic>> historyOrders,
    String? currentDriverId,
  ) {
    final filtered = historyOrders.where(_matchesHistoryFilter).toList();
    return Column(
      children: [
        _buildHistoryFilters(),
        _buildHistorySummary(filtered),
        Expanded(
          child: _buildOrderList(
            filtered,
            currentDriverId,
            isDeliveredView: true,
            showDeliveryDate: true,
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryFilters() {
    const filters = ['Hoy', 'Últimos 7 días', 'Este mes', 'Todo'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 0, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(filter),
                  selected: _historyFilter == filter,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _historyFilter = filter),
                  selectedColor: AppColors.secondary,
                  backgroundColor: const Color(0xFFFAF6F1),
                  side: BorderSide(
                    color: _historyFilter == filter
                        ? AppColors.secondary
                        : const Color(0xFFE2D8CE),
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: _historyFilter == filter
                        ? Colors.white
                        : const Color(0xFF4B2618),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistorySummary(List<Map<String, dynamic>> orders) {
    final totalAmount = orders.fold<double>(0, (sum, order) {
      final raw = order['total'];
      final value = raw is num
          ? raw.toDouble()
          : double.tryParse(raw?.toString() ?? '') ?? 0;
      return sum + value;
    });

    final byDriver = <String, int>{};
    for (final order in orders) {
      final name = _driverNameFor(order['delivery_driver_id']);
      byDriver[name] = (byDriver[name] ?? 0) + 1;
    }
    final drivers = byDriver.entries
        .map((entry) => '${entry.key} (${entry.value})')
        .join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: const Color(0xFFFAF6F1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFE2D8CE)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _buildSummaryMetric(
                      label: 'Total de entregas',
                      value: '${orders.length}',
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 34,
                    color: const Color(0xFFE2D8CE),
                  ),
                  Expanded(
                    child: _buildSummaryMetric(
                      label: 'Monto total entregado',
                      value: Formatters.currency(totalAmount),
                      alignEnd: true,
                    ),
                  ),
                ],
              ),
              if (drivers.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.badge_outlined,
                      size: 14,
                      color: Color(0xFF8C6D62),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Repartidores: $drivers',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF616161),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryMetric({
    required String label,
    required String value,
    bool alignEnd = false,
  }) {
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Color(0xFF8C6D62)),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: Color(0xFF4B2618),
          ),
        ),
      ],
    );
  }

  Widget _buildOrderList(
    List<Map<String, dynamic>> orders,
    String? currentDriverId, {
    required bool isDeliveredView,
    bool showSectionHeaders = false,
    bool showDeliveryDate = false,
  }) {
    if (orders.isEmpty) {
      return Center(
        child: Text(
          isDeliveredView
              ? 'No hay pedidos entregados.'
              : 'No hay pedidos pendientes de entrega.',
          style: const TextStyle(color: Colors.grey, fontSize: 16),
        ),
      );
    }

    final myAssignedWithGps = orders.where((o) {
      final assigned = o['delivery_driver_id'] == currentDriverId;
      final lat = o['delivery_latitude'];
      final lng = o['delivery_longitude'];
      return assigned && lat != null && lng != null;
    }).toList();

    Widget itemBuilder(BuildContext context, int index) {
      final ord = orders[index];
      final orderId = ord['id'] as int;
      final status = _normalizeStatus(ord['status']);
      final phone = (ord['customer_phone'] ?? 'Sin número').toString();
      final rawCustomerName = (ord['customer_name'] ?? '').toString().trim();
      final customerName = rawCustomerName.isEmpty
          ? 'Sin nombre'
          : rawCustomerName;
      final notes = (ord['delivery_notes'] ?? 'Sin referencias').toString();
      final trimmedNotes = notes.trim();
      final hasNotes =
          trimmedNotes.isNotEmpty && trimmedNotes != 'Sin referencias';
      final rawTotal = ord['total'];
      final total = rawTotal is num
          ? rawTotal.toDouble()
          : double.tryParse(rawTotal?.toString() ?? '') ?? 0.0;
      final lat = ord['delivery_latitude'] as double?;
      final lng = ord['delivery_longitude'] as double?;
      final assignedId = ord['delivery_driver_id'];
      final hasDriver = assignedId != null;
      final isMyOrder = hasDriver && assignedId == currentDriverId;
      final isOtherDriver = hasDriver && !isMyOrder;
      final paymentStatus = (ord['payment_status'] ?? 'pendiente') as String;
      final paymentMethod = ord['payment_method'] as String?;
      final isPaid = paymentStatus == 'pagado';
      final paymentLabel = paymentMethod == 'efectivo'
          ? 'Pagado (Efectivo)'
          : paymentMethod == 'transferencia'
          ? 'Pagado (Transferencia)'
          : 'Pagado';

      final statusColor = switch (status) {
        'pendiente' => Colors.orange.shade800,
        'en cocina' => Colors.blue.shade800,
        'listo' => Colors.teal.shade700,
        'en camino' => AppColors.secondary,
        'entregado' => Colors.green.shade700,
        'cancelado' => Colors.red.shade700,
        _ => Colors.grey.shade700,
      };
      final statusIcon = switch (status) {
        'pendiente' => Icons.receipt_long,
        'en cocina' => Icons.soup_kitchen,
        'listo' => Icons.restaurant,
        'en camino' => Icons.two_wheeler,
        'entregado' => Icons.check_circle,
        'cancelado' => Icons.cancel,
        _ => Icons.info_outline,
      };
      final statusLabel = status == 'listo'
          ? 'LISTO PARA RECOGER'
          : status.toUpperCase();
      final availabilityColor = !hasDriver
          ? AppColors.secondary
          : isMyOrder
          ? Colors.green.shade700
          : Colors.grey.shade700;
      final availabilityIcon = !hasDriver
          ? Icons.inventory_2_outlined
          : isMyOrder
          ? Icons.check_circle
          : Icons.person_outline;
      final availabilityLabel = !hasDriver
          ? 'DISPONIBLE'
          : isMyOrder
          ? 'SELECCIONADO / EN CAMINO'
          : 'Asignado a repartidor';
      final cardBorderColor = !isDeliveredView && !hasDriver
          ? AppColors.secondary.withValues(alpha: 0.45)
          : const Color(0xFFE2D8CE);

      String? deliveredAtLabel;
      if (showDeliveryDate) {
        final raw = ord['updated_at'] ?? ord['created_at'];
        final parsed = DateTime.tryParse(raw.toString())?.toLocal();
        if (parsed != null) {
          deliveredAtLabel = Formatters.dateTime(parsed);
        }
      }

      return Card(
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.08),
        color: const Color(0xFFFAF6F1),
        margin: showSectionHeaders
            ? const EdgeInsets.only(bottom: 12)
            : EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cardBorderColor),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      'Orden #$orderId',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF4B2618),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Q${total.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF4B2618),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _buildSoftBadge(
                    icon: statusIcon,
                    label: statusLabel,
                    color: statusColor,
                  ),
                  if (!isDeliveredView)
                    _buildSoftBadge(
                      icon: availabilityIcon,
                      label: availabilityLabel,
                      color: availabilityColor,
                    ),
                  if (deliveredAtLabel != null)
                    _buildSoftBadge(
                      icon: Icons.access_time,
                      label: 'Entregado: $deliveredAtLabel',
                      color: Colors.grey.shade700,
                    ),
                  if (_isAdmin && isDeliveredView)
                    _buildSoftBadge(
                      icon: Icons.badge_outlined,
                      label: 'Repartidor: ${_driverNameFor(assignedId)}',
                      color: Colors.blueGrey.shade700,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.person_outline,
                    size: 16,
                    color: Color(0xFF8C6D62),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      customerName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF4B2618),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _showContactOptions(phone, customerName),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3ECE4),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2D8CE)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.phone_in_talk,
                        size: 15,
                        color: Color(0xFF4B2618),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        phone,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF4B2618),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.chat_bubble_outline,
                        size: 15,
                        color: Color(0xFF2E7D4F),
                      ),
                    ],
                  ),
                ),
              ),
              if (hasNotes) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.sticky_note_2_outlined,
                      size: 15,
                      color: Color(0xFF8C6D62),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Referencia: $trimmedNotes',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF616161),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              _buildSoftBadge(
                icon: isPaid ? Icons.verified : Icons.payments_outlined,
                label: isPaid ? paymentLabel : 'Pago pendiente',
                color: isPaid ? Colors.green.shade700 : Colors.orange.shade800,
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, thickness: 1, color: Color(0xFFE6DDD4)),
              const SizedBox(height: 10),
              if (!isDeliveredView) ...[
                Row(
                  children: [
                    if (lat != null && lng != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF4B2618),
                          side: const BorderSide(color: Color(0xFF4B2618)),
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () => _openMaps(lat, lng),
                        icon: const Icon(Icons.map_outlined, size: 16),
                        label: const Text('Maps'),
                      ),
                    const Spacer(),
                    if (!hasDriver)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.secondary,
                          foregroundColor: Colors.white,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () => _claimOrder(orderId),
                        icon: const Icon(Icons.pan_tool_alt, size: 16),
                        label: const Text('Tomar Pedido'),
                      )
                    else if (isMyOrder) ...[
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: BorderSide(
                            color: AppColors.error.withValues(alpha: 0.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        onPressed: () => _releaseOrder(orderId),
                        child: const Text('Soltar'),
                      ),
                      const SizedBox(width: 8),
                      if (status == 'en camino')
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green.shade700,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: () => _confirmCompleteDelivery(orderId),
                          icon: const Icon(Icons.check_circle, size: 16),
                          label: const Text('Entregado'),
                        )
                      else
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: status == 'listo'
                                ? Colors.green.shade700
                                : Colors.grey.shade400,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: status == 'listo'
                              ? () => _startDelivery(orderId)
                              : () => _showNotification(
                                  'El pedido aún no está marcado como listo en cocina',
                                  type: AppMessageType.info,
                                ),
                          icon: Icon(
                            status == 'listo'
                                ? Icons.two_wheeler
                                : Icons.hourglass_top,
                            size: 16,
                          ),
                          label: Text(
                            status == 'listo'
                                ? 'Iniciar Entrega'
                                : 'Esperando cocina...',
                          ),
                        ),
                    ] else if (isOtherDriver) ...[
                      if (_isAdmin) ...[
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.error,
                            side: BorderSide(
                              color: AppColors.error.withValues(alpha: 0.5),
                            ),
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                          onPressed: () => _releaseOrder(orderId),
                          child: const Text('Soltar'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green.shade700,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: () => _confirmCompleteDelivery(orderId),
                          icon: const Icon(Icons.check_circle, size: 16),
                          label: const Text('Entregado'),
                        ),
                      ] else
                        const Text(
                          'Asignado a otro repartidor',
                          style: TextStyle(
                            fontStyle: FontStyle.italic,
                            color: Color(0xFF757575),
                          ),
                        ),
                    ],
                  ],
                ),
                if (_activeOrderIds.contains(orderId))
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.satellite_alt,
                          size: 14,
                          color: Color(0xFF2E7D4F),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Compartiendo ubicación con el cliente...',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF2E7D4F),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (isDeliveredView)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.secondary,
                      backgroundColor: AppColors.secondary.withValues(
                        alpha: 0.08,
                      ),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: () => _revertToOnTheWay(orderId),
                    icon: const Icon(Icons.undo, size: 16),
                    label: const Text('¿Entregado por error? Reactivar'),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final listChildren = <Widget>[];
    if (showSectionHeaders && orders.isNotEmpty) {
      final selected = orders.where((o) {
        return o['status'] == 'en camino' || o['delivery_driver_id'] != null;
      }).toList();
      final available = orders.where((o) {
        return o['status'] != 'en camino' && o['delivery_driver_id'] == null;
      }).toList();

      if (selected.isNotEmpty) {
        listChildren.add(
          _buildSectionHeader(
            icon: Icons.local_shipping,
            label: 'SELECCIONADO / EN CAMINO',
            color: AppColors.primary,
          ),
        );
        for (final order in selected) {
          final index = orders.indexOf(order);
          listChildren.add(itemBuilder(context, index));
        }
      }

      if (available.isNotEmpty) {
        if (selected.isNotEmpty) {
          listChildren.add(const SizedBox(height: 20));
        }
        listChildren.add(
          _buildSectionHeader(
            icon: Icons.inventory_2,
            label: 'DISPONIBLES',
            color: AppColors.secondary,
          ),
        );
        for (final order in available) {
          final index = orders.indexOf(order);
          listChildren.add(itemBuilder(context, index));
        }
      }
    }

    final list = showSectionHeaders
        ? ListView(padding: const EdgeInsets.all(16), children: listChildren)
        : ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: orders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: itemBuilder,
          );

    if (isDeliveredView || myAssignedWithGps.isEmpty) {
      return list;
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade800,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _DriverRouteMapScreen(
                      orders: myAssignedWithGps,
                      onCompleteOrder: _confirmCompleteDelivery,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.map),
              label: Text(
                'Ver Mapa de Ruta (${myAssignedWithGps.length} pedido(s))',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}

class _DriverRouteMapScreen extends StatefulWidget {
  const _DriverRouteMapScreen({
    required this.orders,
    required this.onCompleteOrder,
  });

  final List<Map<String, dynamic>> orders;
  final Future<bool> Function(int orderId) onCompleteOrder;

  @override
  State<_DriverRouteMapScreen> createState() => _DriverRouteMapScreenState();
}

class _DriverRouteMapScreenState extends State<_DriverRouteMapScreen> {
  static const LatLng _storeLocation = LatLng(14.643973, -91.120232);

  final MapController _mapController = MapController();
  StreamSubscription<Position>? _driverStream;
  LatLng? _driverLocation;
  int? _selectedOrderId;
  bool _mapReady = false;

  late List<Map<String, dynamic>> _remainingOrders;
  List<LatLng> _routePoints = [];
  LatLng? _lastRoutedOrigin;
  int? _lastRoutedOrderId;
  int _etaMinutes = 0;
  double _distanceKm = 0;
  bool _isFetchingRoute = false;
  bool _manualSelection = false;

  @override
  void initState() {
    super.initState();
    _remainingOrders = List<Map<String, dynamic>>.from(widget.orders);
    _autoSelectNearest();
    _initDriverLocation();
  }

  @override
  void dispose() {
    _driverStream?.cancel();
    super.dispose();
  }

  Future<void> _initDriverLocation() async {
    try {
      final position = await Geolocator.getCurrentPosition();
      _onDriverPosition(position);
    } catch (_) {}

    try {
      _driverStream =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 5,
            ),
          ).listen(
            _onDriverPosition,
            onError: (Object e) =>
                debugPrint('Error en stream GPS del mapa: $e'),
          );
    } catch (e) {
      debugPrint('No se pudo iniciar el GPS del mapa: $e');
    }
  }

  Map<String, dynamic>? _findNearestOrder() {
    if (_remainingOrders.isEmpty) return null;

    final origin = _driverLocation ?? _storeLocation;
    Map<String, dynamic>? nearest;
    double? nearestDistance;

    for (final order in _remainingOrders) {
      final point = _orderPoint(order);
      if (point == null) continue;
      final distance = const Distance().as(LengthUnit.Meter, origin, point);
      if (nearestDistance == null || distance < nearestDistance) {
        nearestDistance = distance;
        nearest = order;
      }
    }

    return nearest;
  }

  void _autoSelectNearest() {
    if (_manualSelection) return;
    final nearest = _findNearestOrder();
    final nearestId = nearest?['id'] as int?;
    if (nearestId == null) return;
    _selectedOrderId = nearestId;
    _updateRouteToSelected();
  }

  Future<void> _updateRouteToSelected({bool force = false}) async {
    final selectedId = _selectedOrderId;
    if (selectedId == null) return;

    Map<String, dynamic>? selected;
    for (final order in _remainingOrders) {
      if (order['id'] == selectedId) {
        selected = order;
        break;
      }
    }
    if (selected == null) return;

    final destination = _orderPoint(selected);
    if (destination == null) return;

    final origin = _driverLocation ?? _storeLocation;

    if (!force &&
        _lastRoutedOrderId == selectedId &&
        _lastRoutedOrigin != null) {
      final movedMeters = const Distance().as(
        LengthUnit.Meter,
        _lastRoutedOrigin!,
        origin,
      );
      if (movedMeters <= 40) return;
    }

    if (_isFetchingRoute && !force) return;

    _isFetchingRoute = true;
    _lastRoutedOrigin = origin;
    _lastRoutedOrderId = selectedId;

    final result = await LocationService().getDrivingRoute(origin, destination);

    if (!mounted) return;

    if (_selectedOrderId != selectedId) {
      setState(() => _isFetchingRoute = false);
      return;
    }

    setState(() {
      _routePoints = result.points;
      _etaMinutes = result.durationMinutes;
      _distanceKm = result.distanceKm;
      _isFetchingRoute = false;
    });
  }

  void _selectOrder(int orderId) {
    setState(() {
      _manualSelection = true;
      _selectedOrderId = orderId;
    });
    _updateRouteToSelected(force: true);
  }

  void _onDriverPosition(Position position) {
    if (!mounted) return;
    final location = LatLng(position.latitude, position.longitude);
    final isFirstFix = _driverLocation == null;
    setState(() => _driverLocation = location);
    if (isFirstFix) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitAll());
      if (!_manualSelection) {
        final nearest = _findNearestOrder();
        setState(() => _selectedOrderId = nearest?['id'] as int?);
      }
    }
    _updateRouteToSelected();
  }

  Future<void> _markSelectedAsDelivered(int orderId) async {
    final completed = await widget.onCompleteOrder(orderId);
    if (!completed || !mounted) return;

    setState(() {
      _remainingOrders.removeWhere((order) => order['id'] == orderId);
      _selectedOrderId = null;
      _routePoints = [];
      _etaMinutes = 0;
      _distanceKm = 0;
      _lastRoutedOrderId = null;
    });

    if (_remainingOrders.isEmpty) {
      AppNotifications.show(
        context,
        '¡Todas las entregas de la ruta fueron completadas!',
        type: AppMessageType.success,
      );
      Navigator.pop(context);
      return;
    }

    _manualSelection = false;
    final nearest = _findNearestOrder();
    setState(() => _selectedOrderId = nearest?['id'] as int?);
    _updateRouteToSelected(force: true);
  }

  void _fitAll() {
    if (!mounted || !_mapReady) return;
    try {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: _fitBounds(),
          padding: const EdgeInsets.all(60),
        ),
      );
    } catch (_) {}
  }

  LatLngBounds _fitBounds() {
    final points = <LatLng>[
      _storeLocation,
      for (final order in _remainingOrders)
        if (_orderPoint(order) != null) _orderPoint(order)!,
      ?_driverLocation,
    ];

    if (points.length == 1) {
      points.add(
        LatLng(points.first.latitude + 0.001, points.first.longitude + 0.001),
      );
    }

    return LatLngBounds.fromPoints(points);
  }

  LatLng? _orderPoint(Map<String, dynamic> order) {
    final lat = order['delivery_latitude'];
    final lng = order['delivery_longitude'];
    if (lat is num && lng is num) {
      return LatLng(lat.toDouble(), lng.toDouble());
    }
    return null;
  }

  String _customerName(Map<String, dynamic> order) {
    final raw = (order['customer_name'] ?? '').toString().trim();
    return raw.isEmpty ? 'Sin nombre' : raw;
  }

  Future<void> _openMaps(double? lat, double? lng) async {
    if (lat == null || lng == null) return;
    final url = Uri.parse(LocationService.getGoogleMapsUrl(lat, lng));
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _showContactOptions(String phone, String customerName) async {
    final cleanPhone = phone.replaceAll(RegExp(r'\D'), '');
    if (cleanPhone.isEmpty || phone == 'Sin número') return;

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Contactar a $customerName ($phone)',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.call),
                ),
                title: const Text('Llamar por Teléfono'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final uri = Uri.parse('tel:$cleanPhone');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.chat),
                ),
                title: const Text('Escribir por WhatsApp'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final waNumber = cleanPhone.length == 8
                      ? '502$cleanPhone'
                      : cleanPhone;
                  final uri = Uri.parse(
                    'https://wa.me/$waNumber?text=Hola%20${Uri.encodeComponent(customerName)},%20soy%20tu%20repartidor%20de%20K\'OTEMAL,%20voy%20en%20camino%20con%20tu%20pedido.',
                  );
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStoreMarker() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.orange, width: 2),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 6),
        ],
      ),
      child: const CircleAvatar(
        radius: 18,
        backgroundColor: Colors.white,
        foregroundColor: Colors.orange,
        child: Icon(Icons.store),
      ),
    );
  }

  Widget _buildDriverMarker() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 6),
        ],
      ),
      child: const CircleAvatar(
        radius: 18,
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        child: Icon(Icons.two_wheeler),
      ),
    );
  }

  Widget _buildDeliveryMarker(Map<String, dynamic> order) {
    final orderId = order['id'];
    final isSelected = _selectedOrderId == orderId;
    final color = isSelected ? AppColors.primary : AppColors.secondary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 130),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: isSelected ? color : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.15),
                blurRadius: 4,
              ),
            ],
          ),
          child: Text(
            _customerName(order),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: isSelected ? Colors.white : Colors.black87,
            ),
          ),
        ),
        Stack(
          alignment: Alignment.topCenter,
          children: [
            Icon(Icons.location_pin, size: 46, color: color),
            Positioned(
              top: 8,
              child: Text(
                '#$orderId',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Marker> _buildMarkers() {
    final markers = <Marker>[
      Marker(
        point: _storeLocation,
        width: 70,
        height: 70,
        alignment: Alignment.center,
        child: _buildStoreMarker(),
      ),
    ];

    for (final order in _remainingOrders) {
      final point = _orderPoint(order);
      if (point == null) continue;
      final orderId = order['id'] as int;
      markers.add(
        Marker(
          point: point,
          width: 140,
          height: 84,
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () => _selectOrder(orderId),
            child: _buildDeliveryMarker(order),
          ),
        ),
      );
    }

    final driverLocation = _driverLocation;
    if (driverLocation != null) {
      markers.add(
        Marker(
          point: driverLocation,
          width: 60,
          height: 60,
          alignment: Alignment.center,
          child: _buildDriverMarker(),
        ),
      );
    }

    return markers;
  }

  Widget _buildSelectedOrderCard(BuildContext context) {
    Map<String, dynamic>? selected;
    for (final order in _remainingOrders) {
      if (order['id'] == _selectedOrderId) {
        selected = order;
        break;
      }
    }

    if (selected == null) return const SizedBox.shrink();

    final order = selected;
    final orderId = order['id'];
    final phone = (order['customer_phone'] ?? 'Sin número').toString();
    final notes = (order['delivery_notes'] ?? 'Sin referencias').toString();
    final total = order['total']?.toString() ?? '0.0';
    final lat = order['delivery_latitude'];
    final lng = order['delivery_longitude'];

    return Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Orden #$orderId',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _selectedOrderId = null),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              'Cliente: ${_customerName(order)}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text('Referencia: $notes'),
            const SizedBox(height: 4),
            Text(
              'Total: Q$total',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.green,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.grey.shade800,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _openMaps(
                      lat is num ? lat.toDouble() : null,
                      lng is num ? lng.toDouble() : null,
                    ),
                    icon: const Icon(Icons.directions, size: 18),
                    label: const Text('Google Maps'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () =>
                        _showContactOptions(phone, _customerName(order)),
                    icon: const Icon(Icons.chat, size: 18),
                    label: const Text('Contactar'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => _markSelectedAsDelivered(orderId as int),
                icon: const Icon(Icons.check_circle),
                label: const Text(
                  'Entregado',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mapa de Ruta'),
        backgroundColor: const Color(0xFF4B2618),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCameraFit: CameraFit.bounds(
                bounds: _fitBounds(),
                padding: const EdgeInsets.all(60),
              ),
              onMapReady: () {
                _mapReady = true;
                if (_driverLocation != null) _fitAll();
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.kotemal.app',
              ),
              if (_routePoints.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints,
                      strokeWidth: 5,
                      color: Colors.blue.shade700,
                    ),
                  ],
                ),
              MarkerLayer(markers: _buildMarkers()),
            ],
          ),
          if (_selectedOrderId != null && _etaMinutes > 0)
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.navigation,
                        color: Colors.blue.shade700,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Siguiente entrega: Orden #$_selectedOrderId · '
                          '~$_etaMinutes min '
                          '(${_distanceKm.toStringAsFixed(1)} km)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_selectedOrderId != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: MediaQuery.of(context).padding.bottom + 12,
              child: _buildSelectedOrderCard(context),
            ),
        ],
      ),
    );
  }
}
