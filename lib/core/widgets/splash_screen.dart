import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/menu/data/menu_provider.dart';
import '../../features/menu/presentation/menu_screen.dart';
import '../constants/app_colors.dart';
import '../services/supabase_service.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _titleOpacity;
  late final Animation<double> _subtitleOpacity;
  late final Animation<double> _loaderOpacity;
  bool _hasStartupError = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _logoScale = Tween<double>(begin: 0.82, end: 1).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0, 0.8, curve: Curves.easeOutBack),
      ),
    );
    _logoOpacity = _staggeredOpacity(0, 0.55);
    _titleOpacity = _staggeredOpacity(0.35, 0.72);
    _subtitleOpacity = _staggeredOpacity(0.55, 0.86);
    _loaderOpacity = _staggeredOpacity(0.76, 1);

    _controller.forward();
    unawaited(_start());
  }

  Animation<double> _staggeredOpacity(double begin, double end) {
    return Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Interval(begin, end, curve: Curves.easeOut),
      ),
    );
  }

  Future<void> _start() async {
    final minimumAnimation = Future<void>.delayed(
      const Duration(milliseconds: 3500),
    );

    try {
      await Future.wait<void>([minimumAnimation, _prepareApp()]);
    } catch (_) {
      if (mounted) setState(() => _hasStartupError = true);
      return;
    }

    if (!mounted) return;
    unawaited(
      Navigator.of(context).pushReplacement(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 500),
          pageBuilder: (_, _, _) => const MenuScreen(),
          transitionsBuilder: (_, animation, _, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
    );
  }

  Future<void> _prepareApp() async {
    await SupabaseService.initialize();
    if (!mounted) return;

    // Escucha el mismo provider del menú. Si hay caché, la primera emisión es
    // inmediata; la actualización de red continúa después de entrar al menú.
    await ref.read(menuListProvider.future);
  }

  void _retry() {
    ref.invalidate(menuListProvider);
    setState(() => _hasStartupError = false);
    _controller
      ..reset()
      ..forward();
    unawaited(_start());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeTransition(
                  opacity: _logoOpacity,
                  child: ScaleTransition(
                    scale: _logoScale,
                    child: Container(
                      width: 140,
                      height: 140,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primary.withValues(alpha: 0.16),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/images/logo.png',
                          width: 140,
                          height: 140,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 30),
                FadeTransition(
                  opacity: _titleOpacity,
                  child: const Text(
                    "K'OTEMAL",
                    style: TextStyle(
                      color: AppColors.primary,
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 3,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                FadeTransition(
                  opacity: _subtitleOpacity,
                  child: const Text(
                    'Comida local, entregada a tu puerta.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(height: 34),
                if (_hasStartupError)
                  Column(
                    children: [
                      const Text(
                        'No pudimos cargar el menú. Revisa tu conexión.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _retry,
                        child: const Text('Reintentar'),
                      ),
                    ],
                  )
                else
                  FadeTransition(
                    opacity: _loaderOpacity,
                    child: const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
