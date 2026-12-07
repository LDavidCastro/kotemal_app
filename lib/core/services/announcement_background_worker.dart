import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '../constants/api_constants.dart';
import 'customer_order_notification_service.dart';

const announcementTaskName = 'checkAnnouncementsTask';
const announcementTaskUniqueName = 'kotemal_announcements_sync';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != announcementTaskName && task != announcementTaskUniqueName) {
      return true;
    }

    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    try {
      await Supabase.initialize(
        url: ApiConstants.supabaseUrl,
        publishableKey: ApiConstants.supabasePublishableKey,
      );
      final preferences = await SharedPreferences.getInstance();
      final response = await Supabase.instance.client
          .from('announcements')
          .select('id, title, message')
          .eq('is_active', true)
          .eq('send_push_on_open', true)
          .order('id', ascending: false)
          .limit(1);
      if (response.isEmpty) return true;

      final announcement = response.first;
      final announcementId = (announcement['id'] as num?)?.toInt();
      if (announcementId == null) return true;

      await preferences.reload();
      if (preferences.getInt('notified_announcement_id') == announcementId) {
        return true;
      }

      await preferences.setInt('notified_announcement_id', announcementId);
      await _showBackgroundAnnouncement(
        title: announcement['title']?.toString() ?? "K'OTEMAL",
        message: announcement['message']?.toString() ?? '',
      );
    } catch (error) {
      debugPrint('Error en la tarea de comunicados: $error');
    }
    return true;
  });
}

Future<void> _showBackgroundAnnouncement({
  required String title,
  required String message,
}) async {
  final plugin = FlutterLocalNotificationsPlugin();
  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const darwinSettings = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
  );
  await plugin.initialize(
    const InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    ),
  );

  final android = plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.createNotificationChannel(
    const AndroidNotificationChannel(
      CustomerOrderNotificationService.channelId,
      CustomerOrderNotificationService.channelName,
      description: CustomerOrderNotificationService.channelDescription,
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    ),
  );

  await plugin.show(
    CustomerOrderNotificationService.announcementNotificationId,
    title,
    message,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        CustomerOrderNotificationService.channelId,
        CustomerOrderNotificationService.channelName,
        channelDescription: CustomerOrderNotificationService.channelDescription,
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
}
