import 'dart:async';

import 'package:flutter/material.dart';

enum AppMessageType { success, error, warning, info }

abstract final class AppNotifications {
  static const _fallbackMessage =
      'Ocurrió un error inesperado. Inténtalo de nuevo.';

  static _ActiveAppNotification? _activeNotification;

  static String translateToSpanish(dynamic raw) {
    final original = raw?.toString().trim() ?? '';
    if (original.isEmpty) return _fallbackMessage;

    final normalized = original.toLowerCase();

    if (normalized.contains('invalid login credentials')) {
      return 'Correo o contraseña incorrectos.';
    }
    if (normalized.contains('email not confirmed')) {
      return 'Debes confirmar tu correo electrónico antes de iniciar sesión.';
    }
    if (normalized.contains('user already registered')) {
      return 'Este correo ya está registrado. Inicia sesión para continuar.';
    }
    if (normalized.contains('password should be at least')) {
      final length = RegExp(
        r'password should be at least\s+(\d+)',
        caseSensitive: false,
      ).firstMatch(original)?.group(1);
      return 'La contraseña debe tener al menos ${length ?? '6'} caracteres.';
    }
    if (normalized.contains('unable to validate email')) {
      return 'El correo electrónico no es válido. Revísalo e inténtalo de nuevo.';
    }
    if (normalized.contains('email rate limit exceeded')) {
      return 'Se enviaron demasiados correos. Espera un momento e inténtalo de nuevo.';
    }
    if (normalized.contains('jwt expired')) {
      return 'Tu sesión expiró. Inicia sesión de nuevo.';
    }
    if (normalized.contains('refresh_token_not_found')) {
      return 'No se pudo recuperar tu sesión. Inicia sesión de nuevo.';
    }

    if (normalized.contains('violates row-level security') ||
        normalized.contains('permission denied')) {
      return 'No tienes permiso para realizar esta acción.';
    }
    if (normalized.contains('duplicate key')) {
      return 'Ya existe un registro con estos datos.';
    }
    if (normalized.contains('channelerror')) {
      return 'Se perdió la conexión en tiempo real. Inténtalo de nuevo.';
    }
    if (normalized.contains('timedout') ||
        normalized.contains('timed out') ||
        normalized.contains('timeoutexception')) {
      return 'La conexión tardó demasiado. Inténtalo de nuevo.';
    }

    if (normalized.contains('socketexception') ||
        normalized.contains('failed host lookup')) {
      return 'No hay conexión a internet. Revisa tu conexión e inténtalo de nuevo.';
    }
    if (normalized.contains('clientexception')) {
      return 'No se pudo conectar con el servidor. Revisa tu conexión e inténtalo de nuevo.';
    }

    if (normalized.contains('location services are disabled')) {
      return 'Los servicios de ubicación están desactivados. Actívalos para continuar.';
    }
    if (normalized.contains('permanently denied')) {
      return 'Los permisos de ubicación fueron denegados permanentemente. Habilítalos en la configuración.';
    }
    if (normalized.contains('location permissions are denied')) {
      return 'Los permisos de ubicación fueron denegados. Autorízalos para continuar.';
    }

    if (normalized.contains('debe ser auto, open o closed')) {
      return 'El modo debe ser automático, abierto o cerrado.';
    }
    if (normalized.contains('debe estar entre 0 y 23')) {
      return 'La hora debe estar entre 0 y 23.';
    }
    if (normalized.contains('debe estar entre 0 y 59')) {
      return 'Los minutos deben estar entre 0 y 59.';
    }

    final cleaned = _cleanTechnicalPrefixes(original);
    if (cleaned.isEmpty) return _fallbackMessage;

    return _looksLikeSpanish(cleaned) ? cleaned : _fallbackMessage;
  }

  static String _cleanTechnicalPrefixes(String value) {
    var message = value.trim();
    message = message.replaceFirst(
      RegExp(r'^(?:Exception:\s*)+', caseSensitive: false),
      '',
    );
    message = message.replaceFirst(
      RegExp(
        r'^(?:AuthException|PostgrestException)(?:\(|\s*:\s*)\s*',
        caseSensitive: false,
      ),
      '',
    );
    message = message.replaceFirst(
      RegExp(r'^Bad state:\s*', caseSensitive: false),
      '',
    );

    final argumentPrefix = RegExp(
      r'^Invalid argument(?:\(s\))?(?:\s*\([^)]*\))?:\s*',
      caseSensitive: false,
    );
    if (argumentPrefix.hasMatch(message)) {
      message = message.replaceFirst(argumentPrefix, '');
      message = message.replaceFirst(RegExp(r':\s*[^:]*$'), '');
    }

    final messageField = RegExp(
      r'(?:^|,\s*)message:\s*(.*?)(?=,\s*(?:statusCode|errorCode|code|details|hint)\s*:|$)',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(message);
    if (messageField != null) {
      message = messageField.group(1) ?? '';
    }

    return message.replaceAll(RegExp(r'\)+$'), '').trim();
  }

  static bool _looksLikeSpanish(String message) {
    final normalized = message.toLowerCase();
    if (RegExp(r'[áéíóúüñ¿¡]').hasMatch(normalized)) return true;

    return RegExp(
      r'\b(?:al|completa|con|cuenta|de|del|debe|debes|desconocido|el|encontrado|es|esta|este|estas|estos|hay|inesperado|ingresa|intenta|la|las|los|no|para|pedido|permiso|producto|se|sin|su|sus|tu|tus|un|una|usuario|verifica)\b',
    ).hasMatch(normalized);
  }

  static void show(
    BuildContext context,
    String message, {
    AppMessageType type = AppMessageType.info,
    Duration duration = const Duration(milliseconds: 2800),
  }) {
    if (!context.mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    _activeNotification?.remove();
    final notification = _ActiveAppNotification(
      overlay: overlay,
      message: message,
      type: type,
      duration: duration,
    );
    _activeNotification = notification;
    notification.show();
  }
}

class _ActiveAppNotification {
  _ActiveAppNotification({
    required OverlayState overlay,
    required this.message,
    required this.type,
    required this.duration,
  }) : _overlay = overlay {
    _controller = AnimationController(
      vsync: overlay,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 170),
    );
    _entry = OverlayEntry(
      builder: (_) => _AppNotificationCard(
        message: message,
        type: type,
        opacity: CurvedAnimation(
          parent: _controller,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
        scale: Tween<double>(begin: 0.9, end: 1).animate(
          CurvedAnimation(
            parent: _controller,
            curve: Curves.easeOutBack,
            reverseCurve: Curves.easeInCubic,
          ),
        ),
        onDismiss: dismiss,
      ),
    );
  }

  final OverlayState _overlay;
  final String message;
  final AppMessageType type;
  final Duration duration;
  late final AnimationController _controller;
  late final OverlayEntry _entry;
  Timer? _timer;
  bool _isClosing = false;
  bool _isRemoved = false;

  void show() {
    _overlay.insert(_entry);
    unawaited(_controller.forward());
    _timer = Timer(duration, dismiss);
  }

  void dismiss() {
    if (_isClosing || _isRemoved) return;
    _isClosing = true;
    _timer?.cancel();
    unawaited(_reverseAndRemove());
  }

  Future<void> _reverseAndRemove() async {
    try {
      await _controller.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    remove();
  }

  void remove() {
    if (_isRemoved) return;
    _isRemoved = true;
    _timer?.cancel();
    if (_entry.mounted) _entry.remove();
    _controller.dispose();
    if (identical(AppNotifications._activeNotification, this)) {
      AppNotifications._activeNotification = null;
    }
  }
}

class _AppNotificationCard extends StatelessWidget {
  const _AppNotificationCard({
    required this.message,
    required this.type,
    required this.opacity,
    required this.scale,
    required this.onDismiss,
  });

  final String message;
  final AppMessageType type;
  final Animation<double> opacity;
  final Animation<double> scale;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final color = switch (type) {
      AppMessageType.success => const Color(0xFF2E7D32),
      AppMessageType.error => const Color(0xFFC62828),
      AppMessageType.warning => const Color(0xFFEF6C00),
      AppMessageType.info => const Color(0xFFC25229),
    };
    final icon = switch (type) {
      AppMessageType.success => Icons.check_circle_rounded,
      AppMessageType.error => Icons.error_rounded,
      AppMessageType.warning => Icons.warning_amber_rounded,
      AppMessageType.info => Icons.info_rounded,
    };

    return Positioned.fill(
      child: FadeTransition(
        opacity: opacity,
        child: Material(
          color: Colors.black.withValues(alpha: 0.25),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: ScaleTransition(
                      scale: scale,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 30,
                              spreadRadius: 2,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: onDismiss,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 26,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(icon, size: 38, color: color),
                                  const SizedBox(height: 14),
                                  Text(
                                    message,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFF352720),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
