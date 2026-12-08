import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/location_service.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/map_style_selector.dart';

class OrderTrackingScreen extends StatefulWidget {
  final int orderId;
  const OrderTrackingScreen({super.key, required this.orderId});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  final _supabase = Supabase.instance.client;
  // Local K'OTEMAL (Sololá)
  final LatLng _restaurantLocation = const LatLng(14.643973, -91.120232);

  List<LatLng> _routePoints = [];
  MapTileStyle _mapTileStyle = MapTileStyle.standard;
  LatLng? _lastRoutedOrigin;
  int _etaMinutes = 0;
  double _distanceKm = 0;
  bool _isFetchingRoute = false;
  Object? _lastOrderError;

  Future<void> _updateRouteIfNeeded(LatLng origin, LatLng destination) async {
    if (_isFetchingRoute) return;

    if (_routePoints.isNotEmpty && _lastRoutedOrigin != null) {
      final movedMeters = const Distance().as(
        LengthUnit.Meter,
        _lastRoutedOrigin!,
        origin,
      );
      if (movedMeters <= 40) return;
    }

    _lastRoutedOrigin = origin;
    _isFetchingRoute = true;

    final result = await LocationService().getDrivingRoute(origin, destination);

    if (!mounted) return;

    setState(() {
      _routePoints = result.points;
      _etaMinutes = result.durationMinutes;
      _distanceKm = result.distanceKm;
      _isFetchingRoute = false;
    });
  }

  int _getDeliveryStatusStep(String status) {
    switch (status) {
      case 'pendiente':
        return 0;
      case 'en cocina':
        return 1;
      case 'listo':
        return 2;
      case 'en camino':
        return 3;
      case 'entregado':
        return 4;
      default:
        return 0;
    }
  }

  int _getOnSiteStatusStep(String status) {
    switch (status) {
      case 'pendiente':
        return 0;
      case 'en cocina':
        return 1;
      case 'listo':
        return 2;
      case 'entregado':
        return 2;
      default:
        return 0;
    }
  }

  Widget _buildEstimatedReadyCard(String deliveryType, DateTime eta) {
    const accent = Color(0xFFC25229);
    final message = switch (deliveryType) {
      'local' =>
        'Tu pedido estará listo aprox. a las ${Formatters.time12h(eta)}',
      'para_llevar' =>
        'Podrás recogerlo aprox. a las ${Formatters.time12h(eta)}',
      'domicilio' =>
        'Llegada aprox. a tu dirección: ${Formatters.time12h(eta)}',
      _ => 'Tu pedido estará listo aprox. a las ${Formatters.time12h(eta)}',
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF6F1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent, width: 1.4),
      ),
      child: Row(
        children: [
          const Icon(Icons.schedule, color: accent, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: accent,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderError(Object error) {
    final message = AppNotifications.translateToSpanish(error);
    if (!identical(_lastOrderError, error)) {
      _lastOrderError = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AppNotifications.show(
          context,
          'No se pudo cargar el seguimiento del pedido: $message',
          type: AppMessageType.error,
        );
      });
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'No se pudo cargar el seguimiento del pedido:\n$message',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.secondary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          "K'OTEMAL - Seguimiento",
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: AppColors.secondary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _supabase
            .from('orders')
            .stream(primaryKey: ['id'])
            .eq('id', widget.orderId),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _buildOrderError(snapshot.error!);
          }
          if (!snapshot.hasData || snapshot.data!.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          final order = snapshot.data!.first;
          final status = (order['status'] ?? 'pendiente') as String;
          final deliveryType =
              (order['delivery_type'] ?? 'domicilio') as String;
          final tableNumber = order['table_number']?.toString() ?? '';
          final total = order['total']?.toString() ?? '0.0';
          final isDelivery = deliveryType == 'domicilio';
          final estimatedReadyAt = DateTime.tryParse(
            order['estimated_ready_at']?.toString() ?? '',
          );

          // VISTA 1: Pedidos en Local o Para Llevar (Sin Mapa)
          if (!isDelivery) {
            final onSiteStep = _getOnSiteStatusStep(status);
            final isReady = status == 'listo' || status == 'entregado';

            return Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  const Spacer(),
                  // Icono representativo
                  CircleAvatar(
                    radius: 50,
                    backgroundColor: isReady
                        ? Colors.green.shade100
                        : AppColors.surface,
                    child: Icon(
                      isReady
                          ? Icons.check_circle
                          : (deliveryType == 'local'
                                ? Icons.table_restaurant
                                : Icons.takeout_dining),
                      size: 60,
                      color: isReady ? Colors.green : AppColors.secondary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '¡Pedido Registrado con Éxito!',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    deliveryType == 'local'
                        ? 'Consumo en mesa: $tableNumber'
                        : 'Pedido para recoger en mostrador',
                    style: TextStyle(
                      fontSize: 16,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: isReady
                          ? Colors.green.shade50
                          : Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isReady ? Colors.green : Colors.amber.shade800,
                      ),
                    ),
                    child: Text(
                      isReady
                          ? '¡TU PEDIDO ESTÁ LISTO!'
                          : 'ESTADO: ${status.toUpperCase()}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isReady
                            ? Colors.green.shade800
                            : Colors.amber.shade900,
                      ),
                    ),
                  ),
                  if (status != 'entregado' && estimatedReadyAt != null) ...[
                    const SizedBox(height: 16),
                    _buildEstimatedReadyCard(deliveryType, estimatedReadyAt),
                  ],
                  const SizedBox(height: 30),

                  // Barra de progreso de cocina
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _StatusIcon(
                        icon: Icons.receipt,
                        label: 'Recibido',
                        active: onSiteStep >= 0,
                      ),
                      _StatusLine(active: onSiteStep >= 1),
                      _StatusIcon(
                        icon: Icons.soup_kitchen,
                        label: 'En Cocina',
                        active: onSiteStep >= 1,
                      ),
                      _StatusLine(active: onSiteStep >= 2),
                      _StatusIcon(
                        icon: deliveryType == 'local'
                            ? Icons.restaurant
                            : Icons.shopping_bag,
                        label: deliveryType == 'local' ? 'Servido' : 'Listo',
                        active: onSiteStep >= 2,
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Mensaje orientador para el comensal
                  Card(
                    color: AppColors.surface,
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppColors.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        children: [
                          Icon(
                            isReady
                                ? Icons.notifications_active
                                : Icons.hourglass_top,
                            color: isReady ? Colors.green : AppColors.secondary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              deliveryType == 'local'
                                  ? (isReady
                                        ? 'Tu comida ya está lista y será servida en tu mesa.'
                                        : 'Tu orden se está preparando en la cocina. Enseguida te la llevamos a la mesa.')
                                  : (isReady
                                        ? '¡Ya puedes pasar al mostrador a retirar tu comida!'
                                        : 'Tu orden está en preparación. Te avisaremos cuando puedas recogerla.'),
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Total: Q$total',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const Spacer(),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.secondary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () =>
                          Navigator.of(context).popUntil((r) => r.isFirst),
                      child: const Text('Volver al Menú Principal'),
                    ),
                  ),
                ],
              ),
            );
          }

          // VISTA 2: Pedidos A Domicilio (Con Mapa y Repartidor)
          final lat = order['delivery_latitude'] as double? ?? 14.643973;
          final lng = order['delivery_longitude'] as double? ?? -91.120232;
          final clientLocation = LatLng(lat, lng);

          final driverLat = order['driver_latitude'] as double?;
          final driverLng = order['driver_longitude'] as double?;
          final driverLocation = (driverLat != null && driverLng != null)
              ? LatLng(driverLat, driverLng)
              : null;

          final currentStep = _getDeliveryStatusStep(status);

          WidgetsBinding.instance.addPostFrameCallback((_) {
            _updateRouteIfNeeded(
              driverLocation ?? _restaurantLocation,
              clientLocation,
            );
          });

          return Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                color: AppColors.background,
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _StatusIcon(
                          icon: Icons.receipt,
                          label: 'Recibido',
                          active: currentStep >= 0,
                        ),
                        _StatusLine(active: currentStep >= 1),
                        _StatusIcon(
                          icon: Icons.soup_kitchen,
                          label: 'En cocina',
                          active: currentStep >= 1,
                        ),
                        _StatusLine(active: currentStep >= 2),
                        _StatusIcon(
                          icon: Icons.inventory_2,
                          label: 'Listo',
                          active: currentStep >= 2,
                        ),
                        _StatusLine(active: currentStep >= 3),
                        _StatusIcon(
                          icon: Icons.two_wheeler,
                          label: 'En camino',
                          active: currentStep >= 3,
                        ),
                        _StatusLine(active: currentStep >= 4),
                        _StatusIcon(
                          icon: Icons.home,
                          label: 'Entregado',
                          active: currentStep >= 4,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'ESTADO: ${status.toUpperCase()}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.secondary,
                      ),
                    ),
                    if (status != 'entregado' && estimatedReadyAt != null) ...[
                      const SizedBox(height: 12),
                      _buildEstimatedReadyCard(deliveryType, estimatedReadyAt),
                    ],
                    if (status == 'en camino' && driverLocation != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          '🏍️ ¡El repartidor va en camino! Puedes ver su avance en el mapa.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.blueAccent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    FlutterMap(
                      options: MapOptions(
                        initialCenter: clientLocation,
                        initialZoom: 14,
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: _mapTileStyle.urlTemplate,
                          userAgentPackageName: 'com.kotemal.app',
                        ),
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: _routePoints.isNotEmpty
                                  ? _routePoints
                                  : [
                                      driverLocation ?? _restaurantLocation,
                                      clientLocation,
                                    ],
                              strokeWidth: 5,
                              color: Colors.blue.shade700,
                            ),
                          ],
                        ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: _restaurantLocation,
                              width: 45,
                              height: 45,
                              child: const Icon(
                                Icons.store,
                                color: AppColors.secondary,
                                size: 38,
                              ),
                            ),
                            Marker(
                              point: clientLocation,
                              width: 45,
                              height: 45,
                              child: const Icon(
                                Icons.location_on,
                                color: Colors.red,
                                size: 40,
                              ),
                            ),
                            if (driverLocation != null && status == 'en camino')
                              Marker(
                                point: driverLocation,
                                width: 45,
                                height: 45,
                                child: const CircleAvatar(
                                  backgroundColor: Colors.blue,
                                  child: Icon(
                                    Icons.two_wheeler,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    Positioned(
                      top: 64,
                      right: 12,
                      child: MapStyleSelector(
                        onChanged: (style) {
                          setState(() => _mapTileStyle = style);
                        },
                      ),
                    ),
                    if (_etaMinutes > 0)
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black26,
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  status == 'en camino'
                                      ? Icons.directions_bike
                                      : Icons.navigation,
                                  color: Colors.blue.shade700,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Distancia a tu dirección: ${_distanceKm.toStringAsFixed(1)} km',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  height: 45,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.secondary,
                      side: const BorderSide(color: AppColors.secondary),
                    ),
                    onPressed: () => Navigator.of(
                      context,
                    ).popUntil((route) => route.isFirst),
                    child: const Text('Volver al Menú Principal'),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;

  const _StatusIcon({
    required this.icon,
    required this.label,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: active ? AppColors.secondary : Colors.grey.shade300,
          foregroundColor: Colors.white,
          child: Icon(icon, size: 20),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: active ? FontWeight.bold : FontWeight.normal,
            color: active ? Colors.black87 : Colors.grey,
          ),
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  final bool active;
  const _StatusLine({required this.active});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 25,
      height: 3,
      color: active ? AppColors.secondary : Colors.grey.shade300,
    );
  }
}
