import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import 'core/constants/app_colors.dart';
import 'core/navigation/app_navigator.dart';
import 'core/services/announcement_background_worker.dart';
import 'core/services/customer_order_notification_service.dart';
import 'core/services/order_background_monitor.dart';
import 'core/services/push_notification_service.dart';
import 'core/services/supabase_service.dart';
import 'core/widgets/splash_screen.dart';
import 'features/orders/presentation/order_tracking_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Registra el handler de FCM antes de `runApp` para recibir pushes con la
  // app en segundo plano o cerrada.
  PushNotificationService.registerBackgroundHandler();

  // Al tocar una notificación de pedido, abre su seguimiento.
  CustomerOrderNotificationService.instance.onOrderTap = _openOrderTracking;
  PushNotificationService.instance.onOrderTap = _openOrderTracking;

  runApp(const ProviderScope(child: KotemalApp()));

  // Web solo usa los streams de Supabase de cada pantalla. En móvil, los
  // servicios secundarios ceden el primer frame y el arranque visual del menú.
  if (kIsWeb) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      Future.delayed(
        const Duration(milliseconds: 500),
        _initializeSecondaryServices,
      ),
    );
  });
}

void _openOrderTracking(int orderId) {
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) return;
  navigator.push(
    MaterialPageRoute(builder: (_) => OrderTrackingScreen(orderId: orderId)),
  );
}

Future<void> _initializeSecondaryServices() async {
  await SupabaseService.initialize();
  await PushNotificationService.instance.initialize();
  await CustomerOrderNotificationService.instance.init();
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    announcementTaskUniqueName,
    announcementTaskName,
    frequency: const Duration(minutes: 15),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );

  await OrderBackgroundMonitor.instance.start();
  Supabase.instance.client.auth.onAuthStateChange.listen((_) {
    OrderBackgroundMonitor.instance.refreshSession();
    unawaited(PushNotificationService.instance.syncTokenWithSupabase());
  });
}

class KotemalApp extends StatelessWidget {
  const KotemalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "K'OTEMAL",
      navigatorKey: appNavigatorKey,
      debugShowCheckedModeBanner: false,
      locale: const Locale('es', 'GT'),
      supportedLocales: const [Locale('es', 'GT'), Locale('es')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          secondary: AppColors.secondary,
        ),
        scaffoldBackgroundColor: AppColors.background,
      ),
      home: const SplashScreen(),
    );
  }
}
