import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/api_constants.dart';

abstract final class SupabaseService {
  static Future<void>? _initialization;
  static bool _initialized = false;

  static bool get isConfigured =>
      ApiConstants.supabaseUrl.isNotEmpty &&
      ApiConstants.supabasePublishableKey.isNotEmpty;

  static Future<void> initialize() async {
    if (_initialized) return;

    final pending = _initialization ??= _initialize();
    try {
      await pending;
      _initialized = true;
    } catch (_) {
      if (identical(_initialization, pending)) _initialization = null;
      rethrow;
    }
  }

  static Future<void> _initialize() async {
    if (!isConfigured) {
      throw StateError(
        'Supabase no está configurado. Ejecuta la app con '
        '--dart-define=SUPABASE_URL=<url> '
        '--dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable-key>.',
      );
    }

    await Supabase.initialize(
      url: ApiConstants.supabaseUrl,
      publishableKey: ApiConstants.supabasePublishableKey,
    );
  }

  static SupabaseClient get client => Supabase.instance.client;

  static User? get currentUser => client.auth.currentUser;

  static Session? get currentSession => client.auth.currentSession;
}
