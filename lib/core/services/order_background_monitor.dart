import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'guest_orders_service.dart';
import 'customer_order_notification_service.dart';
import 'order_alert_service.dart';

/// Monitoreo de pedidos por Supabase Realtime. FCM se registra en
/// `PushNotificationService` (`main.dart`) y cubre los avisos con la app en
/// segundo plano o cerrada, mientras este monitor mantiene las alertas
/// locales/voice cuando el proceso sigue activo.
class OrderBackgroundMonitor with WidgetsBindingObserver {
  OrderBackgroundMonitor._();

  static final OrderBackgroundMonitor instance = OrderBackgroundMonitor._();

  final _supabase = Supabase.instance.client;

  static const MethodChannel _channel = MethodChannel(
    'kotemal/background_alerts',
  );

  bool _started = false;
  String? _role;
  List<String> _allowedModules = const [];
  String? _currentUserId;
  Set<int> _guestOrderIds = <int>{};
  Set<int> _knownOrderIds = <int>{};
  final Map<int, String> _lastOrderStatuses = <int, String>{};
  bool _initialOrdersLoaded = false;
  bool _hasActiveCustomerOrders = false;
  bool _isAppInBackground = false;
  StreamSubscription<List<Map<String, dynamic>>>? _subscription;
  StreamSubscription<List<Map<String, dynamic>>>? _announcementSubscription;
  Map<String, dynamic>? _queuedAnnouncement;
  bool _announcementNotificationInProgress = false;
  Timer? _backgroundPollTimer;
  Timer? _ordersReconnectTimer;
  bool _observerRegistered = false;
  int _alertCounter = 0;

  bool get _isKitchenRole =>
      _role == 'admin' ||
      _role == 'cocina' ||
      _role == 'cocinero' ||
      _allowedModules.contains('cocina');

  bool get _isDriverRole =>
      _role == 'repartidor' || _allowedModules.contains('rutas');

  bool get _isWorkerRole => _isKitchenRole || _isDriverRole;

  bool get _shouldMonitorInBackground =>
      _isWorkerRole || _hasActiveCustomerOrders;

  Future<void> start() async {
    if (_started) return;
    _started = true;

    if (!_observerRegistered) {
      WidgetsBinding.instance.addObserver(this);
      _observerRegistered = true;
    }

    await OrderAlertService.instance.init();
    await CustomerOrderNotificationService.instance.init();
    await _configureSession();
    _subscribe();
    _subscribeToAnnouncements();
    unawaited(_checkLatestAnnouncement());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      unawaited(_checkLatestAnnouncement());
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _isAppInBackground = true;
      _startBackgroundPolling();
    } else if (state == AppLifecycleState.resumed) {
      _isAppInBackground = false;
      _stopBackgroundPolling();
      if (!_isWorkerRole) unawaited(_stopWorkerService());
    }
  }

  void _startBackgroundPolling() {
    if (!_shouldMonitorInBackground) return;
    unawaited(_startBackgroundService());
    if (_backgroundPollTimer != null) return;
    _backgroundPollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _pollOrdersInBackground(),
    );
  }

  void _stopBackgroundPolling() {
    _backgroundPollTimer?.cancel();
    _backgroundPollTimer = null;
  }

  Future<void> _pollOrdersInBackground() async {
    if (!_shouldMonitorInBackground) return;

    try {
      final client = Supabase.instance.client;
      var query = client.from('orders').select();
      if (!_isWorkerRole) {
        if (_currentUserId != null) {
          query = query.eq('customer_id', _currentUserId!);
        } else {
          try {
            _guestOrderIds = (await GuestOrdersService.getSavedOrderIds())
                .toSet();
          } catch (_) {}
          if (_guestOrderIds.isEmpty) {
            await _onOrders(const <Map<String, dynamic>>[]);
            return;
          }
          query = query.inFilter('id', _guestOrderIds.toList());
        }
      }

      final orders = await query.order('id', ascending: false).limit(20);
      await _onOrders(orders);
    } catch (e) {
      debugPrint('Error en polling de pedidos en segundo plano: $e');
    }
  }

  Future<void> _nativePing() async {
    try {
      await _channel.invokeMethod('pingAlert');
    } catch (_) {}
  }

  /// Re-evalúa el rol y los pedidos guardados cuando cambia la sesión.
  Future<void> refreshSession() async {
    if (!_started) {
      await start();
      return;
    }

    final previousUserId = _currentUserId;
    final previousRole = _role;
    await _configureSession();

    if (previousUserId != _currentUserId || previousRole != _role) {
      _ordersReconnectTimer?.cancel();
      _ordersReconnectTimer = null;
      await _subscription?.cancel();
      _subscription = null;
      _knownOrderIds.clear();
      _lastOrderStatuses.clear();
      _hasActiveCustomerOrders = false;
      _initialOrdersLoaded = false;
      _subscribe();
    }
  }

  Future<void> _configureSession() async {
    final user = Supabase.instance.client.auth.currentUser;
    var role = 'cliente';
    List<String> modules = const [];

    if (user != null) {
      try {
        final res = await Supabase.instance.client
            .from('profiles')
            .select('role, allowed_modules')
            .eq('id', user.id)
            .maybeSingle();
        role = (res?['role']?.toString() ?? 'cliente').trim().toLowerCase();
        final rawModules = res?['allowed_modules'];
        if (rawModules is List) {
          modules = rawModules
              .map((e) => e.toString().trim().toLowerCase())
              .toList();
        }
      } catch (_) {
        role = 'cliente';
        modules = const [];
      }
    }

    _role = role;
    _allowedModules = modules;
    _currentUserId = user?.id;

    try {
      _guestOrderIds = (await GuestOrdersService.getSavedOrderIds()).toSet();
    } catch (_) {
      _guestOrderIds = <int>{};
    }

    if (_isWorkerRole) {
      await _requestWorkerPermissions();
    } else {
      _stopBackgroundPolling();
      await _stopWorkerService();
    }
  }

  Future<void> _requestWorkerPermissions() async {
    try {
      await Permission.notification.request();
    } catch (_) {}

    try {
      if (!await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    } catch (_) {}

    await _startBackgroundService();
  }

  Future<void> _startBackgroundService() async {
    final arguments = _isWorkerRole
        ? <String, String>{
            'title': "K'OTEMAL Activo",
            'text': 'Escuchando nuevos pedidos en tiempo real',
          }
        : <String, String>{
            'title': "K'OTEMAL · Tu Pedido",
            'text': 'Siguiendo el estado de tu pedido en tiempo real',
          };

    try {
      await _channel.invokeMethod('startBackgroundService', arguments);
    } catch (_) {}
  }

  Future<void> _stopWorkerService() async {
    try {
      await _channel.invokeMethod('stopBackgroundService');
    } catch (_) {}
  }

  void _subscribeToAnnouncements() {
    if (_announcementSubscription != null) return;
    _announcementSubscription = _supabase
        .from('announcements')
        .stream(primaryKey: ['id'])
        .order('id', ascending: false)
        .listen(
          (announcements) {
            for (final announcement in announcements) {
              if (announcement['is_active'] == true) {
                unawaited(_queueAnnouncementNotification(announcement));
                break;
              }
            }
          },
          onError: (Object error) =>
              debugPrint('Error en monitor global de comunicados: $error'),
        );
  }

  Future<void> _checkLatestAnnouncement() async {
    try {
      final response = await _supabase
          .from('announcements')
          .select('id, title, message, send_push_on_open')
          .eq('is_active', true)
          .eq('send_push_on_open', true)
          .order('id', ascending: false)
          .limit(1);
      if (response.isNotEmpty) {
        await _queueAnnouncementNotification(response.first);
      }
    } catch (error) {
      debugPrint('Error al consultar el comunicado más reciente: $error');
    }
  }

  Future<void> _queueAnnouncementNotification(
    Map<String, dynamic> announcement,
  ) async {
    _queuedAnnouncement = announcement;
    if (_announcementNotificationInProgress) return;
    _announcementNotificationInProgress = true;

    try {
      while (_queuedAnnouncement != null) {
        final nextAnnouncement = _queuedAnnouncement!;
        _queuedAnnouncement = null;
        await _notifyAnnouncementIfNeeded(nextAnnouncement);
      }
    } finally {
      _announcementNotificationInProgress = false;
    }
  }

  Future<void> _notifyAnnouncementIfNeeded(
    Map<String, dynamic> announcement,
  ) async {
    if (announcement['send_push_on_open'] != true) return;
    final announcementId = (announcement['id'] as num?)?.toInt();
    if (announcementId == null) return;

    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
      if (preferences.getInt('notified_announcement_id') == announcementId) {
        return;
      }

      await preferences.setInt('notified_announcement_id', announcementId);
      await CustomerOrderNotificationService.instance.showAnnouncement(
        title: announcement['title']?.toString() ?? "K'OTEMAL",
        message: announcement['message']?.toString() ?? '',
      );
    } catch (error) {
      debugPrint('No se pudo notificar el comunicado $announcementId: $error');
    }
  }

  void _subscribe() {
    if (_subscription != null) return;
    _subscription = Supabase.instance.client
        .from('orders')
        .stream(primaryKey: ['id'])
        .order('id', ascending: false)
        .listen(
          _onOrders,
          onError: (Object error) {
            debugPrint('Error en monitor global de pedidos: $error');
            unawaited(_reconnectOrders());
          },
          onDone: () {
            debugPrint('Monitor global de pedidos desconectado; reconectando.');
            unawaited(_reconnectOrders());
          },
        );
  }

  Future<void> _reconnectOrders() async {
    final previousSubscription = _subscription;
    _subscription = null;
    try {
      await previousSubscription?.cancel();
    } catch (_) {}

    _ordersReconnectTimer?.cancel();
    _ordersReconnectTimer = Timer(const Duration(seconds: 3), () {
      _ordersReconnectTimer = null;
      _subscribe();
    });
  }

  Future<void> _onOrders(List<Map<String, dynamic>> orders) async {
    if (_role == 'cliente' && _currentUserId == null) {
      try {
        _guestOrderIds = (await GuestOrdersService.getSavedOrderIds()).toSet();
      } catch (_) {}
    }

    _updateHasActiveCustomerOrders(orders);

    if (!_initialOrdersLoaded) {
      _knownOrderIds = {
        for (final order in orders)
          if (order['id'] is int) order['id'] as int,
      };
      for (final order in orders) {
        final id = order['id'];
        if (id is int) {
          _lastOrderStatuses[id] = (order['status'] ?? '').toString();
        }
      }
      _initialOrdersLoaded = true;
      await _syncCustomerBackgroundMonitoring();
      return;
    }

    final alertsBefore = _alertCounter;
    for (final order in orders) {
      final id = order['id'];
      if (id is! int) continue;

      final status = (order['status'] ?? '').toString().trim().toLowerCase();
      final previousStatus = _lastOrderStatuses[id];
      final isNew = !_knownOrderIds.contains(id);
      final isDelivery =
          (order['delivery_type'] ?? 'domicilio')
              .toString()
              .trim()
              .toLowerCase() ==
          'domicilio';
      final driverId = order['delivery_driver_id'];
      final rawCustomerName = (order['customer_name'] ?? '').toString().trim();
      final customerName = rawCustomerName.isEmpty
          ? 'cliente sin nombre'
          : rawCustomerName;

      if (_isKitchenRole) {
        if (isNew && status == 'pendiente') {
          await OrderAlertService.instance.announceKitchenOrder(order);
          _alertCounter++;
        }
      } else if (_isDriverRole) {
        if (isDelivery &&
            isNew &&
            (status == 'pendiente' ||
                status == 'en cocina' ||
                status == 'listo') &&
            driverId == null) {
          await OrderAlertService.instance.announceCustom(
            message:
                'Nuevo pedido a domicilio, orden $id, a nombre de $customerName',
          );
          _alertCounter++;
        }

        final previousStatusLower = (previousStatus ?? '')
            .toString()
            .trim()
            .toLowerCase();

        if (isDelivery &&
            !isNew &&
            previousStatusLower != 'listo' &&
            status == 'listo' &&
            (driverId == null || driverId == _currentUserId)) {
          await OrderAlertService.instance.announceCustom(
            message:
                '¡Orden número $id de $customerName está lista para recoger!',
          );
          _alertCounter++;
        }
      } else {
        final isMine =
            (_currentUserId != null &&
                order['customer_id'] == _currentUserId) ||
            _guestOrderIds.contains(id);
        final previousStatusLower = (previousStatus ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final voiceMessage = switch (status) {
          'en cocina' => 'Tu pedido ya está en preparación en cocina.',
          'listo' => '¡Tu pedido ya está listo!',
          'en camino' => '¡Tu repartidor ya va en camino con tu pedido!',
          'entregado' => 'Tu pedido fue entregado. ¡Buen provecho!',
          _ => null,
        };

        if (isMine &&
            _isFromToday(order) &&
            previousStatusLower != status &&
            voiceMessage != null) {
          await CustomerOrderNotificationService.instance.notifyStatusChange(
            order,
            status,
          );
          await OrderAlertService.instance.announceCustom(
            message: voiceMessage,
          );
          _alertCounter++;
        }
      }
    }

    _knownOrderIds = {
      ..._knownOrderIds,
      for (final order in orders)
        if (order['id'] is int) order['id'] as int,
    };
    for (final order in orders) {
      final id = order['id'];
      if (id is int) {
        _lastOrderStatuses[id] = (order['status'] ?? '').toString();
      }
    }

    await _syncCustomerBackgroundMonitoring();
    if (_isAppInBackground && _alertCounter != alertsBefore) {
      await _nativePing();
    }
  }

  void _updateHasActiveCustomerOrders(List<Map<String, dynamic>> orders) {
    if (_isWorkerRole) {
      _hasActiveCustomerOrders = false;
      return;
    }

    const activeStatuses = {'pendiente', 'en cocina', 'listo', 'en camino'};
    _hasActiveCustomerOrders = orders.any((order) {
      final id = order['id'];
      if (id is! int) return false;

      final isMine =
          (_currentUserId != null && order['customer_id'] == _currentUserId) ||
          _guestOrderIds.contains(id);
      final status = (order['status'] ?? '').toString().trim().toLowerCase();
      return isMine && activeStatuses.contains(status) && _isFromToday(order);
    });
  }

  Future<void> _syncCustomerBackgroundMonitoring() async {
    if (_isWorkerRole) return;

    if (!_hasActiveCustomerOrders) {
      _stopBackgroundPolling();
      await _stopWorkerService();
    } else if (_isAppInBackground) {
      _startBackgroundPolling();
    }
  }

  /// Indica si el pedido fue creado hoy (hora local).
  bool _isFromToday(Map<String, dynamic> order) {
    final raw = order['created_at']?.toString();
    if (raw == null || raw.isEmpty) return true;

    final created = DateTime.tryParse(raw)?.toLocal();
    if (created == null) return true;

    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    return !created.isBefore(startOfDay);
  }
}
