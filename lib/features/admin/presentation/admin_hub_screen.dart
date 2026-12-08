import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/store_hours_service.dart';
import '../../../core/utils/app_notifications.dart';
import 'analytics_screen.dart';
import 'cash_closing_screen.dart';
import 'expenses_screen.dart';
import 'orders_dashboard_screen.dart';
import 'product_edit_screen.dart';
import 'promotions_social_screen.dart';
import 'recipe_costing_screen.dart';
import 'users_roles_screen.dart';
import '../../delivery/presentation/driver_orders_screen.dart';

/// Hub centralizado de gestión operativa y administrativa.
///
/// Muestra únicamente las secciones a las que el usuario tiene permiso,
/// según las banderas que recibe desde [MenuScreen].
class AdminHubScreen extends StatefulWidget {
  final bool isAdmin;
  final bool canViewKitchen;
  final bool canViewDriver;
  final bool canViewCashClosing;
  final bool canViewExpenses;
  final bool canViewUsers;
  final bool canViewAnalytics;
  final bool canManageMenu;
  final List<String> allowedModules;

  const AdminHubScreen({
    super.key,
    this.isAdmin = false,
    required this.canViewKitchen,
    required this.canViewDriver,
    required this.canViewCashClosing,
    required this.canViewExpenses,
    required this.canViewUsers,
    required this.canViewAnalytics,
    required this.canManageMenu,
    this.allowedModules = const [],
  });

  @override
  State<AdminHubScreen> createState() => _AdminHubScreenState();
}

class _AdminHubScreenState extends State<AdminHubScreen> {
  final _supabase = Supabase.instance.client;

  bool _isLoading = true;
  String _fullName = '';
  String _role = 'cliente';

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final res = await _supabase
          .from('profiles')
          .select('full_name, role')
          .eq('id', user.id)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _isLoading = false;
          _fullName = (res?['full_name'] ?? '').toString();
          _role = (res?['role'] ?? 'cliente').toString();
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String get _roleLabel {
    switch (_role) {
      case 'admin':
        return 'Administrador';
      case 'cocinero':
      case 'cocina':
        return 'Cocina';
      case 'repartidor':
        return 'Repartidor';
      default:
        return 'Cliente';
    }
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Buenos días';
    if (hour < 18) return 'Buenas tardes';
    return 'Buenas noches';
  }

  List<_HubOption> _buildOptions(BuildContext context) {
    return [
      if (widget.canViewKitchen)
        _HubOption(
          title: 'Panel de Cocina',
          description:
              'Recibe comandas en tiempo real, cambia estados a listo y gestiona tiempos.',
          icon: Icons.soup_kitchen,
          color: const Color(0xFFC25229),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OrdersDashboardScreen()),
          ),
        ),
      if (widget.canViewDriver)
        _HubOption(
          title: 'Rutas y Entregas',
          description:
              'Toma pedidos a domicilio, comparte GPS en vivo y marca entregas.',
          icon: Icons.two_wheeler,
          color: const Color(0xFF4B2618),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DriverOrdersScreen(isAdmin: widget.isAdmin),
            ),
          ),
        ),
      if (widget.canViewCashClosing)
        _HubOption(
          title: 'Cierre de Caja',
          description:
              'Revisa ventas del día en efectivo y transferencia, y registra el arqueo.',
          icon: Icons.point_of_sale,
          color: const Color(0xFF2E7D4F),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CashClosingScreen()),
          ),
        ),
      if (widget.canViewExpenses)
        _HubOption(
          title: 'Registro de Gastos',
          description:
              'Anota compras de insumos, gas o pagos del día y descuéntalos del cierre.',
          icon: Icons.receipt_long,
          color: Colors.amber.shade800,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ExpensesScreen()),
          ),
        ),
      if (widget.canViewUsers)
        _HubOption(
          title: 'Usuarios y Permisos',
          description:
              'Asigna roles y controla qué pantallas puede ver cada miembro del equipo.',
          icon: Icons.manage_accounts,
          color: Colors.indigo,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const UsersRolesScreen()),
          ),
        ),
      if (widget.canViewAnalytics)
        _HubOption(
          title: 'Estadísticas y Análisis',
          description:
              'Top 10 clientes, platillos más y menos vendidos, horas pico y días fuertes.',
          icon: Icons.insights,
          color: Colors.deepPurple,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AnalyticsScreen()),
          ),
        ),
      if (widget.canManageMenu ||
          widget.isAdmin ||
          widget.allowedModules.contains('costos'))
        _HubOption(
          title: 'Costos y Recetas',
          description:
              'Calcula el costo de ingredientes por platillo, margen de ganancia y precio sugerido.',
          icon: Icons.calculate_outlined,
          color: Colors.brown.shade700,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const RecipeCostingScreen()),
          ),
        ),
      if (widget.canManageMenu)
        _HubOption(
          title: 'Gestión de Menú',
          description:
              'Crea nuevos platillos, sube fotos por variante y marca productos agotados.',
          icon: Icons.restaurant_menu,
          color: Colors.purple.shade700,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ProductEditScreen()),
          ),
        ),
      if (widget.canManageMenu ||
          widget.isAdmin ||
          widget.allowedModules.contains('promociones') ||
          widget.allowedModules.contains('redes_sociales'))
        _HubOption(
          title: 'Promociones y Redes Sociales',
          description:
              'Gestiona banners, GIFs, enlaces sociales y puntos de recompensa.',
          icon: Icons.campaign_outlined,
          color: const Color(0xFFC25229),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PromotionsSocialScreen()),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final options = _buildOptions(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF3ECE4),
      appBar: AppBar(
        title: const Text("Panel de Control"),
        centerTitle: true,
        backgroundColor: const Color(0xFFE9E1D9),
        foregroundColor: const Color(0xFF4B2618),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Color(0xFF4B2618)),
        titleTextStyle: const TextStyle(
          color: Color(0xFF4B2618),
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isLoading)
                const Center(child: CircularProgressIndicator())
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$_greeting${_fullName.isNotEmpty ? ', $_fullName' : ''}',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF4B2618),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFC25229).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(
                            0xFFC25229,
                          ).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        _roleLabel,
                        style: const TextStyle(
                          color: Color(0xFFC25229),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 28),
              if (widget.isAdmin) ...[
                const _StoreHoursAdminCard(),
                const SizedBox(height: 20),
              ],
              if (options.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Text(
                      'No tienes accesos operativos asignados.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF6E574F)),
                    ),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth > 600;
                    return GridView.count(
                      crossAxisCount: isWide ? 2 : 1,
                      childAspectRatio: isWide ? 3.0 : 2.6,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      children: options
                          .map((o) => _HubCard(option: o))
                          .toList(),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreHoursAdminCard extends StatefulWidget {
  const _StoreHoursAdminCard();

  @override
  State<_StoreHoursAdminCard> createState() => _StoreHoursAdminCardState();
}

class _StoreHoursAdminCardState extends State<_StoreHoursAdminCard> {
  final _storeHoursService = StoreHoursService();
  StreamSubscription<StoreHoursStatus>? _statusSubscription;
  StoreHoursStatus? _status;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _statusSubscription = _storeHoursService.watchStoreStatus().listen((
      status,
    ) {
      if (!mounted || _isSaving) return;
      setState(() => _status = status);
    });
  }

  @override
  void dispose() {
    _statusSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadStatus({bool forceRefresh = false}) async {
    if (_isSaving && !forceRefresh) return;
    final status = await _storeHoursService.getCurrentStatus(
      forceRefresh: forceRefresh,
    );
    if (mounted) setState(() => _status = status);
  }

  Future<void> _runUpdate({
    required StoreHoursSettings optimisticSettings,
    required Future<void> Function() update,
  }) async {
    if (_isSaving) return;
    final previousStatus = _status;
    setState(() {
      _isSaving = true;
      _status = StoreHoursService.evaluate(optimisticSettings, DateTime.now());
    });
    try {
      await update();
      await _loadStatus(forceRefresh: true);
    } catch (error) {
      if (mounted) {
        setState(() => _status = previousStatus);
        AppNotifications.show(
          context,
          'No se pudo guardar el horario: ${AppNotifications.translateToSpanish(error)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _editHours({required bool isOpening}) async {
    final status = _status;
    if (status == null || _isSaving) return;
    final settings = status.settings;
    final selected = await showTimePicker(
      context: context,
      initialEntryMode: TimePickerEntryMode.input,
      initialTime: isOpening
          ? TimeOfDay(hour: settings.openHour, minute: settings.openMinute)
          : TimeOfDay(hour: settings.closeHour, minute: settings.closeMinute),
      helpText: isOpening ? 'HORA DE APERTURA' : 'HORA DE CIERRE',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(1.0)),
        child: child!,
      ),
    );
    if (selected == null || !mounted) return;

    final optimisticSettings = settings.copyWith(
      openHour: isOpening ? selected.hour : null,
      openMinute: isOpening ? selected.minute : null,
      closeHour: isOpening ? null : selected.hour,
      closeMinute: isOpening ? null : selected.minute,
    );
    await _runUpdate(
      optimisticSettings: optimisticSettings,
      update: () => _storeHoursService.updateHours(
        openHour: optimisticSettings.openHour,
        openMinute: optimisticSettings.openMinute,
        closeHour: optimisticSettings.closeHour,
        closeMinute: optimisticSettings.closeMinute,
      ),
    );
  }

  Future<void> _editReportPhones() async {
    final status = _status;
    if (status == null || _isSaving) return;

    final updatedSettings = await showDialog<StoreHoursSettings>(
      context: context,
      builder: (_) => _ReportPhonesAdminDialog(settings: status.settings),
    );
    if (updatedSettings == null || !mounted) return;
    setState(() {
      _status = StoreHoursService.evaluate(updatedSettings, DateTime.now());
    });
  }

  Future<void> _editBusinessPhone() async {
    final status = _status;
    if (status == null || _isSaving) return;

    final updatedSettings = await showDialog<StoreHoursSettings>(
      context: context,
      builder: (_) => _BusinessPhoneAdminDialog(settings: status.settings),
    );
    if (updatedSettings == null || !mounted) return;
    setState(() {
      _status = StoreHoursService.evaluate(updatedSettings, DateTime.now());
    });
    AppNotifications.show(
      context,
      'Teléfono del local actualizado ✓',
      type: AppMessageType.success,
    );
  }

  String _reportPhonesSummary(StoreHoursSettings settings) {
    final phones = [
      if (settings.reportPhone1.isNotEmpty)
        'Número 1: ${settings.reportPhone1}',
      if (settings.reportPhone2.isNotEmpty)
        'Número 2: ${settings.reportPhone2}',
    ];
    return phones.isEmpty ? 'Sin configurar' : phones.join('\n');
  }

  Color _badgeColor(StoreHoursState state) => switch (state) {
    StoreHoursState.open => Colors.green.shade700,
    StoreHoursState.early => Colors.amber.shade800,
    StoreHoursState.closed => Colors.red.shade700,
  };

  @override
  Widget build(BuildContext context) {
    final status = _status;

    return Card(
      color: const Color(0xFFFAF6F1),
      elevation: 1,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFE2D8CE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.schedule, color: Color(0xFFC25229)),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Horario y Estado del Local',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF4B2618),
                    ),
                  ),
                ),
              ],
            ),
            if (status == null)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _badgeColor(status.state).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _badgeColor(status.state).withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  status.badgeLabel,
                  style: TextStyle(
                    color: _badgeColor(status.state),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: 'auto',
                      icon: Icon(Icons.autorenew),
                      label: Text('Auto'),
                    ),
                    ButtonSegment(
                      value: 'open',
                      icon: Icon(Icons.storefront),
                      label: Text('Abierto'),
                    ),
                    ButtonSegment(
                      value: 'closed',
                      icon: Icon(Icons.store_mall_directory_outlined),
                      label: Text('Cerrado'),
                    ),
                  ],
                  selected: {status.settings.manualOverride},
                  onSelectionChanged: _isSaving
                      ? null
                      : (selection) {
                          final override = selection.first;
                          _runUpdate(
                            optimisticSettings: status.settings.copyWith(
                              manualOverride: override,
                            ),
                            update: () => _storeHoursService
                                .updateManualOverride(override),
                          );
                        },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => _editHours(isOpening: true),
                      icon: const Icon(Icons.login, size: 18),
                      label: Text('Apertura: ${status.openingTimeLabel}'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => _editHours(isOpening: false),
                      icon: const Icon(Icons.logout, size: 18),
                      label: Text('Cierre: ${status.closingTimeLabel}'),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.contact_phone_outlined,
                  color: Color(0xFFC25229),
                ),
                title: const Text('Números de Reporte WhatsApp'),
                subtitle: Text(_reportPhonesSummary(status.settings)),
                trailing: const Icon(Icons.chevron_right),
                onTap: _isSaving ? null : _editReportPhones,
              ),
              const Divider(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.store_mall_directory_outlined,
                  color: Color(0xFF25D366),
                ),
                title: const Text('Teléfono / WhatsApp del Local'),
                subtitle: Text(
                  status.settings.businessPhone.isEmpty
                      ? 'Sin configurar'
                      : status.settings.businessPhone,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _isSaving ? null : _editBusinessPhone,
              ),
              if (_isSaving) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(minHeight: 3),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ReportPhonesAdminDialog extends StatefulWidget {
  const _ReportPhonesAdminDialog({required this.settings});

  final StoreHoursSettings settings;

  @override
  State<_ReportPhonesAdminDialog> createState() =>
      _ReportPhonesAdminDialogState();
}

class _ReportPhonesAdminDialogState extends State<_ReportPhonesAdminDialog> {
  late final _phone1Controller = TextEditingController(
    text: widget.settings.reportPhone1,
  );
  late final _phone2Controller = TextEditingController(
    text: widget.settings.reportPhone2,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _phone1Controller.dispose();
    _phone2Controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final phone1 = _phone1Controller.text.trim();
    final phone2 = _phone2Controller.text.trim();
    if ((phone1.isNotEmpty &&
            StoreHoursService.normalizeWhatsAppPhone(phone1) == null) ||
        (phone2.isNotEmpty &&
            StoreHoursService.normalizeWhatsAppPhone(phone2) == null)) {
      setState(() => _error = 'Ingresa números de WhatsApp válidos.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StoreHoursService().updateReportPhones(
        reportPhone1: phone1,
        reportPhone2: phone2,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        widget.settings.copyWith(reportPhone1: phone1, reportPhone2: phone2),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'No se pudieron guardar los números: ${AppNotifications.translateToSpanish(error)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Números de Reporte WhatsApp'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _phone1Controller,
              enabled: !_saving,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Número 1 (Ej. Socio / Dueño)',
                hintText: 'Ej. 55551234',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _phone2Controller,
              enabled: !_saving,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Número 2 (Ej. Esposa / Administración)',
                hintText: 'Ej. 55554321',
                prefixIcon: Icon(Icons.manage_accounts_outlined),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Para Guatemala, si el número tiene 8 dígitos se agregará '
              'automáticamente el prefijo 502 al abrir WhatsApp.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(_saving ? 'Guardando...' : 'Guardar'),
        ),
      ],
    );
  }
}

class _BusinessPhoneAdminDialog extends StatefulWidget {
  const _BusinessPhoneAdminDialog({required this.settings});

  final StoreHoursSettings settings;

  @override
  State<_BusinessPhoneAdminDialog> createState() =>
      _BusinessPhoneAdminDialogState();
}

class _BusinessPhoneAdminDialogState extends State<_BusinessPhoneAdminDialog> {
  late final _phoneController = TextEditingController(
    text: widget.settings.businessPhone,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    final phone = clear ? '' : _phoneController.text.trim();
    if (!StoreHoursService.isValidBusinessPhone(phone)) {
      setState(
        () => _error =
            'Ingresa un número con al menos 8 dígitos o déjalo vacío.',
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StoreHoursService().updateBusinessPhone(phone);
      if (!mounted) return;
      Navigator.pop(context, widget.settings.copyWith(businessPhone: phone));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'No se pudo guardar el teléfono: ${AppNotifications.translateToSpanish(error)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Teléfono / WhatsApp del Local'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _phoneController,
              enabled: !_saving,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Número del local',
                hintText: 'Ej. 55551234',
                prefixIcon: Icon(Icons.phone_in_talk_outlined),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Este número se usará en el botón de contacto del menú. '
              'Para Guatemala, si tiene 8 dígitos se agregará automáticamente '
              'el prefijo 502 al abrir WhatsApp.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => _save(clear: true),
          style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
          child: const Text('Limpiar/Quitar'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton.icon(
          onPressed: _saving ? null : () => _save(),
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(_saving ? 'Guardando...' : 'Guardar'),
        ),
      ],
    );
  }
}

class _HubOption {
  final String title;
  final String description;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _HubOption({
    required this.title,
    required this.description,
    required this.icon,
    required this.color,
    required this.onTap,
  });
}

class _HubCard extends StatelessWidget {
  final _HubOption option;

  const _HubCard({required this.option});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFFFAF6F1),
      elevation: 1,
      shadowColor: Colors.black.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFE2D8CE)),
      ),
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: option.onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: option.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Icon(option.icon, color: option.color, size: 34),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      option.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF4B2618),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      option.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF6E574F),
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF8C6D62)),
            ],
          ),
        ),
      ),
    );
  }
}
