import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/formatters.dart';

enum StoreHoursState { open, early, closed }

@immutable
class StoreHoursSettings {
  static const int defaultOpenHour = 17;
  static const int defaultOpenMinute = 0;
  static const int defaultCloseHour = 22;
  static const int defaultCloseMinute = 0;

  final int openHour;
  final int openMinute;
  final int closeHour;
  final int closeMinute;
  final String manualOverride;
  final String reportPhone1;
  final String reportPhone2;
  final String businessPhone;

  const StoreHoursSettings({
    this.openHour = defaultOpenHour,
    this.openMinute = defaultOpenMinute,
    this.closeHour = defaultCloseHour,
    this.closeMinute = defaultCloseMinute,
    this.manualOverride = 'auto',
    this.reportPhone1 = '',
    this.reportPhone2 = '',
    this.businessPhone = '',
  });

  StoreHoursSettings copyWith({
    int? openHour,
    int? openMinute,
    int? closeHour,
    int? closeMinute,
    String? manualOverride,
    String? reportPhone1,
    String? reportPhone2,
    String? businessPhone,
  }) {
    return StoreHoursSettings(
      openHour: openHour ?? this.openHour,
      openMinute: openMinute ?? this.openMinute,
      closeHour: closeHour ?? this.closeHour,
      closeMinute: closeMinute ?? this.closeMinute,
      manualOverride: manualOverride ?? this.manualOverride,
      reportPhone1: reportPhone1 ?? this.reportPhone1,
      reportPhone2: reportPhone2 ?? this.reportPhone2,
      businessPhone: businessPhone ?? this.businessPhone,
    );
  }

  factory StoreHoursSettings.fromMap(Map<String, dynamic> map) {
    return StoreHoursSettings(
      openHour: _readBoundedInt(
        map['open_hour'],
        min: 0,
        max: 23,
        fallback: defaultOpenHour,
      ),
      openMinute: _readBoundedInt(
        map['open_minute'],
        min: 0,
        max: 59,
        fallback: defaultOpenMinute,
      ),
      closeHour: _readBoundedInt(
        map['close_hour'],
        min: 0,
        max: 23,
        fallback: defaultCloseHour,
      ),
      closeMinute: _readBoundedInt(
        map['close_minute'],
        min: 0,
        max: 59,
        fallback: defaultCloseMinute,
      ),
      manualOverride: switch (map['manual_override']?.toString()) {
        'open' => 'open',
        'closed' => 'closed',
        _ => 'auto',
      },
      reportPhone1: map['report_phone_1']?.toString().trim() ?? '',
      reportPhone2: map['report_phone_2']?.toString().trim() ?? '',
      businessPhone: map['business_phone']?.toString().trim() ?? '',
    );
  }

  static int _readBoundedInt(
    dynamic value, {
    required int min,
    required int max,
    required int fallback,
  }) {
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed == null || parsed < min || parsed > max) return fallback;
    return parsed;
  }
}

@immutable
class StoreHoursStatus {
  final StoreHoursState state;
  final StoreHoursSettings settings;
  final DateTime openingAt;
  final DateTime closingAt;
  final Duration? timeUntilOpen;
  final DateTime? estimatedReadyAt;

  const StoreHoursStatus({
    required this.state,
    required this.settings,
    required this.openingAt,
    required this.closingAt,
    this.timeUntilOpen,
    this.estimatedReadyAt,
  });

  bool get isOpen => state == StoreHoursState.open;
  bool get isEarly => state == StoreHoursState.early;
  bool get isClosed => state == StoreHoursState.closed;

  String get openingTimeLabel => Formatters.time12h(openingAt);
  String get closingTimeLabel => Formatters.time12h(closingAt);
  String? get estimatedReadyTimeLabel =>
      estimatedReadyAt == null ? null : Formatters.time12h(estimatedReadyAt!);

  String get badgeLabel => switch (state) {
    StoreHoursState.open => 'ABIERTO',
    StoreHoursState.early => 'PRE-ORDEN / ABRE A LAS $openingTimeLabel',
    StoreHoursState.closed => 'CERRADO',
  };

  String get timeUntilOpenLabel {
    final duration = timeUntilOpen;
    if (duration == null) return '';
    final totalMinutes = (duration.inSeconds + 59) ~/ 60;
    return '${totalMinutes ~/ 60} h ${totalMinutes % 60} min';
  }

  String get preOrderNotePrefix => '[PRE-ORDEN · Apertura $openingTimeLabel]';
}

/// Consulta el horario, usa caché para validaciones y escucha cambios en vivo.
class StoreHoursService {
  static const cacheDuration = Duration(seconds: 30);
  static final StoreHoursService instance = StoreHoursService._();

  StoreHoursService._();

  factory StoreHoursService() => instance;

  StoreHoursSettings? _cachedSettings;
  DateTime? _lastFetchAt;
  Future<StoreHoursSettings>? _pendingRequest;

  /// Entrega primero el valor actual y después los cambios de Realtime.
  Stream<StoreHoursSettings> watchStoreSettings() async* {
    final cachedSettings = _cachedSettings;
    if (cachedSettings != null) yield cachedSettings;

    final initialSettings = await getSettings();
    yield initialSettings;

    try {
      final realtimeSettings = Supabase.instance.client
          .from('store_settings')
          .stream(primaryKey: ['id'])
          .eq('id', 1);
      await for (final rows in realtimeSettings) {
        if (rows.isEmpty) continue;
        final settings = StoreHoursSettings.fromMap(rows.first);
        _cachedSettings = settings;
        _lastFetchAt = DateTime.now();
        yield settings;
      }
    } catch (error) {
      debugPrint('No se pudo escuchar store_settings en tiempo real: $error');
    }
  }

  Stream<StoreHoursStatus> watchStoreStatus() {
    late StreamController<StoreHoursStatus> controller;
    StreamSubscription<StoreHoursSettings>? settingsSubscription;
    Timer? clockTimer;
    var currentSettings = _cachedSettings ?? const StoreHoursSettings();

    void emitCurrentStatus() {
      if (controller.isClosed) return;
      controller.add(evaluate(currentSettings, DateTime.now()));
    }

    controller = StreamController<StoreHoursStatus>(
      onListen: () {
        emitCurrentStatus();
        settingsSubscription = watchStoreSettings().listen((settings) {
          currentSettings = settings;
          emitCurrentStatus();
        });
        clockTimer = Timer.periodic(
          const Duration(seconds: 15),
          (_) => emitCurrentStatus(),
        );
      },
      onCancel: () async {
        clockTimer?.cancel();
        await settingsSubscription?.cancel();
      },
    );
    return controller.stream;
  }

  Future<StoreHoursStatus> getCurrentStatus({bool forceRefresh = false}) async {
    final settings = await getSettings(forceRefresh: forceRefresh);
    return evaluate(settings, DateTime.now());
  }

  Future<StoreHoursSettings> getSettings({bool forceRefresh = false}) async {
    final lastFetchAt = _lastFetchAt;
    final cachedSettings = _cachedSettings;
    if (!forceRefresh &&
        lastFetchAt != null &&
        cachedSettings != null &&
        DateTime.now().difference(lastFetchAt) < cacheDuration) {
      return cachedSettings;
    }

    final pendingRequest = _pendingRequest;
    if (pendingRequest != null && !forceRefresh) return pendingRequest;

    final request = _fetchSettings();
    _pendingRequest = request;
    try {
      final settings = await request;
      _cachedSettings = settings;
      _lastFetchAt = DateTime.now();
      return settings;
    } finally {
      if (identical(_pendingRequest, request)) _pendingRequest = null;
    }
  }

  Future<StoreHoursSettings> _fetchSettings() async {
    try {
      final response = await Supabase.instance.client
          .from('store_settings')
          .select(
            'open_hour, open_minute, close_hour, close_minute, manual_override, '
            'report_phone_1, report_phone_2, business_phone',
          )
          .eq('id', 1)
          .maybeSingle();

      if (response == null) {
        return _cachedSettings ?? const StoreHoursSettings();
      }
      return StoreHoursSettings.fromMap(response);
    } catch (error) {
      debugPrint('No se pudo consultar store_settings: $error');
      return _cachedSettings ?? const StoreHoursSettings();
    }
  }

  static String? normalizeWhatsAppPhone(String? phone) {
    final digits = phone?.replaceAll(RegExp(r'\D'), '') ?? '';
    if (digits.isEmpty) return null;
    return digits.length == 8 ? '502$digits' : digits;
  }

  /// El teléfono del local puede quedar vacío para desactivar el contacto,
  /// pero si tiene valor debe contener al menos 8 dígitos.
  static bool isValidBusinessPhone(String? phone) {
    final digits = phone?.replaceAll(RegExp(r'\D'), '') ?? '';
    return digits.isEmpty || digits.length >= 8;
  }

  Future<void> updateBusinessPhone(String? phone) async {
    final trimmed = phone?.trim() ?? '';
    if (!isValidBusinessPhone(trimmed)) {
      throw ArgumentError.value(
        phone,
        'phone',
        'El teléfono debe tener al menos 8 dígitos o quedar vacío.',
      );
    }

    await _ensureAdmin(
      'Solo un administrador puede modificar el teléfono del local.',
    );
    await _updateSettings({'business_phone': trimmed});
  }

  Future<void> updateReportPhones({
    required String reportPhone1,
    required String reportPhone2,
  }) async {
    await _ensureAdmin(
      'Solo un administrador puede modificar los números de reporte.',
    );

    await _updateSettings({
      'report_phone_1': reportPhone1.trim(),
      'report_phone_2': reportPhone2.trim(),
    });
  }

  Future<void> _ensureAdmin(String message) async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) {
      throw StateError('Debes iniciar sesión como administrador.');
    }

    final profile = await client
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .maybeSingle();
    if (profile?['role']?.toString() != 'admin') {
      throw StateError(message);
    }
  }

  Future<void> updateManualOverride(String manualOverride) async {
    if (!const {'auto', 'open', 'closed'}.contains(manualOverride)) {
      throw ArgumentError.value(
        manualOverride,
        'manualOverride',
        'Debe ser auto, open o closed',
      );
    }
    await _updateSettings({'manual_override': manualOverride});
  }

  Future<void> updateHours({
    required int openHour,
    required int openMinute,
    required int closeHour,
    required int closeMinute,
  }) {
    for (final hour in [openHour, closeHour]) {
      if (hour < 0 || hour > 23) {
        throw ArgumentError.value(hour, 'hour', 'Debe estar entre 0 y 23');
      }
    }
    for (final minute in [openMinute, closeMinute]) {
      if (minute < 0 || minute > 59) {
        throw ArgumentError.value(minute, 'minute', 'Debe estar entre 0 y 59');
      }
    }

    return _updateSettings({
      'open_hour': openHour,
      'open_minute': openMinute,
      'close_hour': closeHour,
      'close_minute': closeMinute,
    });
  }

  Future<void> _updateSettings(Map<String, dynamic> values) async {
    await Supabase.instance.client
        .from('store_settings')
        .update(values)
        .eq('id', 1);
    _lastFetchAt = null;
    await getSettings(forceRefresh: true);
  }

  /// Evalúa el horario local, incluidos los cierres posteriores a medianoche.
  static StoreHoursStatus evaluate(StoreHoursSettings settings, DateTime now) {
    final localNow = now.toLocal();
    final nowMin = localNow.hour * 60 + localNow.minute;
    final openMin = settings.openHour * 60 + settings.openMinute;
    final closeMin = settings.closeHour * 60 + settings.closeMinute;
    final crossesMidnight = closeMin <= openMin;

    var openingAt = DateTime(
      localNow.year,
      localNow.month,
      localNow.day,
      settings.openHour,
      settings.openMinute,
    );
    var closingAt = DateTime(
      localNow.year,
      localNow.month,
      localNow.day,
      settings.closeHour,
      settings.closeMinute,
    );

    if (crossesMidnight) {
      if (nowMin < closeMin) {
        openingAt = DateTime(
          localNow.year,
          localNow.month,
          localNow.day - 1,
          settings.openHour,
          settings.openMinute,
        );
      } else {
        closingAt = DateTime(
          localNow.year,
          localNow.month,
          localNow.day + 1,
          settings.closeHour,
          settings.closeMinute,
        );
      }
    }

    final StoreHoursState state;
    if (settings.manualOverride == 'open') {
      state = StoreHoursState.open;
    } else if (settings.manualOverride == 'closed') {
      state = StoreHoursState.closed;
    } else if (crossesMidnight) {
      state = nowMin >= openMin || nowMin < closeMin
          ? StoreHoursState.open
          : StoreHoursState.early;
    } else if (nowMin >= openMin && nowMin < closeMin) {
      state = StoreHoursState.open;
    } else if (nowMin < openMin) {
      state = StoreHoursState.early;
    } else {
      state = StoreHoursState.closed;
    }

    return StoreHoursStatus(
      state: state,
      settings: settings,
      openingAt: openingAt,
      closingAt: closingAt,
      timeUntilOpen: state == StoreHoursState.early
          ? openingAt.difference(localNow)
          : null,
      estimatedReadyAt: state == StoreHoursState.early
          ? openingAt.add(const Duration(minutes: 20))
          : null,
    );
  }
}
