import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notificaciones nativas del sistema para el cliente cuando cambia el estado
/// de sus pedidos del día.
class CustomerOrderNotificationService {
  CustomerOrderNotificationService._();

  static final CustomerOrderNotificationService instance =
      CustomerOrderNotificationService._();

  static const String channelId = 'kotemal_order_updates';
  static const String channelName = 'Actualizaciones de pedidos';
  static const String channelDescription =
      "Estado de tus pedidos de K'OTEMAL en tiempo real";
  static const int customerNotificationId = 8888;
  static const int announcementNotificationId = 9999;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Timer? _deliveredDismissTimer;

  bool _initialized = false;

  /// Se invoca cuando el usuario toca una notificación de pedido.
  void Function(int orderId)? onOrderTap;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      const androidSettings = AndroidInitializationSettings(
        '@mipmap/ic_launcher',
      );
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const settings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      );

      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: _handleResponse,
      );

      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        // Canal de alta importancia con sonido y vibración.
        await android.createNotificationChannel(
          const AndroidNotificationChannel(
            channelId,
            channelName,
            description: channelDescription,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );

        // Android 13+ requiere permiso explícito para notificaciones.
        final enabled = await android.areNotificationsEnabled();
        if (enabled != true) {
          await android.requestNotificationsPermission();
        }
      }

      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      await ios?.requestPermissions(alert: true, badge: true, sound: true);

      final macOS = _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      await macOS?.requestPermissions(alert: true, badge: true, sound: true);
    } catch (e) {
      debugPrint('No se pudo inicializar las notificaciones de pedidos: $e');
    }
  }

  void _handleResponse(NotificationResponse response) {
    final orderId = int.tryParse(response.payload ?? '');
    if (orderId == null) return;
    onOrderTap?.call(orderId);
  }

  /// Muestra (o actualiza) la notificación del pedido si [status] es uno de
  /// los estados que el cliente debe conocer.
  Future<void> notifyStatusChange(
    Map<String, dynamic> order,
    String status,
  ) async {
    final normalized = status.trim().toLowerCase();
    final rawId = order['id'];
    if (rawId is! int) return;

    // Cualquier actualización o pedido nuevo evita que una entrega anterior
    // borre la notificación que está a punto de reemplazarla.
    _deliveredDismissTimer?.cancel();
    _deliveredDismissTimer = null;

    if (normalized == 'cancelado' || normalized == 'cancelled') {
      await _plugin.cancel(customerNotificationId);
      return;
    }

    final message = _messageFor(normalized, order);
    if (message == null) return;

    try {
      await _plugin.show(
        customerNotificationId,
        message.$1,
        message.$2,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            channelDescription: channelDescription,
            importance: Importance.max,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            category: AndroidNotificationCategory.status,
            ticker: message.$1,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: rawId.toString(),
      );

      if (normalized == 'entregado') {
        _deliveredDismissTimer = Timer(const Duration(seconds: 15), () {
          _deliveredDismissTimer = null;
          _plugin.cancel(customerNotificationId);
        });
      }
    } catch (e) {
      debugPrint('No se pudo mostrar la notificación del pedido $rawId: $e');
    }
  }

  /// Muestra un comunicado como notificación local estándar y descartable.
  ///
  /// Reutiliza el canal ya inicializado para pedidos, sin payload de navegación,
  /// servicios en primer plano ni wake locks.
  Future<void> showAnnouncement({
    required String title,
    required String message,
  }) async {
    try {
      await _plugin.show(
        announcementNotificationId,
        title,
        message,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            channelDescription: channelDescription,
            importance: Importance.high,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            autoCancel: true,
            ongoing: false,
            category: AndroidNotificationCategory.message,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
          macOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('No se pudo mostrar el comunicado: $e');
    }
  }

  (String, String)? _messageFor(String status, Map<String, dynamic> order) {
    final deliveryType = (order['delivery_type'] ?? 'domicilio')
        .toString()
        .trim()
        .toLowerCase();

    switch (status) {
      case 'pendiente':
        return ('🧾 ¡Recibimos tu pedido!', "K'OTEMAL ya recibió tu pedido.");
      case 'en cocina':
        return (
          '🍳 Tu pedido está en preparación',
          "La cocina de K'OTEMAL ya está preparando tu pedido.",
        );
      case 'listo':
        return (
          '✅ ¡Tu pedido está listo!',
          deliveryType == 'para_llevar'
              ? 'Tu pedido está listo para recoger en mostrador.'
              : 'Tu pedido ya está listo.',
        );
      case 'en camino':
        return (
          '🛵 ¡Tu pedido va en camino!',
          'El repartidor va rumbo a tu dirección. Toca para verlo en el mapa.',
        );
      case 'entregado':
        return (
          '🎉 Tu pedido fue entregado',
          "¡Buen provecho! Gracias por pedir en K'OTEMAL.",
        );
      default:
        return null;
    }
  }
}
