import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MapTileStyle {
  final String id;
  final String name;
  final IconData icon;
  final String urlTemplate;

  const MapTileStyle({
    required this.id,
    required this.name,
    required this.icon,
    required this.urlTemplate,
  });

  static const standard = MapTileStyle(
    id: 'standard',
    name: 'Estándar',
    icon: Icons.map_outlined,
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  );

  static const satellite = MapTileStyle(
    id: 'satellite',
    name: 'Satélite',
    icon: Icons.satellite_alt_outlined,
    urlTemplate:
        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
  );

  static const values = [standard, satellite];

  static MapTileStyle fromId(String? id) {
    return values.firstWhere((style) => style.id == id, orElse: () => standard);
  }
}

class MapStyleSelector extends StatefulWidget {
  final ValueChanged<MapTileStyle> onChanged;

  const MapStyleSelector({super.key, required this.onChanged});

  @override
  State<MapStyleSelector> createState() => _MapStyleSelectorState();
}

class _MapStyleSelectorState extends State<MapStyleSelector> {
  static const _preferenceKey = 'preferred_map_tile_style';

  MapTileStyle _selectedStyle = MapTileStyle.standard;

  @override
  void initState() {
    super.initState();
    _restorePreference();
  }

  Future<void> _restorePreference() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final style = MapTileStyle.fromId(preferences.getString(_preferenceKey));
      if (!mounted) return;
      setState(() => _selectedStyle = style);
      widget.onChanged(style);
    } catch (_) {}
  }

  Future<void> _selectStyle(MapTileStyle style) async {
    if (_selectedStyle.id == style.id) return;
    setState(() => _selectedStyle = style);
    widget.onChanged(style);

    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_preferenceKey, style.id);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<MapTileStyle>(
      tooltip: 'Cambiar vista de mapa',
      position: PopupMenuPosition.under,
      onSelected: _selectStyle,
      itemBuilder: (context) => [
        for (final style in MapTileStyle.values)
          PopupMenuItem<MapTileStyle>(
            value: style,
            child: Row(
              children: [
                Icon(style.icon, size: 20, color: Colors.black87),
                const SizedBox(width: 10),
                Expanded(child: Text(style.name)),
                if (_selectedStyle.id == style.id)
                  const Icon(Icons.check, size: 20, color: Colors.green),
              ],
            ),
          ),
      ],
      child: Material(
        color: Colors.white,
        elevation: 4,
        shadowColor: Colors.black26,
        shape: const CircleBorder(),
        child: const SizedBox(
          width: 40,
          height: 40,
          child: Icon(Icons.layers_rounded, color: Colors.black87, size: 22),
        ),
      ),
    );
  }
}
