import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Canal nativo de alta prioridad compartido con Android
/// (`KotemalAlertForegroundService` y `AndroidManifest.xml`).
const String kotemalHighPriorityChannelId = 'kotemal_high_priority_alerts';
const String kotemalHighPriorityChannelName = "Alertas prioritarias K'OTEMAL";

/// Punto de entrada que ejecuta Android cuando llega un mensaje FCM con la
/// app en segundo plano o cerrada. Debe ser una función top-level anotada y
/// registrarse con [FirebaseMessaging.onBackgroundMessage] antes de `runApp`.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb) return;

  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (error) {
    debugPrint('FCM background: no se pudo inicializar Firebase: $error');
    return;
  }

  final type = (message.data['type'] ?? '').toString().trim().toLowerCase();
  final isPriorityAlert =
      type == 'order_new' || type == 'order_ready' || type == 'customer_order';
  if (!isPriorityAlert) return;

  // Si el push trae bloque `notification`, Android ya lo muestra con el canal
  // de alta prioridad configurado en google-services/AndroidManifest. Evitamos
  // duplicar la alerta en ese caso.
  if (message.notification != null) return;

  // Mensaje sólo-datos: mostramos la alerta local de máxima prioridad.
  try {
    final notifications = FlutterLocalNotificationsPlugin();
    await notifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );

    final title = switch (type) {
      'order_new' => "K'OTEMAL · Nuevo pedido",
      'order_ready' => "K'OTEMAL · Pedido listo",
      _ => "K'OTEMAL · Tu pedido",
    };
    final body = message.data['body']?.toString() ?? 'Revisa la aplicación.';

    await notifications.show(
      DateTime.now().millisecondsSinceEpoch.remainder(1 << 31),
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          kotemalHighPriorityChannelId,
          kotemalHighPriorityChannelName,
          channelDescription: 'Avisos de pedidos con sonido y vibración',
          importance: Importance.max,
          priority: Priority.max,
          playSound: true,
          enableVibration: true,
          vibrationPattern: Int64List.fromList(<int>[0, 300, 150, 300]),
          visibility: NotificationVisibility.public,
          category: AndroidNotificationCategory.alarm,
          audioAttributesUsage: AudioAttributesUsage.alarm,
          autoCancel: true,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
    );
  } catch (error) {
    debugPrint('FCM background: no se pudo mostrar la alerta local: $error');
  }
}

/// Registro y sincronización de FCM con Supabase.
class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  static const MethodChannel _nativeChannel = MethodChannel(
    'kotemal/background_alerts',
  );

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  Future<void>? _initialization;
  bool _ready = false;

  /// Abre el seguimiento del pedido cuando se toca un push.
  void Function(int orderId)? onOrderTap;

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Debe llamarse antes de `runApp` para recibir pushes con la app cerrada.
  static void registerBackgroundHandler() {
    if (!isSupported) return;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }

  Future<void> initialize() {
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    if (!isSupported) return;

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
    } catch (error) {
      debugPrint('FCM: no se pudo inicializar Firebase: $error');
      _initialization = null;
      return;
    }

    try {
      await _localNotifications.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
    } catch (error) {
      debugPrint('FCM: no se pudo inicializar notificaciones locales: $error');
    }

    try {
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (error) {
      debugPrint('FCM: no se pudieron solicitar permisos: $error');
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions(
              alert: true,
              badge: true,
              sound: true,
            );
      } catch (error) {
        debugPrint('FCM: no se configuró la presentación en iOS: $error');
      }
    }

    FirebaseMessaging.onMessage.listen(_handleForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleMessageOpened);
    // Se usa el token FCM real (no el FID de `register()`), que es el que
    // consume la Edge Function `send-push-notification` en FCM v1.
    // ignore: deprecated_member_use
    FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      unawaited(syncTokenWithSupabase(token: token));
    });

    try {
      final initialMessage = await FirebaseMessaging.instance
          .getInitialMessage();
      if (initialMessage != null) _handleMessageOpened(initialMessage);
    } catch (error) {
      debugPrint('FCM: no se pudo leer el mensaje inicial: $error');
    }

    _ready = true;
    await syncTokenWithSupabase();
  }

  /// Guarda el token FCM en `profiles.fcm_token` del usuario autenticado.
  /// En invitados el token se adjunta al pedido como `customer_fcm_token`.
  Future<void> syncTokenWithSupabase({String? token}) async {
    if (!isSupported) return;
    if (!_ready) await initialize();
    if (!_ready) return;

    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) return;

      final fcmToken = token ?? await getCurrentToken();
      if (fcmToken == null || fcmToken.isEmpty) return;

      await client
          .from('profiles')
          .update({'fcm_token': fcmToken})
          .eq('id', user.id);
    } catch (error) {
      debugPrint('FCM: no se pudo sincronizar el token con Supabase: $error');
    }
  }

  /// Devuelve el token FCM actual para adjuntarlo a un pedido.
  Future<String?> getCurrentToken() async {
    if (!isSupported) return null;
    if (!_ready) await initialize();
    if (!_ready) return null;

    try {
      // ignore: deprecated_member_use
      return await FirebaseMessaging.instance.getToken();
    } catch (error) {
      debugPrint('FCM: no se pudo obtener el token: $error');
      return null;
    }
  }

  /// Reproduce la alerta nativa aunque la Activity no esté en primer plano.
  Future<void> playNativeAlert({String? ringtoneUri}) async {
    if (!isSupported) return;
    try {
      await _nativeChannel.invokeMethod<bool>('playRingtone', {
        'uri': ringtoneUri,
      });
    } catch (error) {
      debugPrint('FCM: no se pudo reproducir la alerta nativa: $error');
    }
  }

  void _handleForegroundMessage(RemoteMessage message) {
    // La app abierta ya recibe los cambios por Supabase Realtime
    // (`OrderBackgroundMonitor`), por lo que no duplicamos la notificación.
    debugPrint(
      'FCM foreground: ${message.data['type']} '
      'pedido ${message.data['order_id']}',
    );
  }

  void _handleMessageOpened(RemoteMessage message) {
    final orderId = int.tryParse(
      (message.data['order_id'] ?? '').toString().trim(),
    );
    if (orderId != null) onOrderTap?.call(orderId);
  }
}
