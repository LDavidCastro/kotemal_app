import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/utils/app_notifications.dart';
import '../data/menu_provider.dart';
import '../domain/product.dart';
import '../../admin/presentation/admin_hub_screen.dart';
import '../../admin/presentation/product_edit_screen.dart';
import '../../auth/presentation/auth_screen.dart';
import '../../auth/presentation/profile_screen.dart';
import '../../cart/presentation/cart_controller.dart';
import '../../cart/presentation/cart_screen.dart';
import 'product_customization_dialog.dart';
import '../../../core/utils/image_focus_helper.dart';

import '../../../core/models/reward_tier.dart';
import '../../../core/services/guest_orders_service.dart';
import '../../../core/services/order_background_monitor.dart';
import '../../../core/services/store_hours_service.dart';
import '../../../core/utils/formatters.dart';
import '../../orders/presentation/order_tracking_screen.dart';

enum _ContactAction { call, whatsapp }

class MenuScreen extends ConsumerStatefulWidget {
  const MenuScreen({super.key});

  @override
  ConsumerState<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends ConsumerState<MenuScreen> {
  final _supabase = Supabase.instance.client;
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _cartButtonKey = GlobalKey();
  bool _isSearching = false;
  String _searchQuery = '';
  String _userRole = 'cliente';
  List<String> _allowedModules = const [];
  List<Map<String, dynamic>> _promoBanners = const [];
  SharedPreferences? _announcementPreferences;
  int? _dismissedAnnouncementId;
  bool _secondaryDataEnabled = false;
  Object? _lastMenuError;
  late final Stream<List<Map<String, dynamic>>> _announcementsStream = _supabase
      .from('announcements')
      .stream(primaryKey: ['id'])
      .order('id', ascending: false);
  late final Stream<StoreHoursStatus> _storeHoursStream = StoreHoursService()
      .watchStoreStatus();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _secondaryDataEnabled = true);
      unawaited(
        Future.wait<void>([
          _checkRole(refreshMonitor: false),
          _loadPromoBanners(),
          _loadAnnouncementPreferences(),
        ]),
      );
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  List<Product> _productsForCategory(List<Product> products, String category) {
    return products
        .where(
          (product) => product.category.trim().toLowerCase().contains(category),
        )
        .toList();
  }

  List<Product> _globalSearchResults(List<Product> products) {
    final query = _searchQuery.trim().toLowerCase();
    return products.where((product) {
      return product.name.toLowerCase().contains(query) ||
          (product.description ?? '').toLowerCase().contains(query) ||
          product.category.toLowerCase().contains(query);
    }).toList();
  }

  void _openSearch() {
    setState(() => _isSearching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isSearching) _searchFocusNode.requestFocus();
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
    _searchFocusNode.requestFocus();
  }

  void _closeSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchQuery = '';
      _isSearching = false;
    });
  }

  Widget _buildSearchField() {
    return Padding(
      key: const ValueKey('global_search_field'),
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE8E8ED)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: TextField(
          controller: _searchController,
          focusNode: _searchFocusNode,
          autofocus: true,
          onChanged: (value) => setState(() => _searchQuery = value),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Buscar en todo el menú...',
            prefixIcon: const Icon(Icons.search, color: AppColors.secondary),
            suffixIcon: IconButton(
              tooltip: 'Cerrar búsqueda',
              onPressed: _closeSearch,
              icon: const Icon(Icons.close),
            ),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadPromoBanners() async {
    try {
      final response = await Supabase.instance.client
          .from('promo_banners')
          .select('id, title, subtitle, image_url, product_id, sort_order')
          .eq('is_active', true)
          .order('sort_order', ascending: false)
          .order('id', ascending: false);
      if (mounted) {
        setState(() {
          _promoBanners = List<Map<String, dynamic>>.from(response);
        });
      }
    } catch (_) {
      // Las promociones son complementarias: un error no debe bloquear el menú.
    }
  }

  Future<void> _loadAnnouncementPreferences() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _announcementPreferences = preferences;
      _dismissedAnnouncementId = preferences.getInt(
        'dismissed_announcement_id',
      );
    });
  }

  Map<String, dynamic>? _latestActiveAnnouncement(
    List<Map<String, dynamic>>? announcements,
  ) {
    if (announcements == null) return null;
    for (final announcement in announcements) {
      if (announcement['is_active'] == true) return announcement;
    }
    return null;
  }

  Future<void> _dismissAnnouncement(int announcementId) async {
    setState(() => _dismissedAnnouncementId = announcementId);
    await _announcementPreferences?.setInt(
      'dismissed_announcement_id',
      announcementId,
    );
  }

  Future<void> _checkRole({bool refreshMonitor = true}) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      if (mounted) {
        setState(() {
          _userRole = 'cliente';
          _allowedModules = const [];
        });
      }
      if (!kIsWeb && refreshMonitor) {
        await OrderBackgroundMonitor.instance.refreshSession();
      }
      return;
    }

    try {
      final res = await Supabase.instance.client
          .from('profiles')
          .select('role, allowed_modules')
          .eq('id', user.id)
          .maybeSingle();

      if (mounted && res != null) {
        setState(() {
          _userRole = (res['role'] ?? 'cliente').toString();
          _allowedModules = _parseModules(res['allowed_modules']);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _userRole = 'cliente';
          _allowedModules = const [];
        });
      }
    }

    if (!kIsWeb && refreshMonitor) {
      await OrderBackgroundMonitor.instance.refreshSession();
    }
  }

  List<String> _parseModules(dynamic value) {
    if (value == null) return const [];
    if (value is List) {
      return value.map((e) => e.toString()).toList();
    }
    return const [];
  }

  String _formatOrderTime(dynamic createdAt) {
    final raw = createdAt?.toString();
    if (raw == null) return '--:--';

    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return '--:--';

    final hh = date.hour.toString().padLeft(2, '0');
    final mm = date.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'pendiente':
        return Colors.orange;
      case 'en cocina':
        return Colors.deepOrange;
      case 'listo':
        return Colors.green;
      case 'en camino':
        return Colors.blue;
      case 'entregado':
        return Colors.teal;
      case 'cancelado':
        return Colors.red;
      default:
        return Colors.blueGrey;
    }
  }

  Widget _buildStatusBadge(String label, String status) {
    final color = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  /// Despliega el modal de pedidos del día, tanto para invitados como para clientes registrados
  void _showOrdersModal(BuildContext context) async {
    final currentUser = Supabase.instance.client.auth.currentUser;
    final bool isGuest = currentUser == null;

    final now = DateTime.now();
    final startOfDayIso = DateTime(
      now.year,
      now.month,
      now.day,
    ).toUtc().toIso8601String();

    List<int> guestOrderIds = [];
    if (isGuest) {
      guestOrderIds = await GuestOrdersService.getSavedOrderIds();
      if (!context.mounted) return;

      if (guestOrderIds.isEmpty) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Sin pedidos hoy'),
            content: const Text(
              'Aún no has realizado pedidos desde este dispositivo el día de hoy.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
        return;
      }
    }

    if (!context.mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        // Solo pedidos realizados hoy, según si está autenticado o es invitado
        final ordersFuture = isGuest
            ? Supabase.instance.client
                  .from('orders')
                  .select(
                    'id, total, status, delivery_type, created_at, customer_name, estimated_ready_at',
                  )
                  .inFilter('id', guestOrderIds)
                  .gte('created_at', startOfDayIso)
                  .order('id', ascending: false)
            : Supabase.instance.client
                  .from('orders')
                  .select(
                    'id, total, status, delivery_type, created_at, customer_name, estimated_ready_at',
                  )
                  .eq('customer_id', currentUser.id)
                  .gte('created_at', startOfDayIso)
                  .order('id', ascending: false);

        return Container(
          height: MediaQuery.of(ctx).size.height * 0.72,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isGuest ? 'Pedidos de Hoy (Invitado)' : 'Pedidos de Hoy',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              if (isGuest)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline, size: 20, color: Colors.orange),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Pedidos guardados en este dispositivo. Inicia sesión para guardar tu historial en la nube y ganar puntos.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              const Divider(),
              Expanded(
                child: FutureBuilder(
                  future: ordersFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final orders = snapshot.data ?? [];
                    if (orders.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.receipt_long_outlined,
                                size: 48,
                                color: Colors.grey,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'No tienes pedidos realizados hoy.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              if (!isGuest) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Puedes revisar tu historial completo en Mi Perfil -> Mis Pedidos.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: orders.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final ord = orders[index];
                        final id = ord['id'] as int;
                        final total = ord['total'];
                        final rawStatus =
                            ord['status']?.toString().trim().toLowerCase() ??
                            'pendiente';
                        final st = rawStatus.toUpperCase();
                        final type = ord['delivery_type'] ?? 'domicilio';
                        final customerName =
                            ord['customer_name']?.toString().trim() ?? '';
                        final modeLabel = type == 'domicilio'
                            ? 'A Domicilio'
                            : (type == 'local' ? 'En Mesa' : 'Para Llevar');
                        final titleText = [
                          if (customerName.isNotEmpty) customerName,
                          modeLabel,
                          'Q$total',
                        ].join(' • ');
                        final estimatedReadyAt = DateTime.tryParse(
                          ord['estimated_ready_at']?.toString() ?? '',
                        );
                        final statusLabel =
                            rawStatus != 'entregado' && estimatedReadyAt != null
                            ? '$st · Est. ${Formatters.time12h(estimatedReadyAt)}'
                            : st;

                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.surface,
                            child: Icon(
                              type == 'domicilio'
                                  ? Icons.delivery_dining
                                  : (type == 'local'
                                        ? Icons.table_restaurant
                                        : Icons.takeout_dining),
                              color: AppColors.secondary,
                            ),
                          ),
                          title: Text(
                            titleText,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Hora: ${_formatOrderTime(ord['created_at'])}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildStatusBadge(statusLabel, rawStatus),
                              const SizedBox(width: 8),
                              const Icon(Icons.arrow_forward_ios, size: 14),
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    OrderTrackingScreen(orderId: id),
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPointsBanner(
    BuildContext context,
    int points,
    RewardTier reward,
  ) {
    return Material(
      color: Colors.amber.shade50,
      child: InkWell(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CartScreen()),
          );
          ref.invalidate(userPointsProvider);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.stars, color: Colors.amber, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '¡Tienes $points pts! Canjea hasta Q${reward.discountAmount.toStringAsFixed(0)} de descuento en tu carrito',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.orange.shade900,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: Colors.orange),
            ],
          ),
        ),
      ),
    );
  }

  /// Banner de Modo Mostrador / Caja para el personal del restaurante.
  Widget _buildPosModeBanner(BuildContext context, WidgetRef ref) {
    final isPosMode = ref.watch(posModeProvider);

    if (!isPosMode) {
      return Material(
        color: Colors.grey.shade100,
        child: InkWell(
          onTap: () => ref.read(posModeProvider.notifier).state = true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.point_of_sale,
                  size: 18,
                  color: Colors.blueGrey.shade700,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Atender cliente en mostrador',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: Colors.blueGrey.shade700,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.amber.shade100,
        border: Border(bottom: BorderSide(color: Colors.amber.shade400)),
      ),
      child: Row(
        children: [
          Icon(Icons.storefront, size: 20, color: Colors.amber.shade900),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'MODO MOSTRADOR ACTIVO — Tomando pedido en caja',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: Colors.amber.shade900,
                letterSpacing: 0.2,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.amber.shade900,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => ref.read(posModeProvider.notifier).state = false,
            icon: const Icon(Icons.close, size: 16),
            label: const Text(
              'Salir',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCart() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CartScreen()),
    );
    ref.invalidate(userPointsProvider);
  }

  Future<void> _openContact() async {
    String phone;
    try {
      final response = await Supabase.instance.client
          .from('store_settings')
          .select('business_phone')
          .eq('id', 1)
          .maybeSingle();
      phone = response?['business_phone']?.toString().trim() ?? '';
    } catch (error) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo consultar el teléfono del local: '
        '${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
      return;
    }

    if (!mounted) return;
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      AppNotifications.show(
        context,
        'El teléfono del local aún no está configurado',
        type: AppMessageType.warning,
      );
      return;
    }

    final action = await showModalBottomSheet<_ContactAction>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.phone_in_talk,
                    color: Color(0xFF25D366),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Contactar al local',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          phone,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.call, color: AppColors.secondary),
              title: const Text('Llamar'),
              subtitle: Text(phone),
              onTap: () => Navigator.pop(sheetContext, _ContactAction.call),
            ),
            ListTile(
              leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
              title: const Text('WhatsApp'),
              subtitle: Text(
                'Abrir chat con ${StoreHoursService.normalizeWhatsAppPhone(digits) ?? digits}',
              ),
              onTap: () =>
                  Navigator.pop(sheetContext, _ContactAction.whatsapp),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    final uri = switch (action) {
      _ContactAction.call => Uri.parse('tel:$digits'),
      _ContactAction.whatsapp => Uri.parse(
        'https://wa.me/${StoreHoursService.normalizeWhatsAppPhone(digits) ?? digits}'
        '?text=${Uri.encodeComponent("Hola, quisiera hacer una consulta sobre K'OTEMAL.")}',
      ),
    };

    bool launched;
    try {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!mounted) return;
    if (!launched) {
      AppNotifications.show(
        context,
        'No se pudo abrir la aplicación de llamadas o WhatsApp.',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(menuListProvider);
    final cartCount = ref.watch(cartCountProvider);
    final currentUser = Supabase.instance.client.auth.currentUser;
    final userPoints = _secondaryDataEnabled
        ? ref.watch(userPointsProvider).valueOrNull ?? 0
        : 0;
    final bestReward = RewardTier.bestAvailableFor(userPoints);
    final showPointsBanner =
        currentUser != null && userPoints >= 150 && bestReward != null;

    final isAdmin = _userRole == 'admin';
    final isKitchen = _userRole == 'cocinero' || _userRole == 'cocina';
    final isDriver = _userRole == 'repartidor';
    // Roles que pueden atender en mostrador/caja.
    final isPosStaff = isAdmin || isKitchen;

    final modules = _allowedModules;
    final canViewKitchen = isAdmin || isKitchen || modules.contains('cocina');
    final canViewDriver = isAdmin || isDriver || modules.contains('rutas');
    final canViewCashClosing = isAdmin || modules.contains('cierre_caja');
    final canViewExpenses = isAdmin || modules.contains('gastos');
    final canViewUsers = isAdmin || modules.contains('usuarios');
    final canViewAnalytics = isAdmin || modules.contains('estadisticas');
    final canManageMenu = isAdmin || modules.contains('menu');

    final showAdminHub =
        canViewKitchen ||
        canViewDriver ||
        canViewCashClosing ||
        canViewExpenses ||
        canViewUsers ||
        canViewAnalytics ||
        canManageMenu ||
        modules.contains('costos') ||
        modules.contains('promociones') ||
        modules.contains('redes_sociales');
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 400;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: const Color(0xFFF7F7F9),
        appBar: AppBar(
          titleSpacing: 4,
          centerTitle: false,
          backgroundColor: AppColors.logoBackground,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          foregroundColor: AppColors.primary,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: Image.asset(
                  'assets/images/logo.png',
                  height: 36,
                  width: 36,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.local_cafe, color: AppColors.primary),
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text(
                  "K'OTEMAL",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            if (showAdminHub)
              Padding(
                padding: EdgeInsets.only(right: isCompact ? 4 : 8),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.secondary,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 10 : 12,
                      vertical: isCompact ? 6 : 8,
                    ),
                    minimumSize: isCompact ? Size.zero : null,
                    tapTargetSize: isCompact
                        ? MaterialTapTargetSize.shrinkWrap
                        : MaterialTapTargetSize.padded,
                  ),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AdminHubScreen(
                          isAdmin: isAdmin,
                          canViewKitchen: canViewKitchen,
                          canViewDriver: canViewDriver,
                          canViewCashClosing: canViewCashClosing,
                          canViewExpenses: canViewExpenses,
                          canViewUsers: canViewUsers,
                          canViewAnalytics: canViewAnalytics,
                          canManageMenu: canManageMenu,
                          allowedModules: modules,
                        ),
                      ),
                    );
                    _loadPromoBanners();
                  },
                  icon: Icon(
                    Icons.dashboard_customize,
                    size: isCompact ? 18 : 20,
                  ),
                  label: Text(
                    'Panel',
                    style: TextStyle(
                      fontSize: isCompact ? 13 : 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

            IconButton(
              icon: const Icon(Icons.phone_in_talk_outlined),
              color: const Color(0xFF25D366),
              tooltip: 'Contactar al local',
              onPressed: _openContact,
            ),
            IconButton(
              icon: const Icon(Icons.person_outline),
              tooltip: currentUser != null ? 'Mi Perfil' : 'Iniciar Sesión',
              onPressed: () async {
                if (currentUser != null) {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfileScreen()),
                  );
                } else {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AuthScreen()),
                  );
                }
                _checkRole();
                ref.invalidate(userPointsProvider);
              },
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(72),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: _isSearching
                  ? _buildSearchField()
                  : Row(
                      key: const ValueKey('menu_tabs'),
                      children: [
                        Expanded(
                          child: TabBar(
                            isScrollable: true,
                            padding: const EdgeInsets.only(left: 8),
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                            ),
                            indicator: BoxDecoration(
                              color: Colors.deepOrange.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: Colors.deepOrange.withValues(
                                  alpha: 0.24,
                                ),
                              ),
                            ),
                            indicatorSize: TabBarIndicatorSize.tab,
                            dividerColor: Colors.transparent,
                            splashBorderRadius: BorderRadius.circular(24),
                            labelColor: Colors.deepOrange.shade800,
                            unselectedLabelColor: AppColors.textSecondary,
                            labelStyle: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                            tabs: const [
                              Tab(
                                icon: Icon(Icons.lunch_dining),
                                text: 'Comidas',
                              ),
                              Tab(
                                icon: Icon(Icons.local_cafe),
                                text: 'Bebidas',
                              ),
                              Tab(icon: Icon(Icons.cake), text: 'Postres'),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 4, right: 12),
                          child: IconButton(
                            onPressed: _openSearch,
                            tooltip: 'Buscar en todo el menú',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.7,
                              ),
                              foregroundColor: AppColors.secondary,
                              fixedSize: const Size(40, 40),
                              padding: EdgeInsets.zero,
                            ),
                            icon: const Icon(Icons.search, size: 21),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: Column(
                children: [
                  if (isPosStaff) _buildPosModeBanner(context, ref),
                  if (!_secondaryDataEnabled)
                    _StoreHoursBanner(
                      status: StoreHoursService.evaluate(
                        const StoreHoursSettings(),
                        DateTime.now(),
                      ),
                    )
                  else
                    StreamBuilder<StoreHoursStatus>(
                      stream: _storeHoursStream,
                      builder: (context, snapshot) {
                        final status = snapshot.data;
                        if (status == null) {
                          return _StoreHoursBanner(
                            status: StoreHoursService.evaluate(
                              const StoreHoursSettings(),
                              DateTime.now(),
                            ),
                          );
                        }
                        return _StoreHoursBanner(status: status);
                      },
                    ),
                  Expanded(
                    child: menuAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (err, stack) {
                        final message = AppNotifications.translateToSpanish(
                          err,
                        );
                        if (!identical(_lastMenuError, err)) {
                          _lastMenuError = err;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            AppNotifications.show(
                              context,
                              message,
                              type: AppMessageType.error,
                            );
                          });
                        }
                        return Center(child: Text(message));
                      },
                      data: (products) {
                        final isGlobalSearch = _searchQuery.trim().isNotEmpty;
                        final searchResults = isGlobalSearch
                            ? _globalSearchResults(products)
                            : const <Product>[];
                        return Column(
                          children: [
                            if (_secondaryDataEnabled)
                              StreamBuilder<List<Map<String, dynamic>>>(
                                stream: _announcementsStream,
                                builder: (context, snapshot) {
                                  final announcement =
                                      _latestActiveAnnouncement(snapshot.data);
                                  if (announcement == null ||
                                      _announcementPreferences == null) {
                                    return const SizedBox.shrink();
                                  }

                                  final announcementId =
                                      (announcement['id'] as num?)?.toInt();
                                  if (announcementId == null ||
                                      _dismissedAnnouncementId ==
                                          announcementId) {
                                    return const SizedBox.shrink();
                                  }

                                  return _AnnouncementCard(
                                    announcement: announcement,
                                    onDismiss: () =>
                                        _dismissAnnouncement(announcementId),
                                  );
                                },
                              ),
                            if (showPointsBanner)
                              _buildPointsBanner(
                                context,
                                userPoints,
                                bestReward,
                              ),
                            Expanded(
                              child: isGlobalSearch
                                  ? Column(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            20,
                                            10,
                                            8,
                                            0,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  'Resultados en todo el menú (${searchResults.length})',
                                                  style: const TextStyle(
                                                    color:
                                                        AppColors.textSecondary,
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: _clearSearch,
                                                style: TextButton.styleFrom(
                                                  foregroundColor:
                                                      AppColors.secondary,
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                ),
                                                child: const Text('Limpiar'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          child: _ProductList(
                                            products: searchResults,
                                            canManageMenu: canManageMenu,
                                            catalogProducts: products,
                                            promoBanners: const [],
                                            cartButtonKey: _cartButtonKey,
                                            showCategoryBadge: true,
                                            onRefresh: () => ref.invalidate(
                                              menuListProvider,
                                            ),
                                            maxRewardDiscount: showPointsBanner
                                                ? bestReward.discountAmount
                                                : null,
                                          ),
                                        ),
                                      ],
                                    )
                                  : TabBarView(
                                      children: [
                                        _ProductList(
                                          products: _productsForCategory(
                                            products,
                                            'comida',
                                          ),
                                          canManageMenu: canManageMenu,
                                          catalogProducts: products,
                                          promoBanners: _promoBanners,
                                          cartButtonKey: _cartButtonKey,
                                          onRefresh: () =>
                                              ref.invalidate(menuListProvider),
                                          maxRewardDiscount: showPointsBanner
                                              ? bestReward.discountAmount
                                              : null,
                                        ),
                                        _ProductList(
                                          products: _productsForCategory(
                                            products,
                                            'bebida',
                                          ),
                                          canManageMenu: canManageMenu,
                                          catalogProducts: products,
                                          promoBanners: _promoBanners,
                                          cartButtonKey: _cartButtonKey,
                                          onRefresh: () =>
                                              ref.invalidate(menuListProvider),
                                          maxRewardDiscount: showPointsBanner
                                              ? bestReward.discountAmount
                                              : null,
                                        ),
                                        _ProductList(
                                          products: _productsForCategory(
                                            products,
                                            'postre',
                                          ),
                                          canManageMenu: canManageMenu,
                                          catalogProducts: products,
                                          promoBanners: _promoBanners,
                                          cartButtonKey: _cartButtonKey,
                                          onRefresh: () =>
                                              ref.invalidate(menuListProvider),
                                          maxRewardDiscount: showPointsBanner
                                              ? bestReward.discountAmount
                                              : null,
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: _secondaryDataEnabled
            ? _TodayOrdersBanner(
                key: ValueKey(currentUser?.id ?? 'guest'),
                userId: currentUser?.id,
                onOpenOrders: () => _showOrdersModal(context),
              )
            : null,
        floatingActionButton: canManageMenu
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (cartCount > 0) ...[
                    _AnimatedCartButton(
                      cartCount: cartCount,
                      buttonKey: _cartButtonKey,
                      onPressed: _openCart,
                    ),
                    const SizedBox(height: 12),
                  ],
                  FloatingActionButton.extended(
                    heroTag: 'btn_add_product',
                    backgroundColor: Colors.blue.shade800,
                    foregroundColor: Colors.white,
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ProductEditScreen(),
                        ),
                      );
                      ref.invalidate(menuListProvider);
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('Nuevo Platillo'),
                  ),
                ],
              )
            : (cartCount > 0
                  ? _AnimatedCartButton(
                      cartCount: cartCount,
                      buttonKey: _cartButtonKey,
                      onPressed: _openCart,
                    )
                  : null),
      ),
    );
  }
}

class _AnnouncementCard extends StatelessWidget {
  final Map<String, dynamic> announcement;
  final VoidCallback onDismiss;

  const _AnnouncementCard({
    required this.announcement,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = announcement['theme']?.toString().toLowerCase() ?? 'general';
    final colors = switch (theme) {
      'navidad' || 'christmas' => const [Color(0xFFB71C1C), Color(0xFF1B5E20)],
      'anio_nuevo' ||
      'new_year' ||
      'new-year' ||
      'año_nuevo' => const [Color(0xFF101D42), Color(0xFF9A6A00)],
      'promo' => const [Color(0xFFE65100), Color(0xFFB97A00)],
      'san_valentin' => const [Color(0xFFC2185B), Color(0xFF8E1537)],
      'independencia' => const [Color(0xFF64B5E4), Color(0xFFF5F5F5)],
      'noche_especial' => const [Color(0xFF191919), Color(0xFF8C6D1F)],
      _ => const [AppColors.secondary, AppColors.primary],
    };
    final icon = switch (theme) {
      'navidad' || 'christmas' => Icons.celebration,
      'anio_nuevo' ||
      'new_year' ||
      'new-year' ||
      'año_nuevo' => Icons.auto_awesome,
      'promo' => Icons.local_offer,
      'san_valentin' => Icons.favorite,
      'independencia' => Icons.flag,
      'noche_especial' => Icons.nightlight_round,
      _ => Icons.campaign,
    };
    final title = announcement['title']?.toString() ?? "K'OTEMAL";
    final message = announcement['message']?.toString() ?? '';
    final backgroundImageUrl =
        announcement['bg_image_url']?.toString().trim() ?? '';
    final hasBackgroundImage = backgroundImageUrl.isNotEmpty;
    final foregroundColor = !hasBackgroundImage && theme == 'independencia'
        ? const Color(0xFF12354B)
        : Colors.white;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      decoration: BoxDecoration(
        color: colors.first,
        gradient: hasBackgroundImage
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
        image: hasBackgroundImage
            ? DecorationImage(
                image: NetworkImage(backgroundImageUrl),
                fit: BoxFit.cover,
              )
            : null,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: colors.first.withValues(alpha: 0.25),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: hasBackgroundImage
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.black.withValues(alpha: 0.52),
                    Colors.black.withValues(alpha: 0.52),
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Icon(icon, color: foregroundColor, size: 26),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        title,
                        style: TextStyle(
                          color: foregroundColor,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          height: 1.25,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onDismiss,
                    tooltip: 'Cerrar comunicado',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, color: foregroundColor),
                  ),
                ],
              ),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 36, right: 12, top: 2),
                  child: Text(
                    message,
                    style: TextStyle(
                      color: foregroundColor,
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreHoursBanner extends StatelessWidget {
  final StoreHoursStatus status;

  const _StoreHoursBanner({required this.status});

  @override
  Widget build(BuildContext context) {
    final backgroundColor = switch (status.state) {
      StoreHoursState.open => Colors.green.shade50,
      StoreHoursState.early => Colors.amber.shade50,
      StoreHoursState.closed => Colors.red.shade50,
    };
    final foregroundColor = switch (status.state) {
      StoreHoursState.open => Colors.green.shade900,
      StoreHoursState.early => Colors.amber.shade900,
      StoreHoursState.closed => Colors.red.shade900,
    };
    final message = switch (status.state) {
      StoreHoursState.open =>
        'Abierto ahora · Horario: ${status.openingTimeLabel} - ${status.closingTimeLabel}',
      StoreHoursState.early =>
        'Abrimos a las ${status.openingTimeLabel} · Puedes programar tu pedido ahora',
      StoreHoursState.closed =>
        'Cerrado ahora · Abrimos a las ${status.openingTimeLabel}',
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: backgroundColor,
      child: Row(
        children: [
          if (status.isOpen)
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: Colors.green.shade700,
                shape: BoxShape.circle,
              ),
            )
          else
            Icon(
              status.isEarly ? Icons.schedule : Icons.lock_clock,
              size: 15,
              color: foregroundColor,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foregroundColor,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PromoBannerCarousel extends StatefulWidget {
  final List<Map<String, dynamic>> banners;
  final ValueChanged<Map<String, dynamic>> onBannerTap;

  const _PromoBannerCarousel({
    required this.banners,
    required this.onBannerTap,
  });

  @override
  State<_PromoBannerCarousel> createState() => _PromoBannerCarouselState();
}

class _PromoBannerCarouselState extends State<_PromoBannerCarousel> {
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.92);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 135,
      child: PageView.builder(
        controller: _pageController,
        itemCount: widget.banners.length,
        itemBuilder: (context, index) {
          final banner = widget.banners[index];
          final imageUrl = banner['image_url']?.toString() ?? '';
          final title = banner['title']?.toString() ?? '';
          final subtitle = banner['subtitle']?.toString() ?? '';
          final hasLinkedProduct = banner['product_id'] != null;

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Material(
                color: AppColors.surface,
                child: InkWell(
                  onTap: hasLinkedProduct
                      ? () => widget.onBannerTap(banner)
                      : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (imageUrl.isNotEmpty)
                        Image.network(
                          imageUrl,
                          cacheWidth: imageUrl.toLowerCase().endsWith('.gif')
                              ? null
                              : 700,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: AppColors.surface,
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.image_not_supported_outlined,
                              color: AppColors.textSecondary,
                              size: 36,
                            ),
                          ),
                        )
                      else
                        const Center(
                          child: Icon(
                            Icons.image_outlined,
                            color: AppColors.textSecondary,
                            size: 36,
                          ),
                        ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black87],
                            stops: [0.25, 1],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.secondary,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            hasLinkedProduct ? 'NUEVO' : 'PROMO',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 12,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                shadows: [
                                  Shadow(color: Colors.black54, blurRadius: 4),
                                ],
                              ),
                            ),
                            if (subtitle.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (hasLinkedProduct)
                        const Positioned(
                          right: 12,
                          top: 10,
                          child: CircleAvatar(
                            radius: 15,
                            backgroundColor: Colors.white,
                            child: Icon(
                              Icons.arrow_forward,
                              size: 18,
                              color: AppColors.secondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AnimatedCartButton extends StatefulWidget {
  final int cartCount;
  final GlobalKey buttonKey;
  final VoidCallback onPressed;

  const _AnimatedCartButton({
    required this.cartCount,
    required this.buttonKey,
    required this.onPressed,
  });

  @override
  State<_AnimatedCartButton> createState() => _AnimatedCartButtonState();
}

class _AnimatedCartButtonState extends State<_AnimatedCartButton> {
  Timer? _pulseTimer;
  double _scale = 1;

  @override
  void initState() {
    super.initState();
    if (widget.cartCount > 0) {
      _scale = 1.12;
      _pulseTimer = Timer(const Duration(milliseconds: 80), () {
        if (mounted) setState(() => _scale = 1);
      });
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedCartButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cartCount > oldWidget.cartCount) {
      _pulseTimer?.cancel();
      setState(() => _scale = 1.12);
      _pulseTimer = Timer(const Duration(milliseconds: 80), () {
        if (mounted) setState(() => _scale = 1);
      });
    }
  }

  @override
  void dispose() {
    _pulseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _scale,
      duration: const Duration(milliseconds: 650),
      curve: Curves.elasticOut,
      child: SizedBox(
        key: widget.buttonKey,
        child: FloatingActionButton.extended(
          heroTag: 'btn_cart',
          backgroundColor: AppColors.secondary,
          foregroundColor: Colors.white,
          onPressed: widget.onPressed,
          icon: const Icon(Icons.shopping_bag_outlined),
          label: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            transitionBuilder: (child, animation) {
              final slide =
                  Tween<Offset>(
                    begin: const Offset(0, 0.55),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutCubic,
                    ),
                  );
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: Text(
              'Ver Carrito (${widget.cartCount})',
              key: ValueKey(widget.cartCount),
            ),
          ),
        ),
      ),
    );
  }
}

abstract final class _CartFlyAnimation {
  static void show({
    required BuildContext context,
    required Rect startRect,
    required GlobalKey cartButtonKey,
    required String? imageUrl,
    required String fallbackLabel,
  }) {
    final targetBox = cartButtonKey.currentContext?.findRenderObject();
    if (targetBox is! RenderBox || !targetBox.hasSize) return;

    final overlay = Overlay.of(context, rootOverlay: true);
    final endRect = targetBox.localToGlobal(Offset.zero) & targetBox.size;
    final start = startRect.center;
    final end = endRect.center;
    final arcHeight = math.min(140.0, (end - start).distance * 0.28);
    final controller = AnimationController(
      vsync: overlay,
      duration: const Duration(milliseconds: 650),
    );

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) {
        return AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            final progress = Curves.easeInOutCubic.transform(controller.value);
            final position = Offset(
              start.dx + (end.dx - start.dx) * progress,
              start.dy +
                  (end.dy - start.dy) * progress -
                  math.sin(math.pi * progress) * arcHeight,
            );
            final opacity = controller.value <= 0.82
                ? 1.0
                : 1 - ((controller.value - 0.82) / 0.18);
            return Positioned(
              left: position.dx - 26,
              top: position.dy - 26,
              child: IgnorePointer(
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 1 - (0.68 * progress),
                    child: child,
                  ),
                ),
              ),
            );
          },
          child: Material(
            elevation: 5,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.white, width: 2),
                shape: BoxShape.circle,
              ),
              child: ClipOval(
                child: imageUrl != null && imageUrl.isNotEmpty
                    ? Image.network(
                        stripImageFocus(imageUrl),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            _FlyFallback(label: fallbackLabel),
                      )
                    : _FlyFallback(label: fallbackLabel),
              ),
            ),
          ),
        );
      },
    );

    controller.addStatusListener((status) {
      if (status == AnimationStatus.dismissed ||
          status == AnimationStatus.completed) {
        if (entry.mounted) entry.remove();
        controller.dispose();
      }
    });
    overlay.insert(entry);
    unawaited(controller.forward());
  }
}

class _FlyFallback extends StatelessWidget {
  final String label;

  const _FlyFallback({required this.label});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFFFF1E8),
      child: Center(
        child: Text(
          label.isNotEmpty ? label.substring(0, 1).toUpperCase() : '?',
          style: const TextStyle(
            color: AppColors.secondary,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _QuantityBadge extends StatefulWidget {
  final int count;

  const _QuantityBadge({required this.count});

  @override
  State<_QuantityBadge> createState() => _QuantityBadgeState();
}

class _QuantityBadgeState extends State<_QuantityBadge> {
  Timer? _bounceTimer;
  late double _scale = widget.count > 0 ? 1 : 0;

  @override
  void didUpdateWidget(covariant _QuantityBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count == widget.count) return;

    _bounceTimer?.cancel();
    setState(() {
      _scale = widget.count == 0
          ? 0
          : (widget.count > oldWidget.count ? 1.28 : 0.9);
    });
    if (widget.count > 0) {
      _bounceTimer = Timer(const Duration(milliseconds: 80), () {
        if (mounted) setState(() => _scale = 1);
      });
    }
  }

  @override
  void dispose() {
    _bounceTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _scale,
      duration: Duration(milliseconds: widget.count == 0 ? 160 : 500),
      curve: widget.count == 0 ? Curves.easeIn : Curves.elasticOut,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.secondary,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 4,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          'x${widget.count}',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class _ProductList extends ConsumerStatefulWidget {
  final List<Product> products;
  final List<Product> catalogProducts;
  final List<Map<String, dynamic>> promoBanners;
  final bool canManageMenu;
  final bool showCategoryBadge;
  final GlobalKey cartButtonKey;
  final VoidCallback onRefresh;
  final double? maxRewardDiscount;

  const _ProductList({
    required this.products,
    required this.catalogProducts,
    required this.promoBanners,
    required this.canManageMenu,
    required this.cartButtonKey,
    required this.onRefresh,
    this.showCategoryBadge = false,
    this.maxRewardDiscount,
  });

  @override
  ConsumerState<_ProductList> createState() => _ProductListState();
}

class _ProductListState extends ConsumerState<_ProductList> {
  final Map<int, GlobalKey> _imageKeys = {};

  GlobalKey _imageKeyFor(Product product) {
    return _imageKeys.putIfAbsent(product.id, GlobalKey.new);
  }

  String _categoryLabel(String category) {
    final normalized = category.trim().toLowerCase();
    if (normalized.contains('comida')) return 'Comida';
    if (normalized.contains('bebida')) return 'Bebida';
    if (normalized.contains('postre')) return 'Postre';
    return category.trim();
  }

  Future<void> _handleProductTap(Product item, {GlobalKey? imageKey}) async {
    if (!item.isAvailable) {
      AppNotifications.show(
        context,
        'Este producto está agotado temporalmente.',
        type: AppMessageType.warning,
      );
      return;
    }

    // Todos los productos (Comidas, Bebidas y Postres) abren el modal de
    // detalles para ver la foto ampliable, elegir variante, quitar
    // ingredientes, agregar extras y elegir cantidad.
    final CustomizedProductResult? result =
        await showModalBottomSheet<CustomizedProductResult>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => FractionallySizedBox(
            heightFactor: 0.88,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              child: ProductCustomizationDialog(product: item),
            ),
          ),
        );

    if (result == null || !mounted) return;

    final imageBox = imageKey?.currentContext?.findRenderObject();
    final startRect = imageBox is RenderBox && imageBox.hasSize
        ? imageBox.localToGlobal(Offset.zero) & imageBox.size
        : null;

    final cartNotifier = ref.read(cartProvider.notifier);
    for (var i = 0; i < result.quantity; i++) {
      cartNotifier.addProduct(
        item,
        notes: result.notes,
        customPrice: result.finalPrice,
        imageUrl: result.selectedImageUrl,
      );
    }

    if (startRect != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _CartFlyAnimation.show(
          context: context,
          startRect: startRect,
          cartButtonKey: widget.cartButtonKey,
          imageUrl: result.selectedImageUrl ?? item.imageUrl,
          fallbackLabel: item.name,
        );
      });
    }

    AppNotifications.show(
      context,
      '${result.quantity}x ${item.name} agregado al carrito.',
      type: AppMessageType.success,
      duration: const Duration(seconds: 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final promoBanners = widget.promoBanners;
    if (products.isEmpty && promoBanners.isEmpty) {
      return const Center(child: Text('No hay productos disponibles.'));
    }

    final cartItems = ref.watch(cartProvider);
    final promoOffset = promoBanners.isEmpty ? 0 : 1;
    final canManageMenu = widget.canManageMenu;
    final onRefresh = widget.onRefresh;

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: products.length + promoOffset,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        if (promoOffset == 1 && index == 0) {
          return _PromoBannerCarousel(
            banners: promoBanners,
            onBannerTap: (banner) {
              final productId = (banner['product_id'] as num?)?.toInt();
              if (productId == null) return;

              Product? linkedProduct;
              for (final product in widget.catalogProducts) {
                if (product.id == productId) {
                  linkedProduct = product;
                  break;
                }
              }

              if (linkedProduct == null) {
                AppNotifications.show(
                  context,
                  'Este producto no está disponible.',
                  type: AppMessageType.warning,
                );
                return;
              }
              _handleProductTap(
                linkedProduct,
                imageKey: _imageKeyFor(linkedProduct),
              );
            },
          );
        }

        final item = products[index - promoOffset];
        final isAvailable = item.isAvailable;
        final maxRewardDiscount = widget.maxRewardDiscount;
        final isRewardEligible =
            maxRewardDiscount != null && item.price <= maxRewardDiscount;

        final int itemCountInCart = cartItems
            .where((ci) => ci.product.id == item.id)
            .fold(0, (sum, ci) => sum + ci.quantity);

        final bool isSelected = itemCountInCart > 0;
        final imageKey = _imageKeyFor(item);

        return TweenAnimationBuilder<double>(
          key: ValueKey('product_entry_${item.id}'),
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, value, child) {
            return Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, 12 * (1 - value)),
                child: child,
              ),
            );
          },
          child: Opacity(
            opacity: isAvailable ? 1.0 : 0.6,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isSelected ? const Color(0xFFFFF8F3) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: !isAvailable
                      ? Colors.grey.shade300
                      : (isSelected
                            ? AppColors.secondary.withValues(alpha: 0.7)
                            : const Color(0xFFECECF0)),
                  width: isSelected ? 1.5 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: isSelected
                        ? AppColors.secondary.withValues(alpha: 0.12)
                        : Colors.black.withValues(alpha: 0.055),
                    blurRadius: isSelected ? 14 : 10,
                    offset: Offset(0, isSelected ? 5 : 3),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: isAvailable
                      ? () => _handleProductTap(item, imageKey: imageKey)
                      : null,
                  onLongPress: canManageMenu
                      ? () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProductEditScreen(product: item),
                            ),
                          );
                          onRefresh();
                        }
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            Hero(
                              tag: 'product_${item.id}',
                              child: ClipRRect(
                                key: imageKey,
                                borderRadius: BorderRadius.circular(12),
                                child:
                                    item.imageUrl != null &&
                                        item.imageUrl!.isNotEmpty
                                    ? Image.network(
                                        stripImageFocus(item.imageUrl!),
                                        width: 105,
                                        height: 105,
                                        cacheWidth: 250,
                                        fit: BoxFit.cover,
                                        alignment: parseImageFocus(
                                          item.imageUrl,
                                        ),
                                        errorBuilder: (_, _, _) =>
                                            _defaultAvatar(item),
                                      )
                                    : _defaultAvatar(item),
                              ),
                            ),
                            Positioned(
                              top: 6,
                              left: 6,
                              child: _QuantityBadge(count: itemCountInCart),
                            ),
                            if (!isAvailable)
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black45,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Center(
                                    child: Text(
                                      'AGOTADO',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 11,
                                        letterSpacing: 1,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: SizedBox(
                            height: 105,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                              decoration: isAvailable
                                                  ? TextDecoration.none
                                                  : TextDecoration.lineThrough,
                                            ),
                                          ),
                                        ),
                                        if (widget.showCategoryBadge) ...[
                                          const SizedBox(width: 8),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 96,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 3,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: Colors.deepOrange
                                                    .withValues(alpha: 0.08),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                border: Border.all(
                                                  color: Colors.deepOrange
                                                      .withValues(alpha: 0.16),
                                                ),
                                              ),
                                              child: Text(
                                                _categoryLabel(item.category),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: AppColors.secondary,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (isRewardEligible) ...[
                                      const SizedBox(height: 2),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.green.shade50,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: Colors.green.shade200,
                                          ),
                                        ),
                                        child: Text(
                                          'Canjeable con puntos',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.green.shade800,
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 4),
                                    Text(
                                      item.description ?? '',
                                      maxLines: isRewardEligible ? 1 : 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      item.hasVariants
                                          ? 'Desde Q${(item.minVariantPrice ?? item.price).toStringAsFixed(2)}'
                                          : 'Q${item.price.toStringAsFixed(2)}',
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold,
                                        color: isAvailable
                                            ? Colors.green
                                            : Colors.grey,
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        if (canManageMenu)
                                          IconButton(
                                            icon: const Icon(
                                              Icons.edit_outlined,
                                              size: 20,
                                              color: Colors.blueGrey,
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: 'Editar opciones y foto',
                                            onPressed: () async {
                                              await Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      ProductEditScreen(
                                                        product: item,
                                                      ),
                                                ),
                                              );
                                              onRefresh();
                                            },
                                          ),
                                        if (isAvailable)
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: isSelected
                                                  ? AppColors.secondary
                                                  : AppColors.surface,
                                              foregroundColor: isSelected
                                                  ? Colors.white
                                                  : AppColors.secondary,
                                              elevation: isSelected ? 2 : 0,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                            onPressed: () => _handleProductTap(
                                              item,
                                              imageKey: imageKey,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  isSelected
                                                      ? Icons.check
                                                      : Icons.add,
                                                  size: 16,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  isSelected
                                                      ? 'Agregar +'
                                                      : 'Pedir',
                                                ),
                                              ],
                                            ),
                                          )
                                        else
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.grey.shade300,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: const Text(
                                              'No disponible',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.black54,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _defaultAvatar(Product item) {
    return Container(
      width: 105,
      height: 105,
      color: AppColors.surface,
      alignment: Alignment.center,
      child: Text(
        item.name.isNotEmpty ? item.name.substring(0, 1).toUpperCase() : '?',
        style: const TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.bold,
          color: AppColors.secondary,
        ),
      ),
    );
  }
}

/// Banner reactivo de "Pedidos de Hoy" para clientes registrados e invitados.
///
/// Escucha en tiempo real los pedidos creados hoy del usuario actual o de los
/// IDs guardados por [GuestOrdersService] y ofrece acceso al modal de pedidos.
class _TodayOrdersBanner extends StatefulWidget {
  final String? userId;
  final VoidCallback onOpenOrders;

  const _TodayOrdersBanner({
    super.key,
    required this.userId,
    required this.onOpenOrders,
  });

  @override
  State<_TodayOrdersBanner> createState() => _TodayOrdersBannerState();
}

class _TodayOrdersBannerState extends State<_TodayOrdersBanner>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  StreamSubscription<List<Map<String, dynamic>>>? _subscription;
  Timer? _guestRefreshTimer;
  List<Map<String, dynamic>> _orders = const [];
  Set<int> _guestOrderIds = <int>{};

  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  late final Animation<double> _pulseScale = Tween<double>(
    begin: 1.0,
    end: 1.16,
  ).animate(CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut));

  bool get _isGuest => widget.userId == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didUpdateWidget(covariant _TodayOrdersBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _bootstrap();
    } else if (_isGuest) {
      _refreshGuestIds(resubscribeIfChanged: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isGuest) {
      _refreshGuestIds(resubscribeIfChanged: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _guestRefreshTimer?.cancel();
    _subscription?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await _subscription?.cancel();
    _subscription = null;

    if (_isGuest) {
      await _refreshGuestIds();
    }

    _subscribe();

    _guestRefreshTimer?.cancel();
    if (_isGuest) {
      // Mantiene al día los IDs de invitado (por si se crea un pedido nuevo).
      _guestRefreshTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _refreshGuestIds(resubscribeIfChanged: true),
      );
    }
  }

  Future<void> _refreshGuestIds({bool resubscribeIfChanged = false}) async {
    if (!_isGuest) return;
    try {
      final ids = (await GuestOrdersService.getSavedOrderIds()).toSet();
      if (!mounted || _sameIds(ids, _guestOrderIds)) return;

      setState(() => _guestOrderIds = ids);
      if (resubscribeIfChanged) _subscribe();
    } catch (_) {}
  }

  bool _sameIds(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  void _subscribe() {
    _subscription?.cancel();
    _subscription = null;

    final client = Supabase.instance.client;
    final now = DateTime.now();
    final startOfDayIso = DateTime(
      now.year,
      now.month,
      now.day,
    ).toUtc().toIso8601String();

    final base = client
        .from('orders')
        .stream(primaryKey: ['id'])
        .gte('created_at', startOfDayIso);

    if (!_isGuest) {
      _subscription = base
          .eq('customer_id', widget.userId!)
          .order('id', ascending: false)
          .listen(
            _onOrders,
            onError: (Object e) {
              debugPrint('Error en banner de pedidos de hoy: $e');
              if (mounted) setState(() {});
            },
          );
    } else if (_guestOrderIds.isNotEmpty) {
      _subscription = base
          .inFilter('id', _guestOrderIds.toList())
          .order('id', ascending: false)
          .listen(
            _onOrders,
            onError: (Object e) {
              debugPrint('Error en banner de pedidos de hoy (invitado): $e');
              if (mounted) setState(() {});
            },
          );
    } else {
      setState(() => _orders = const []);
    }
  }

  void _onOrders(List<Map<String, dynamic>> orders) {
    if (!mounted) return;
    setState(() => _orders = orders);
  }

  String _statusOf(Map<String, dynamic> order) =>
      (order['status'] ?? '').toString().trim().toLowerCase();

  String _statusLabel(String status) {
    switch (status) {
      case 'en cocina':
        return 'EN COCINA';
      case 'en camino':
        return 'EN CAMINO';
      case 'listo':
        return 'LISTO';
      case 'pendiente':
        return 'PENDIENTE';
      case 'entregado':
        return 'ENTREGADO';
      case 'cancelado':
        return 'CANCELADO';
      default:
        return status.toUpperCase();
    }
  }

  String _statusWithEta(Map<String, dynamic> order) {
    final status = _statusOf(order);
    final label = _statusLabel(status);
    final estimatedReadyAt = DateTime.tryParse(
      order['estimated_ready_at']?.toString() ?? '',
    );

    if (status != 'entregado' && estimatedReadyAt != null) {
      return '$label · Est. ${Formatters.time12h(estimatedReadyAt)}';
    }
    return label;
  }

  @override
  Widget build(BuildContext context) {
    final activeOrders = _orders.where((ord) {
      final st = _statusOf(ord);
      return st != 'entregado' && st != 'cancelado' && st != 'cancelled';
    }).toList();

    if (activeOrders.isEmpty) return const SizedBox.shrink();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_buildActiveBanner(activeOrders)],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveBanner(List<Map<String, dynamic>> activeOrders) {
    final firstStatus = _statusWithEta(activeOrders.first);

    final String mainText;
    final String subtitle;
    if (activeOrders.length == 1) {
      mainText = 'Tu pedido: $firstStatus';
      subtitle = 'Toca para seguir tu pedido en tiempo real';
    } else {
      mainText = 'Tienes ${activeOrders.length} pedidos hoy';
      subtitle = activeOrders.map(_statusWithEta).join('  ·  ');
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: widget.onOpenOrders,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.orange.shade600, Colors.amber.shade500],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.orange.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                ),
                child: ScaleTransition(
                  scale: _pulseScale,
                  child: const Icon(
                    Icons.receipt_long,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mainText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Ver pedidos →',
                  style: TextStyle(
                    color: Colors.orange.shade900,
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
