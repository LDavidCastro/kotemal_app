import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/models/reward_tier.dart';
import '../../../core/services/order_alert_service.dart';
import '../../../core/widgets/alert_settings_sheet.dart';
import '../../../core/widgets/app_update_card.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../orders/presentation/order_tracking_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  bool _isSocialLoading = true;
  Map<String, dynamic>? _profileData;
  String? _userEmail;
  List<Map<String, dynamic>> _socialLinks = const [];
  Set<int> _claimedSocialLinkIds = <int>{};
  final Set<int> _claimingSocialLinkIds = <int>{};
  String? _socialLinksError;
  Object? _lastOrdersError;
  Object? _lastRewardsError;

  @override
  void initState() {
    super.initState();
    _fetchProfile();
    _fetchSocialLinks();
  }

  Future<void> _fetchProfile() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    _userEmail = user.email;

    try {
      final data = await _supabase
          .from('profiles')
          .select('full_name, phone, role, points')
          .eq('id', user.id)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _profileData = data;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        AppNotifications.show(
          context,
          'No se pudo cargar el perfil: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    }
  }

  Future<void> _fetchSocialLinks() async {
    try {
      final response = await _supabase
          .from('social_links')
          .select('id, platform, label, url, reward_points')
          .eq('is_active', true)
          .order('id');

      final user = _supabase.auth.currentUser;
      final claimedIds = <int>{};
      if (user != null) {
        final claims = await _supabase
            .from('user_social_claims')
            .select('social_link_id')
            .eq('user_id', user.id);
        for (final claim in claims) {
          final id = (claim['social_link_id'] as num?)?.toInt();
          if (id != null) claimedIds.add(id);
        }
      }

      if (mounted) {
        setState(() {
          _socialLinks = List<Map<String, dynamic>>.from(response);
          _claimedSocialLinkIds = claimedIds;
          _socialLinksError = null;
          _isSocialLoading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        final message = AppNotifications.translateToSpanish(error);
        setState(() {
          _socialLinks = const [];
          _socialLinksError = message;
          _isSocialLoading = false;
        });
        AppNotifications.show(
          context,
          'No se pudieron cargar las redes sociales: $message',
          type: AppMessageType.error,
        );
      }
    }
  }

  Future<void> _openSocialLink(Map<String, dynamic> link) async {
    final rawUrl = link['url']?.toString().trim() ?? '';
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme) {
      AppNotifications.show(
        context,
        'El enlace de esta red no es válido.',
        type: AppMessageType.warning,
      );
      return;
    }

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
        'No se pudo abrir el enlace.',
        type: AppMessageType.error,
      );
      return;
    }

    final user = _supabase.auth.currentUser;
    if (user == null) {
      AppNotifications.show(
        context,
        'Inicia sesión para ganar puntos por seguirnos.',
        type: AppMessageType.info,
      );
      return;
    }

    final socialLinkId = (link['id'] as num?)?.toInt();
    if (socialLinkId == null || _claimingSocialLinkIds.contains(socialLinkId)) {
      return;
    }

    setState(() => _claimingSocialLinkIds.add(socialLinkId));
    try {
      final existingClaim = await _supabase
          .from('user_social_claims')
          .select('social_link_id')
          .eq('user_id', user.id)
          .eq('social_link_id', socialLinkId)
          .maybeSingle();

      if (existingClaim != null) {
        if (mounted) {
          setState(() => _claimedSocialLinkIds.add(socialLinkId));
        }
        return;
      }

      await _supabase.from('user_social_claims').insert({
        'user_id': user.id,
        'social_link_id': socialLinkId,
      });

      final rewardPoints = (link['reward_points'] as num?)?.toInt() ?? 15;
      try {
        final profile = await _supabase
            .from('profiles')
            .select('points')
            .eq('id', user.id)
            .maybeSingle();
        final currentPoints = (profile?['points'] as num?)?.toInt() ?? 0;
        final updatedPoints = currentPoints + rewardPoints;

        await _supabase
            .from('profiles')
            .update({'points': updatedPoints})
            .eq('id', user.id);

        if (mounted) {
          setState(() {
            _claimedSocialLinkIds.add(socialLinkId);
            _profileData = {...?_profileData, 'points': updatedPoints};
          });
          AppNotifications.show(
            context,
            '¡Gracias por seguirnos! Ganaste +$rewardPoints puntos.',
            type: AppMessageType.success,
          );
        }
      } catch (_) {
        // Permite reintentar la recompensa si falló la actualización de puntos.
        try {
          await _supabase
              .from('user_social_claims')
              .delete()
              .eq('user_id', user.id)
              .eq('social_link_id', socialLinkId);
        } catch (_) {}
        rethrow;
      }
    } catch (error) {
      if (mounted) {
        AppNotifications.show(
          context,
          'No se pudieron reclamar los puntos: ${AppNotifications.translateToSpanish(error)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _claimingSocialLinkIds.remove(socialLinkId));
      }
    }
  }

  (IconData, Color) _platformAppearance(String platform) {
    return switch (platform.toLowerCase()) {
      'instagram' => (Icons.camera_alt, const Color(0xFFC13584)),
      'facebook' => (Icons.facebook, const Color(0xFF1877F2)),
      'tiktok' => (Icons.music_note, const Color(0xFF111111)),
      'whatsapp' => (Icons.chat, const Color(0xFF25D366)),
      _ => (Icons.public, AppColors.secondary),
    };
  }

  Widget _buildSocialSection() {
    final isGuest = _supabase.auth.currentUser == null;

    return Card(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 2),
              child: Row(
                children: [
                  Icon(Icons.stars, color: AppColors.secondary),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Síguenos y Gana Puntos',
                      style: TextStyle(
                        color: AppColors.primary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                isGuest
                    ? 'Inicia sesión para reclamar la recompensa de cada red.'
                    : 'Abre cada red y recibe sus puntos una sola vez.',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
            if (_isSocialLoading)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_socialLinksError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  'No se pudieron cargar las redes sociales:\n$_socialLinksError',
                  style: const TextStyle(color: AppColors.secondary),
                ),
              )
            else if (_socialLinks.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  'No hay redes sociales disponibles por el momento.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              )
            else
              for (final link in _socialLinks)
                Builder(
                  builder: (context) {
                    final id = (link['id'] as num?)?.toInt();
                    final platform = link['platform']?.toString() ?? '';
                    final label = link['label']?.toString() ?? platform;
                    final rewardPoints =
                        (link['reward_points'] as num?)?.toInt() ?? 15;
                    final isClaimed =
                        id != null && _claimedSocialLinkIds.contains(id);
                    final isClaiming =
                        id != null && _claimingSocialLinkIds.contains(id);
                    final (icon, color) = _platformAppearance(platform);

                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.12),
                        child: Icon(icon, color: color),
                      ),
                      title: Text(
                        label,
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '+$rewardPoints puntos${isClaimed ? ' · Reclamado ✓' : ''}',
                        style: TextStyle(
                          color: isClaimed
                              ? Colors.green.shade700
                              : AppColors.textSecondary,
                        ),
                      ),
                      trailing: isClaiming
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              isClaimed
                                  ? Icons.check_circle_outline
                                  : Icons.open_in_new,
                              color: isClaimed
                                  ? Colors.green.shade700
                                  : AppColors.textSecondary,
                            ),
                      onTap: isClaiming ? null : () => _openSocialLink(link),
                    );
                  },
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditProfileDialog() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final name = (_profileData?['full_name'] ?? '').toString();
    final phone = (_profileData?['phone'] ?? '').toString();

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _EditProfileDialog(
        initialName: name,
        initialPhone: phone,
        email: _userEmail ?? user.email ?? '',
      ),
    );
    if (saved != true || !mounted) return;

    await _fetchProfile();
    if (!mounted) return;
    AppNotifications.show(
      context,
      'Datos actualizados correctamente.',
      type: AppMessageType.success,
    );
  }

  Future<void> _signOut() async {
    await _supabase.auth.signOut();
    if (mounted) Navigator.pop(context, true);
  }

  String _alertStatusLabel(OrderAlertService service) {
    if (!service.soundEnabled) return 'Silenciado';

    final mode = switch (service.alertMode) {
      'voz' => 'Solo Voz',
      'tono' => 'Solo Tono',
      _ => 'Tono + Voz',
    };

    final name = service.selectedVoiceName;
    String? voice;
    if (name != null) {
      for (final item in service.availableVoices) {
        if (item['name']?.toLowerCase() == name.toLowerCase()) {
          voice = item['label'];
          break;
        }
      }
    }
    voice ??= name;

    if (voice == null || voice.isEmpty) return mode;
    return '$mode · $voice';
  }

  String _deliveryTypeLabel(dynamic type) {
    switch (type?.toString()) {
      case 'local':
        return 'En local';
      case 'para_llevar':
        return 'Para llevar';
      case 'domicilio':
        return 'Domicilio';
      default:
        return type?.toString() ?? 'No especificada';
    }
  }

  String _formatOrderDate(dynamic createdAt) {
    final raw = createdAt?.toString();
    if (raw == null) return 'Fecha desconocida';

    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return 'Fecha desconocida';

    return Formatters.dateTime(date);
  }

  void _showMyOrdersModal() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.7,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Historial de Pedidos',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const Divider(),
              Expanded(
                child: FutureBuilder(
                  future: _supabase
                      .from('orders')
                      .select('id, total, status, delivery_type, created_at')
                      .eq('customer_id', user.id)
                      .order('id', ascending: false),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return _buildOrdersHistoryError(snapshot.error!);
                    }
                    final orders = snapshot.data ?? [];
                    if (orders.isEmpty) {
                      return const Center(
                        child: Text('No tienes pedidos aún.'),
                      );
                    }
                    return ListView.separated(
                      itemCount: orders.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final ord = orders[index];
                        final id = ord['id'] as int;
                        final total = (ord['total'] as num?) ?? 0;
                        final st = ord['status'];
                        final type = _deliveryTypeLabel(ord['delivery_type']);
                        final date = _formatOrderDate(ord['created_at']);

                        return ListTile(
                          isThreeLine: true,
                          leading: const Icon(
                            Icons.delivery_dining,
                            color: AppColors.secondary,
                          ),
                          title: Text(
                            '$date · $type · ${Formatters.currency(total)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Estado: ${st.toString().toUpperCase()}',
                          ),
                          trailing: const Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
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

  int _historyDelta(Map<String, dynamic> entry) {
    final raw =
        entry['points'] ??
        entry['points_change'] ??
        entry['points_delta'] ??
        entry['amount'];
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? 0;
  }

  String _historyDescription(Map<String, dynamic> entry) {
    final raw =
        entry['description'] ??
        entry['reason'] ??
        entry['concept'] ??
        entry['type'];
    final text = raw?.toString().trim();
    if (text == null || text.isEmpty) return 'Movimiento de puntos';
    return text;
  }

  void _showRewardsModal() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final points = (_profileData?['points'] as num?)?.toInt() ?? 0;
    final unlocked = RewardTier.bestAvailableFor(points);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(ctx).size.height * 0.85,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      "Recompensas K'OTEMAL",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              Text(
                unlocked == null
                    ? '$points puntos disponibles · Aún no desbloqueas descuentos'
                    : '$points puntos disponibles · ${Formatters.currency(unlocked.discountAmount)} de descuento desbloqueado',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
              const SizedBox(height: 8),
              for (final tier in kRewardTiers)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    points >= tier.pointsRequired
                        ? Icons.check_circle
                        : Icons.lock_outline,
                    color: points >= tier.pointsRequired
                        ? Colors.green
                        : Colors.grey,
                  ),
                  title: Text(
                    tier.title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${tier.pointsRequired} pts · compra mínima ${Formatters.currency(tier.minFoodSubtotal)}',
                  ),
                ),
              const Divider(),
              const Text(
                'Historial reciente',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: FutureBuilder(
                  future: _supabase
                      .from('rewards_history')
                      .select()
                      .eq('customer_id', user.id)
                      .order('created_at', ascending: false)
                      .limit(20),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return _buildRewardsHistoryError(snapshot.error!);
                    }
                    final history = snapshot.data ?? [];
                    if (history.isEmpty) {
                      return const Center(
                        child: Text('Aún no tienes movimientos de puntos.'),
                      );
                    }
                    return ListView.separated(
                      itemCount: history.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = history[index];
                        final delta = _historyDelta(entry);
                        final isPositive = delta >= 0;

                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            isPositive
                                ? Icons.add_circle_outline
                                : Icons.remove_circle_outline,
                            color: isPositive ? Colors.green : Colors.red,
                          ),
                          title: Text(_historyDescription(entry)),
                          subtitle: Text(_formatOrderDate(entry['created_at'])),
                          trailing: Text(
                            isPositive ? '+$delta pts' : '$delta pts',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isPositive ? Colors.green : Colors.red,
                            ),
                          ),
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

  Widget _buildOrdersHistoryError(Object error) {
    final message = AppNotifications.translateToSpanish(error);
    if (!identical(_lastOrdersError, error)) {
      _lastOrdersError = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AppNotifications.show(
          context,
          'No se pudo cargar el historial de pedidos: $message',
          type: AppMessageType.error,
        );
      });
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'No se pudo cargar el historial de pedidos:\n$message',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildRewardsHistoryError(Object error) {
    final message = AppNotifications.translateToSpanish(error);
    if (!identical(_lastRewardsError, error)) {
      _lastRewardsError = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AppNotifications.show(
          context,
          'No se pudo cargar el historial de movimientos: $message',
          type: AppMessageType.error,
        );
      });
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'No se pudo cargar el historial de movimientos:\n$message',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Mi Perfil')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final name = _profileData?['full_name'] ?? 'Usuario K\'OTEMAL';
    final phone = _profileData?['phone'] ?? 'Sin número';
    final role = (_profileData?['role'] ?? 'cliente').toString().toLowerCase();
    final points = (_profileData?['points'] as num?)?.toInt() ?? 0;
    final unlockedReward = RewardTier.bestAvailableFor(points);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          'Información de Perfil',
          style: TextStyle(color: AppColors.primary),
        ),
        backgroundColor: AppColors.logoBackground,
        foregroundColor: AppColors.primary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Editar datos',
            onPressed: _showEditProfileDialog,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Center(
              child: CircleAvatar(
                radius: 45,
                backgroundColor: AppColors.surface,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'U',
                  style: const TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.bold,
                    color: AppColors.secondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              name,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            Text(
              _userEmail ?? '',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
              ),
            ),
            if (role != 'cliente') ...[
              const SizedBox(height: 10),
              Chip(
                label: Text(
                  'ROL: ${role.toUpperCase()}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: AppColors.primary,
                  ),
                ),
                backgroundColor: AppColors.surface,
                side: const BorderSide(color: AppColors.border),
              ),
            ],
            const SizedBox(height: 20),

            Card(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
                side: const BorderSide(color: AppColors.border),
              ),
              child: ListTile(
                leading: const Icon(Icons.stars, color: Colors.amber, size: 36),
                title: const Text(
                  'Puntos K\'OTEMAL',
                  style: TextStyle(color: AppColors.primary),
                ),
                subtitle: Text(
                  unlockedReward == null
                      ? '$points puntos acumulados · Aún no desbloqueas descuentos'
                      : '$points puntos acumulados · ${Formatters.currency(unlockedReward.discountAmount)} de descuento desbloqueado',
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                trailing: const Icon(
                  Icons.arrow_forward_ios,
                  size: 16,
                  color: AppColors.primary,
                ),
                onTap: _showRewardsModal,
              ),
            ),
            const SizedBox(height: 10),

            _buildSocialSection(),
            const SizedBox(height: 10),

            Card(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
                side: const BorderSide(color: AppColors.border),
              ),
              child: ListTile(
                leading: const Icon(Icons.phone, color: AppColors.secondary),
                title: const Text(
                  'Teléfono',
                  style: TextStyle(color: AppColors.primary),
                ),
                subtitle: Text(
                  phone,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: 'Editar datos',
                  color: AppColors.primary,
                  onPressed: _showEditProfileDialog,
                ),
              ),
            ),
            const SizedBox(height: 10),

            Card(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
                side: const BorderSide(color: AppColors.border),
              ),
              child: ListTile(
                leading: const Icon(
                  Icons.receipt_long,
                  color: AppColors.secondary,
                ),
                title: const Text(
                  'Mis Pedidos',
                  style: TextStyle(color: AppColors.primary),
                ),
                subtitle: const Text(
                  'Consultar estado y ver ruta en el mapa',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                trailing: const Icon(
                  Icons.arrow_forward_ios,
                  size: 16,
                  color: AppColors.primary,
                ),
                onTap: _showMyOrdersModal,
              ),
            ),
            const SizedBox(height: 10),

            Card(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
                side: const BorderSide(color: AppColors.border),
              ),
              child: ListenableBuilder(
                listenable: OrderAlertService.instance,
                builder: (context, _) {
                  final service = OrderAlertService.instance;
                  return ListTile(
                    leading: const Icon(
                      Icons.notifications_active_outlined,
                      color: AppColors.secondary,
                    ),
                    title: const Text(
                      'Alertas y Sonidos',
                      style: TextStyle(color: AppColors.primary),
                    ),
                    subtitle: Text(
                      _alertStatusLabel(service),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    trailing: const Icon(
                      Icons.arrow_forward_ios,
                      size: 16,
                      color: AppColors.primary,
                    ),
                    onTap: () => showAlertSettingsSheet(context),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),

            // Tarjeta de actualización, completamente oculta en la Web
            if (!kIsWeb) ...[
              const AppUpdateCard(
                backgroundColor: AppColors.surface,
                accentColor: AppColors.secondary,
              ),
              const SizedBox(height: 20),
            ],

            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.secondary,
                  side: const BorderSide(color: AppColors.secondary),
                ),
                onPressed: _signOut,
                icon: const Icon(Icons.logout),
                label: const Text('Cerrar Sesión'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({
    required this.initialName,
    required this.initialPhone,
    required this.email,
  });

  final String initialName;
  final String initialPhone;
  final String email;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  final _supabase = Supabase.instance.client;
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _phoneController = TextEditingController(text: widget.initialPhone);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_formKey.currentState?.validate() != true) return;

    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final newName = _nameController.text.trim();
    final newPhone = _phoneController.text.trim();

    setState(() => _saving = true);
    try {
      await _supabase
          .from('profiles')
          .update({'full_name': newName, 'phone': newPhone})
          .eq('id', user.id);

      await _supabase.auth.updateUser(
        UserAttributes(data: {'full_name': newName, 'phone': newPhone}),
      );

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppNotifications.show(
        context,
        'No se pudieron actualizar los datos: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Editar datos'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nombre completo',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final text = (value ?? '').trim();
                  return text.isEmpty ? 'Escribe tu nombre completo' : null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Teléfono',
                  hintText: '5555 5555',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final digits = (value ?? '').replaceAll(RegExp(r'\D'), '');
                  if (digits.isEmpty) return null;
                  return digits.length < 8
                      ? 'Ingresa al menos 8 dígitos'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: widget.email,
                enabled: false,
                decoration: const InputDecoration(
                  labelText: 'Correo electrónico',
                  border: OutlineInputBorder(),
                  helperText:
                      'El correo de inicio de sesión no se puede modificar',
                  helperMaxLines: 2,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving
              ? null
              : () {
                  if (!mounted) return;
                  Navigator.of(context).pop(false);
                },
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Guardar'),
        ),
      ],
    );
  }
}
