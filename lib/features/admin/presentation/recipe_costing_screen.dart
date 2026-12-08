import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart' hide Border, BorderStyle;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/share_excel_file.dart';

const _units = ['lb', 'unidad', 'g', 'kg', 'mg', 'oz', 'L', 'ml', 'fl_oz'];

/// Conversión de unidades compatible con el costo por unidad de compra.
class UnitConverter {
  static const _families = <String, String>{
    'mg': 'weight',
    'g': 'weight',
    'oz': 'weight',
    'lb': 'weight',
    'kg': 'weight',
    'ml': 'volume',
    'fl_oz': 'volume',
    'L': 'volume',
    'unidad': 'count',
  };

  static const _factors = <String, Map<String, double>>{
    'weight': {
      'g': 1.0,
      'oz': 28.3495,
      'lb': 453.592,
      'kg': 1000.0,
      'mg': 0.001,
    },
    'volume': {'ml': 1.0, 'fl_oz': 29.5735, 'L': 1000.0},
    'count': {'unidad': 1.0},
  };

  static const _labels = <String, String>{
    'lb': 'lb (Libra)',
    'oz': 'oz (Onza)',
    'g': 'g (Gramo)',
    'mg': 'mg (Miligramo)',
    'kg': 'kg (Kilogramo)',
    'L': 'L (Litro)',
    'ml': 'ml (Mililitro)',
    'fl_oz': 'fl_oz (Onza fl.)',
    'unidad': 'unidad (Unidad)',
  };

  static String familyOf(String unit) => _families[unit] ?? 'count';

  static List<String> compatibleUnits(String unit) {
    return List<String>.unmodifiable(
      _factors[familyOf(unit)]?.keys ?? const ['unidad'],
    );
  }

  static double convert(
    double amount, {
    required String from,
    required String to,
  }) {
    final fromFamily = familyOf(from);
    final toFamily = familyOf(to);
    if (fromFamily != toFamily) {
      throw ArgumentError('Unidades incompatibles: $from y $to');
    }

    final fromFactor = _factors[fromFamily]?[from];
    final toFactor = _factors[toFamily]?[to];
    if (fromFactor == null || toFactor == null) {
      throw ArgumentError('Unidad no soportada: $from o $to');
    }
    return amount * fromFactor / toFactor;
  }

  static String label(String unit) => _labels[unit] ?? unit;
}

int _asInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

String _quantityText(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value
      .toStringAsFixed(2)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'[.]$'), '');
}

String _preciseQuantityText(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value
      .toStringAsFixed(4)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'[.]$'), '');
}

String _unitCostText(double cost, String unit) =>
    'Q${cost.toStringAsFixed(4)} / $unit';

double _costForUnit({
  required double amount,
  required String fromUnit,
  required String purchaseUnit,
  required double purchaseUnitCost,
}) {
  final converted = UnitConverter.convert(
    amount,
    from: fromUnit,
    to: purchaseUnit,
  );
  return converted * purchaseUnitCost;
}

String _equivalenceText(
  String purchaseUnit,
  double purchaseUnitCost, {
  bool detailed = false,
}) {
  final family = UnitConverter.familyOf(purchaseUnit);
  if (family == 'weight') {
    final oz = _costForUnit(
      amount: 1,
      fromUnit: 'oz',
      purchaseUnit: purchaseUnit,
      purchaseUnitCost: purchaseUnitCost,
    );
    final gram = _costForUnit(
      amount: 1,
      fromUnit: 'g',
      purchaseUnit: purchaseUnit,
      purchaseUnitCost: purchaseUnitCost,
    );
    final hundredGrams = _costForUnit(
      amount: 100,
      fromUnit: 'g',
      purchaseUnit: purchaseUnit,
      purchaseUnitCost: purchaseUnitCost,
    );
    if (detailed) {
      return '1 oz = Q${oz.toStringAsFixed(4)}  |  '
          '1 g = Q${gram.toStringAsFixed(4)}  |  '
          '100 g = Q${hundredGrams.toStringAsFixed(2)}';
    }
    return 'Q${oz.toStringAsFixed(2)}/oz • '
        'Q${gram.toStringAsFixed(4)}/g • '
        'Q${hundredGrams.toStringAsFixed(2)}/100 g';
  }

  if (family == 'volume') {
    final hundredMl = _costForUnit(
      amount: 100,
      fromUnit: 'ml',
      purchaseUnit: purchaseUnit,
      purchaseUnitCost: purchaseUnitCost,
    );
    final fluidOunce = _costForUnit(
      amount: 1,
      fromUnit: 'fl_oz',
      purchaseUnit: purchaseUnit,
      purchaseUnitCost: purchaseUnitCost,
    );
    if (detailed) {
      return '100 ml = Q${hundredMl.toStringAsFixed(2)}  |  '
          '1 fl_oz = Q${fluidOunce.toStringAsFixed(4)}';
    }
    return 'Q${hundredMl.toStringAsFixed(2)}/100 ml • '
        'Q${fluidOunce.toStringAsFixed(4)}/fl_oz';
  }

  return '';
}

String _defaultRecipeUnit(String ingredientUnit) {
  if ((ingredientUnit == 'lb' || ingredientUnit == 'kg')) return 'g';
  if (ingredientUnit == 'L') return 'ml';
  final compatible = UnitConverter.compatibleUnits(ingredientUnit);
  if (compatible.contains(ingredientUnit)) return ingredientUnit;
  return compatible.first;
}

String _friendlyRecipeQuantity(double quantity, String ingredientUnit) {
  if ((ingredientUnit == 'lb' || ingredientUnit == 'kg') && quantity < 1) {
    final grams = UnitConverter.convert(
      quantity,
      from: ingredientUnit,
      to: 'g',
    );
    return '${_quantityText(grams)} g '
        '(${quantity.toStringAsFixed(2)} $ingredientUnit)';
  }
  if (ingredientUnit == 'L' && quantity < 1) {
    final milliliters = UnitConverter.convert(
      quantity,
      from: ingredientUnit,
      to: 'ml',
    );
    return '${_quantityText(milliliters)} ml '
        '(${quantity.toStringAsFixed(2)} L)';
  }
  return '${_quantityText(quantity)} $ingredientUnit';
}

/// Costos de producción, recetas y simulación de precios del menú.
class RecipeCostingScreen extends StatefulWidget {
  const RecipeCostingScreen({super.key});

  @override
  State<RecipeCostingScreen> createState() => _RecipeCostingScreenState();
}

class _RecipeCostingScreenState extends State<RecipeCostingScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _ingredients = [];
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _customizations = [];
  List<Map<String, dynamic>> _recipes = [];

  int? _selectedProductId;
  int? _selectedCustomizationId;
  double _desiredMargin = 60;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _supabase
            .from('ingredients')
            .select(
              'id, name, unit, purchase_price, purchase_quantity, unit_cost',
            )
            .order('name', ascending: true),
        _supabase
            .from('products')
            .select('id, name, category, price')
            .order('category', ascending: true)
            .order('name', ascending: true),
        _supabase
            .from('product_customizations')
            .select('id, product_id, name, type, price, is_available')
            .eq('type', 'variant')
            .order('name', ascending: true),
        _supabase
            .from('product_recipes')
            .select(
              'id, product_id, customization_id, ingredient_id, quantity, '
              'ingredients(id, name, unit, purchase_price, purchase_quantity, unit_cost)',
            )
            .order('id', ascending: true),
      ]);

      if (!mounted) return;
      final products = (results[1] as List).cast<Map<String, dynamic>>();
      final customizations = (results[2] as List).cast<Map<String, dynamic>>();
      final selectedExists = products.any(
        (product) => _asInt(product['id']) == _selectedProductId,
      );
      setState(() {
        _ingredients = (results[0] as List).cast<Map<String, dynamic>>();
        _products = products;
        _customizations = customizations;
        _recipes = (results[3] as List).cast<Map<String, dynamic>>();
        if (!selectedExists) {
          _selectedProductId = products.isEmpty
              ? null
              : _asInt(products.first['id']);
        }
        final variantExists = customizations.any(
          (variant) =>
              _asInt(variant['id']) == _selectedCustomizationId &&
              _asInt(variant['product_id']) == _selectedProductId,
        );
        if (!variantExists) _selectedCustomizationId = null;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppNotifications.translateToSpanish(e);
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? get _selectedProduct {
    for (final product in _products) {
      if (_asInt(product['id']) == _selectedProductId) return product;
    }
    return null;
  }

  List<Map<String, dynamic>> get _selectedVariants {
    return _customizations
        .where((item) => _asInt(item['product_id']) == _selectedProductId)
        .toList();
  }

  Map<String, dynamic>? get _selectedVariant {
    if (_selectedCustomizationId == null) return null;
    for (final variant in _selectedVariants) {
      if (_asInt(variant['id']) == _selectedCustomizationId) return variant;
    }
    return null;
  }

  List<Map<String, dynamic>> get _selectedRecipes {
    return _recipes.where((recipe) {
      if (_asInt(recipe['product_id']) != _selectedProductId) return false;
      final customizationId = recipe['customization_id'];
      if (_selectedCustomizationId == null) return customizationId == null;
      return _asInt(customizationId) == _selectedCustomizationId;
    }).toList();
  }

  Map<String, dynamic>? _ingredientForRecipe(Map<String, dynamic> recipe) {
    final joined = recipe['ingredients'];
    if (joined is Map) return Map<String, dynamic>.from(joined);
    final ingredientId = _asInt(recipe['ingredient_id']);
    for (final ingredient in _ingredients) {
      if (_asInt(ingredient['id']) == ingredientId) return ingredient;
    }
    return null;
  }

  double _unitCost(Map<String, dynamic> ingredient) {
    final stored = ingredient['unit_cost'];
    if (stored != null) return _asDouble(stored);
    final quantity = _asDouble(ingredient['purchase_quantity']);
    if (quantity <= 0) return 0;
    return _asDouble(ingredient['purchase_price']) / quantity;
  }

  double _recipeCost(Map<String, dynamic> recipe) {
    final ingredient = _ingredientForRecipe(recipe);
    if (ingredient == null) return 0;
    return _asDouble(recipe['quantity']) * _unitCost(ingredient);
  }

  double _costOf(Iterable<Map<String, dynamic>> recipes) {
    return recipes.fold(0, (sum, recipe) => sum + _recipeCost(recipe));
  }

  double get _selectedCost => _costOf(_selectedRecipes);

  double get _selectedPrice {
    final variant = _selectedVariant;
    if (variant != null && variant['price'] != null) {
      return _asDouble(variant['price']);
    }
    return _asDouble(_selectedProduct?['price']);
  }

  double get _selectedProfit => _selectedPrice - _selectedCost;

  double get _selectedMargin {
    if (_selectedPrice <= 0) return 0;
    return (_selectedProfit / _selectedPrice) * 100;
  }

  double get _suggestedPrice {
    final marginFactor = 1 - (_desiredMargin / 100);
    if (marginFactor <= 0) return 0;
    return _selectedCost / marginFactor;
  }

  Color _marginColor(double margin) {
    if (margin >= 50) return Colors.green.shade700;
    if (margin >= 35) return Colors.amber.shade800;
    return Colors.red.shade700;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F9),
      appBar: AppBar(
        title: const Text('Costos y Recetas'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.primary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Resumen global de rentabilidad',
            onPressed: _showProfitabilitySummary,
            icon: const Icon(Icons.insights),
          ),
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _loading ? null : () => _loadData(),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.secondary,
          unselectedLabelColor: Colors.black54,
          indicatorColor: AppColors.secondary,
          tabs: const [
            Tab(text: 'Costeo por Platillo'),
            Tab(text: 'Catálogo de Insumos'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _buildError()
          : TabBarView(
              controller: _tabController,
              children: [_buildCostingTab(), _buildIngredientsTab()],
            ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 12),
            Text(
              'No se pudo cargar el módulo de recetas: $_error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => _loadData(),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIngredientsTab() {
    return RefreshIndicator(
      onRefresh: () => _loadData(showLoading: false),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.secondary,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () => _showIngredientDialog(),
              icon: const Icon(Icons.add),
              label: const Text('Nuevo Insumo'),
            ),
          ),
          const SizedBox(height: 16),
          if (_ingredients.isEmpty)
            _buildEmptyCard(
              'Aún no hay insumos registrados.',
              'Agrega carne, pan, empaques y demás costos de producción.',
            )
          else
            ..._ingredients.map(_buildIngredientCard),
        ],
      ),
    );
  }

  Widget _buildIngredientCard(Map<String, dynamic> ingredient) {
    final unit = ingredient['unit']?.toString() ?? 'unidad';
    final purchasePrice = _asDouble(ingredient['purchase_price']);
    final purchaseQuantity = _asDouble(ingredient['purchase_quantity']);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.secondary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.inventory_2_outlined,
                color: AppColors.secondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ingredient['name']?.toString() ?? 'Insumo',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Compra: ${Formatters.currency(purchasePrice)} por '
                    '${_quantityText(purchaseQuantity)} $unit',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _unitCostText(_unitCost(ingredient), unit),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade700,
                    ),
                  ),
                  if (UnitConverter.familyOf(unit) != 'count') ...[
                    const SizedBox(height: 4),
                    Text(
                      _equivalenceText(unit, _unitCost(ingredient)),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Editar',
              onPressed: () => _showIngredientDialog(ingredient: ingredient),
              icon: const Icon(Icons.edit_outlined, color: AppColors.primary),
            ),
            IconButton(
              tooltip: 'Eliminar',
              onPressed: () => _deleteIngredient(ingredient),
              icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCostingTab() {
    if (_products.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildEmptyCard(
            'No hay productos disponibles.',
            'Registra productos en el menú antes de crear recetas.',
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadData(showLoading: false),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          _buildProductSelectors(),
          const SizedBox(height: 14),
          _buildFinancialCard(),
          const SizedBox(height: 14),
          _buildPriceSimulator(),
          const SizedBox(height: 14),
          _buildRecipeCard(),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _showProfitabilitySummary,
              icon: const Icon(Icons.insights),
              label: const Text('Resumen Global de Rentabilidad'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductSelectors() {
    final variants = _selectedVariants;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            DropdownButtonFormField<int>(
              key: ValueKey('product_$_selectedProductId'),
              initialValue: _selectedProductId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Platillo del menú',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.restaurant_menu),
              ),
              items: _products.map((product) {
                final category = product['category']?.toString() ?? '';
                return DropdownMenuItem<int>(
                  value: _asInt(product['id']),
                  child: Text(
                    category.isEmpty
                        ? product['name']?.toString() ?? 'Producto'
                        : '$category · ${product['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (value) {
                setState(() {
                  _selectedProductId = value;
                  _selectedCustomizationId = null;
                });
              },
            ),
            if (variants.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                key: ValueKey(
                  'variant_${_selectedProductId}_$_selectedCustomizationId',
                ),
                initialValue: _selectedCustomizationId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Variante (opcional - Base por defecto)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.tune),
                ),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text(
                      'Receta base',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ...variants.map(
                    (variant) => DropdownMenuItem<int?>(
                      value: _asInt(variant['id']),
                      child: Text(
                        variant['name']?.toString() ?? 'Variante',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) {
                  setState(() => _selectedCustomizationId = value);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFinancialCard() {
    final productName = _selectedProduct?['name']?.toString() ?? 'Producto';
    final variantName = _selectedVariant?['name']?.toString();
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    variantName == null
                        ? productName
                        : '$productName · $variantName',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _marginColor(
                      _selectedMargin,
                    ).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_selectedMargin.toStringAsFixed(1)}% margen',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: _marginColor(_selectedMargin),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _MetricBox(
                    label: 'Costo de Producción',
                    value: Formatters.currency(_selectedCost),
                    color: AppColors.secondary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricBox(
                    label: 'Precio de Venta Actual',
                    value: Formatters.currency(_selectedPrice),
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _MetricBox(
              label: 'Ganancia Neta por Unidad',
              value: Formatters.currency(_selectedProfit),
              color: _selectedProfit >= 0
                  ? Colors.green.shade700
                  : Colors.red.shade700,
              large: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPriceSimulator() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Simulador de Precio Sugerido',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Margen deseado (%)'),
                const Spacer(),
                Text(
                  '${_desiredMargin.round()}%',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: AppColors.secondary,
                  ),
                ),
              ],
            ),
            Slider(
              value: _desiredMargin,
              min: 20,
              max: 85,
              divisions: 65,
              label: '${_desiredMargin.round()}%',
              activeColor: AppColors.secondary,
              onChanged: (value) => setState(() => _desiredMargin = value),
            ),
            Center(
              child: Text(
                'Precio sugerido: ${Formatters.currency(_suggestedPrice)}',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Colors.green.shade700,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.secondary,
                ),
                onPressed: _selectedProduct == null
                    ? null
                    : _applySuggestedPrice,
                icon: const Icon(Icons.price_change),
                label: const Text('Aplicar este precio al menú'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecipeCard() {
    final recipes = _selectedRecipes;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ingredientes de la Receta',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            const Divider(height: 22),
            if (recipes.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Este platillo aún no tiene ingredientes asignados.',
                  style: TextStyle(color: Colors.black54),
                ),
              )
            else
              ...recipes.map((recipe) {
                final ingredient = _ingredientForRecipe(recipe);
                if (ingredient == null) return const SizedBox.shrink();
                final partial = _recipeCost(recipe);
                final percentage = _selectedCost <= 0
                    ? 0.0
                    : partial / _selectedCost * 100;
                final unit = ingredient['unit']?.toString() ?? 'unidad';
                final quantity = _asDouble(recipe['quantity']);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(ingredient['name']?.toString() ?? 'Insumo'),
                  subtitle: Text(
                    '${_friendlyRecipeQuantity(quantity, unit)} · '
                    '${Formatters.currency(partial)} · '
                    '${percentage.toStringAsFixed(1)}% del costo',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        Formatters.currency(partial),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Quitar de la receta',
                        onPressed: () => _deleteRecipeItem(recipe),
                        icon: Icon(
                          Icons.remove_circle_outline,
                          color: Colors.red.shade700,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _selectedProduct == null
                    ? null
                    : _showAddRecipeIngredient,
                icon: const Icon(Icons.add),
                label: const Text('+ Agregar Ingrediente a la Receta'),
              ),
            ),
            if (_ingredients.isEmpty)
              TextButton(
                onPressed: () => _tabController.animateTo(1),
                child: const Text('Registrar insumos en el catálogo'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyCard(String title, String subtitle) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E5EA)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              size: 42,
              color: Colors.black38,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showIngredientDialog({Map<String, dynamic>? ingredient}) async {
    final editing = ingredient != null;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _IngredientFormDialog(ingredient: ingredient),
    );
    if (saved != true || !mounted) return;

    await _loadData(showLoading: false);
    if (!mounted) return;
    _showMessage(
      editing ? 'Insumo actualizado.' : 'Insumo creado.',
      type: AppMessageType.success,
    );
  }

  Future<void> _deleteIngredient(Map<String, dynamic> ingredient) async {
    final confirmed = await _confirm(
      title: 'Eliminar insumo',
      message:
          '¿Eliminar "${ingredient['name']}"? También podría afectar las recetas donde se utiliza.',
      confirmLabel: 'Eliminar',
    );
    if (confirmed != true) return;

    try {
      await _supabase.from('ingredients').delete().eq('id', ingredient['id']);
      await _loadData(showLoading: false);
      _showMessage('Insumo eliminado.', type: AppMessageType.success);
    } catch (e) {
      _showMessage(
        'No se pudo eliminar el insumo: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _showAddRecipeIngredient() async {
    final productId = _selectedProductId;
    if (productId == null) return;
    final customizationId = _selectedCustomizationId;
    final usedIds = _selectedRecipes
        .map((recipe) => _asInt(recipe['ingredient_id']))
        .toSet();
    final available = _ingredients
        .where((ingredient) => !usedIds.contains(_asInt(ingredient['id'])))
        .toList();
    if (available.isEmpty) {
      _showMessage(
        _ingredients.isEmpty
            ? 'Primero registra insumos en el catálogo.'
            : 'Todos los insumos ya están en esta receta.',
      );
      return;
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _AddRecipeIngredientDialog(
        productId: productId,
        customizationId: customizationId,
        availableIngredients: available,
        unitCostBuilder: _unitCost,
      ),
    );
    if (saved != true || !mounted) return;

    await _loadData(showLoading: false);
    if (!mounted) return;
    _showMessage(
      'Ingrediente agregado a la receta.',
      type: AppMessageType.success,
    );
  }

  Future<void> _deleteRecipeItem(Map<String, dynamic> recipe) async {
    final ingredient = _ingredientForRecipe(recipe);
    final confirmed = await _confirm(
      title: 'Quitar ingrediente',
      message: '¿Quitar "${ingredient?['name'] ?? 'Insumo'}" de esta receta?',
      confirmLabel: 'Quitar',
    );
    if (confirmed != true) return;

    try {
      await _supabase.from('product_recipes').delete().eq('id', recipe['id']);
      await _loadData(showLoading: false);
      _showMessage(
        'Ingrediente quitado de la receta.',
        type: AppMessageType.success,
      );
    } catch (e) {
      _showMessage(
        'No se pudo quitar el ingrediente: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _applySuggestedPrice() async {
    final product = _selectedProduct;
    if (product == null) return;
    final variant = _selectedVariant;
    final price = (_suggestedPrice * 100).round() / 100;
    final confirmed = await _confirm(
      title: 'Aplicar precio sugerido',
      message:
          'Se actualizará el precio de "${product['name']}'
          '${variant == null ? '' : ' · ${variant['name']}'}" a '
          '${Formatters.currency(price)} con un margen objetivo de '
          '${_desiredMargin.round()}%.',
      confirmLabel: 'Aplicar precio',
    );
    if (confirmed != true) return;

    try {
      if (variant == null) {
        await _supabase
            .from('products')
            .update({'price': price})
            .eq('id', product['id']);
      } else {
        await _supabase
            .from('product_customizations')
            .update({'price': price})
            .eq('id', variant['id']);
      }
      await _loadData(showLoading: false);
      _showMessage(
        'Precio actualizado en el menú.',
        type: AppMessageType.success,
      );
    } catch (e) {
      _showMessage(
        'No se pudo actualizar el precio: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.secondary),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  List<_ProfitabilityRow> get _profitabilityRows {
    final rows = <_ProfitabilityRow>[];
    for (final product in _products) {
      final productId = _asInt(product['id']);
      final productName = product['name']?.toString() ?? 'Producto';
      final productRecipes = _recipes.where(
        (recipe) => _asInt(recipe['product_id']) == productId,
      );

      double costFor(int? customizationId) {
        return _costOf(
          productRecipes.where((recipe) {
            final value = recipe['customization_id'];
            return customizationId == null
                ? value == null
                : _asInt(value) == customizationId;
          }),
        );
      }

      bool hasRecipeFor(int? customizationId) {
        return productRecipes.any((recipe) {
          final value = recipe['customization_id'];
          return customizationId == null
              ? value == null
              : _asInt(value) == customizationId;
        });
      }

      if (hasRecipeFor(null)) {
        final cost = costFor(null);
        final price = _asDouble(product['price']);
        rows.add(
          _ProfitabilityRow(
            productName: productName,
            cost: cost,
            price: price,
            margin: price <= 0 ? 0 : (price - cost) / price * 100,
          ),
        );
      }

      for (final variant in _customizations) {
        if (_asInt(variant['product_id']) != productId) continue;
        final variantId = _asInt(variant['id']);
        if (!hasRecipeFor(variantId)) continue;
        final cost = costFor(variantId);
        final price = variant['price'] == null
            ? _asDouble(product['price'])
            : _asDouble(variant['price']);
        rows.add(
          _ProfitabilityRow(
            productName: productName,
            variantName: variant['name']?.toString(),
            cost: cost,
            price: price,
            margin: price <= 0 ? 0 : (price - cost) / price * 100,
          ),
        );
      }
    }
    rows.sort((a, b) => b.margin.compareTo(a.margin));
    return rows;
  }

  void _showProfitabilitySummary() {
    final rows = _profitabilityRows;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (sheetContext) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Resumen Global de Rentabilidad',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: rows.isEmpty
                              ? null
                              : () {
                                  Navigator.pop(sheetContext);
                                  _shareProfitabilityWhatsApp(rows);
                                },
                          icon: const Icon(Icons.chat, color: Colors.green),
                          label: const Text('WhatsApp'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: rows.isEmpty
                              ? null
                              : () {
                                  Navigator.pop(sheetContext);
                                  _exportProfitabilityExcel(rows);
                                },
                          icon: const Icon(
                            Icons.table_view,
                            color: Colors.teal,
                          ),
                          label: const Text('Excel .xlsx'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'Todavía no hay platillos con receta costeada.',
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: _marginColor(
                                  row.margin,
                                ).withValues(alpha: 0.12),
                                child: Icon(
                                  Icons.trending_up,
                                  color: _marginColor(row.margin),
                                ),
                              ),
                              title: Text(row.productName),
                              subtitle: Text(
                                '${row.variantName ?? 'Base'} · '
                                'Costo ${Formatters.currency(row.cost)} · '
                                'Venta ${Formatters.currency(row.price)}',
                              ),
                              trailing: Text(
                                '${row.margin.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: _marginColor(row.margin),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _shareProfitabilityWhatsApp(List<_ProfitabilityRow> rows) async {
    final buffer = StringBuffer()
      ..writeln('*📊 RENTABILIDAD DE RECETAS - K\'OTEMAL*')
      ..writeln();
    for (final row in rows) {
      buffer.writeln(
        '• ${row.displayName}: costo ${Formatters.currency(row.cost)} | '
        'venta ${Formatters.currency(row.price)} | '
        'margen ${row.margin.toStringAsFixed(1)}%',
      );
    }

    try {
      final uri = Uri.parse(
        'https://wa.me/?text=${Uri.encodeComponent(buffer.toString())}',
      );
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception('No se pudo abrir WhatsApp.');
    } catch (e) {
      _showMessage(
        'No se pudo compartir el resumen: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _exportProfitabilityExcel(List<_ProfitabilityRow> rows) async {
    try {
      final excel = Excel.createExcel();
      final defaultSheet = excel.getDefaultSheet() ?? 'Sheet1';
      excel.rename(defaultSheet, 'Rentabilidad');
      final sheet = excel['Rentabilidad'];
      final border = Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('#D5C8BC'),
      );
      final titleStyle = CellStyle(
        backgroundColorHex: ExcelColor.fromHexString('#4B2618'),
        fontColorHex: ExcelColor.white,
        bold: true,
        fontSize: 13,
        horizontalAlign: HorizontalAlign.Center,
      );
      final headerStyle = CellStyle(
        backgroundColorHex: ExcelColor.fromHexString('#C25229'),
        fontColorHex: ExcelColor.white,
        bold: true,
        leftBorder: border,
        rightBorder: border,
        topBorder: border,
        bottomBorder: border,
      );
      final moneyFormat = NumFormat.custom(formatCode: '"Q"#,##0.00');
      final percentFormat = NumFormat.custom(formatCode: '0.0%');

      void write(int row, int column, CellValue value, CellStyle style) {
        sheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row),
          value,
          cellStyle: style,
        );
      }

      const title = 'RENTABILIDAD DE RECETAS - K\'OTEMAL';
      write(0, 0, TextCellValue(title), titleStyle);
      for (var column = 1; column <= 4; column++) {
        write(0, column, TextCellValue(''), titleStyle);
      }
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 0),
      );
      final headers = [
        'Platillo',
        'Variante',
        'Costo Q',
        'Precio Venta Q',
        'Margen',
      ];
      for (var column = 0; column < headers.length; column++) {
        write(2, column, TextCellValue(headers[column]), headerStyle);
        sheet.setColumnWidth(column, [30.0, 22.0, 16.0, 18.0, 14.0][column]);
      }

      for (var index = 0; index < rows.length; index++) {
        final row = rows[index];
        final background = index.isEven ? '#FFFFFF' : '#FAF6F1';
        CellStyle style({NumFormat? format, bool bold = false}) => CellStyle(
          backgroundColorHex: ExcelColor.fromHexString(background),
          fontColorHex: ExcelColor.fromHexString('#4B2618'),
          bold: bold,
          leftBorder: border,
          rightBorder: border,
          topBorder: border,
          bottomBorder: border,
          numberFormat: format ?? NumFormat.standard_0,
        );
        final excelRow = index + 3;
        write(excelRow, 0, TextCellValue(row.productName), style());
        write(excelRow, 1, TextCellValue(row.variantName ?? 'Base'), style());
        write(
          excelRow,
          2,
          DoubleCellValue(row.cost),
          style(format: moneyFormat),
        );
        write(
          excelRow,
          3,
          DoubleCellValue(row.price),
          style(format: moneyFormat),
        );
        write(
          excelRow,
          4,
          DoubleCellValue(row.margin / 100),
          style(format: percentFormat, bold: true),
        );
      }

      final encoded = excel.encode();
      if (encoded == null) throw Exception('No se pudo codificar el Excel.');
      final now = DateTime.now();
      final date =
          '${now.year}${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}';
      final file = await createShareExcelFile(
        bytes: Uint8List.fromList(encoded),
        fileName: 'rentabilidad_recetas_kotemal_$date.xlsx',
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [file],
          fileNameOverrides: [file.name],
          subject: 'Rentabilidad de recetas K\'OTEMAL',
          title: 'Rentabilidad de recetas',
          text: 'Resumen de rentabilidad de recetas K\'OTEMAL.',
        ),
      );
    } catch (e) {
      _showMessage(
        'No se pudo exportar el resumen: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  void _showMessage(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }
}

class _AddRecipeIngredientDialog extends StatefulWidget {
  const _AddRecipeIngredientDialog({
    required this.productId,
    required this.customizationId,
    required this.availableIngredients,
    required this.unitCostBuilder,
  });

  final int productId;
  final int? customizationId;
  final List<Map<String, dynamic>> availableIngredients;
  final double Function(Map<String, dynamic>) unitCostBuilder;

  @override
  State<_AddRecipeIngredientDialog> createState() =>
      _AddRecipeIngredientDialogState();
}

class _AddRecipeIngredientDialogState
    extends State<_AddRecipeIngredientDialog> {
  final _formKey = GlobalKey<FormState>();
  final _supabase = Supabase.instance.client;
  late final TextEditingController _quantityController;
  late int _selectedIngredientId;
  late String _selectedRecipeUnit;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController();
    final firstIngredient = widget.availableIngredients.first;
    _selectedIngredientId = _asInt(firstIngredient['id']);
    _selectedRecipeUnit = _defaultRecipeUnit(
      firstIngredient['unit']?.toString() ?? 'unidad',
    );
  }

  @override
  void dispose() {
    _quantityController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _selectedIngredient {
    for (final ingredient in widget.availableIngredients) {
      if (_asInt(ingredient['id']) == _selectedIngredientId) {
        return ingredient;
      }
    }
    return null;
  }

  double get _quantity =>
      double.tryParse(_quantityController.text.replaceAll(',', '.')) ?? 0;

  String get _ingredientUnit =>
      _selectedIngredient?['unit']?.toString() ?? 'unidad';

  double get _convertedQty {
    if (_selectedIngredient == null) return 0;
    return UnitConverter.convert(
      _quantity,
      from: _selectedRecipeUnit,
      to: _ingredientUnit,
    );
  }

  Future<void> _save() async {
    if (_formKey.currentState?.validate() != true) return;
    setState(() => _saving = true);

    try {
      await _supabase.from('product_recipes').insert({
        'product_id': widget.productId,
        'customization_id': widget.customizationId,
        'ingredient_id': _selectedIngredientId,
        'quantity': _convertedQty,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppNotifications.show(
        context,
        'No se pudo agregar el ingrediente: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedIngredient;
    final ingredientUnit = _ingredientUnit;
    final compatibleUnits = UnitConverter.compatibleUnits(ingredientUnit);
    final preview = selected == null
        ? 0.0
        : _convertedQty * widget.unitCostBuilder(selected);
    return AlertDialog(
      title: const Text('Agregar Ingrediente a la Receta'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<int>(
              initialValue: _selectedIngredientId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Insumo',
                border: OutlineInputBorder(),
              ),
              items: widget.availableIngredients
                  .map(
                    (ingredient) => DropdownMenuItem<int>(
                      value: _asInt(ingredient['id']),
                      child: Text(
                        ingredient['name']?.toString() ?? 'Insumo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  _selectedIngredientId = value;
                  _selectedRecipeUnit = _defaultRecipeUnit(_ingredientUnit);
                });
              },
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: _quantityController,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Cantidad exacta',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final parsed = double.tryParse(
                        (value ?? '').replaceAll(',', '.'),
                      );
                      return parsed == null || parsed <= 0
                          ? 'Debe ser mayor que cero'
                          : null;
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('recipe-unit-$_selectedIngredientId'),
                    initialValue: _selectedRecipeUnit,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Unidad',
                      border: OutlineInputBorder(),
                    ),
                    items: compatibleUnits
                        .map(
                          (unit) => DropdownMenuItem<String>(
                            value: unit,
                            child: Text(
                              UnitConverter.label(unit),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _selectedRecipeUnit = value);
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Equivale a ${_preciseQuantityText(_convertedQty)} $ingredientUnit'
              '  •  Suma al costo: ${Formatters.currency(preview)}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.green.shade700,
              ),
            ),
          ],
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
              : const Text('Agregar'),
        ),
      ],
    );
  }
}

class _IngredientFormDialog extends StatefulWidget {
  const _IngredientFormDialog({this.ingredient});

  final Map<String, dynamic>? ingredient;

  @override
  State<_IngredientFormDialog> createState() => _IngredientFormDialogState();
}

class _IngredientFormDialogState extends State<_IngredientFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _supabase = Supabase.instance.client;
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _quantityController;
  late String _unit;
  bool _saving = false;

  bool get _editing => widget.ingredient != null;

  @override
  void initState() {
    super.initState();
    final ingredient = widget.ingredient;
    _nameController = TextEditingController(
      text: ingredient?['name']?.toString() ?? '',
    );
    _priceController = TextEditingController(
      text: ingredient == null
          ? ''
          : _asDouble(ingredient['purchase_price']).toStringAsFixed(2),
    );
    _quantityController = TextEditingController(
      text: ingredient == null
          ? ''
          : _quantityText(_asDouble(ingredient['purchase_quantity'])),
    );
    _unit = ingredient?['unit']?.toString() ?? 'g';
    if (!_units.contains(_unit)) _unit = 'unidad';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _quantityController.dispose();
    super.dispose();
  }

  double get _price =>
      double.tryParse(_priceController.text.replaceAll(',', '.')) ?? 0;

  double get _quantity =>
      double.tryParse(_quantityController.text.replaceAll(',', '.')) ?? 0;

  Future<void> _save() async {
    if (_formKey.currentState?.validate() != true) return;
    setState(() => _saving = true);

    final data = <String, dynamic>{
      'name': _nameController.text.trim(),
      'unit': _unit,
      'purchase_price': _price,
      'purchase_quantity': _quantity,
      'updated_at': DateTime.now().toIso8601String(),
    };

    try {
      if (_editing) {
        await _supabase
            .from('ingredients')
            .update(data)
            .eq('id', widget.ingredient!['id']);
      } else {
        await _supabase.from('ingredients').insert(data);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppNotifications.show(
        context,
        'No se pudo guardar el insumo: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _quantity > 0 ? _price / _quantity : 0.0;
    return AlertDialog(
      title: Text(_editing ? 'Editar Insumo' : 'Nuevo Insumo'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Nombre del insumo',
                  hintText: 'Carne de res, Pan brioche, Empaque',
                  border: OutlineInputBorder(),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Escribe el nombre del insumo'
                    : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _unit,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Unidad de medida',
                  border: OutlineInputBorder(),
                ),
                items: _units
                    .map(
                      (item) => DropdownMenuItem<String>(
                        value: item,
                        child: Text(
                          UnitConverter.label(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _unit = value);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _priceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Precio de compra (Q)',
                  hintText: '28.00',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
                validator: (value) {
                  final parsed = double.tryParse(
                    (value ?? '').replaceAll(',', '.'),
                  );
                  return parsed == null || parsed < 0
                      ? 'Ingresa un precio válido'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _quantityController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Cantidad que trae la compra',
                  hintText: '454 para gramos o 1 por unidad',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
                validator: (value) {
                  final parsed = double.tryParse(
                    (value ?? '').replaceAll(',', '.'),
                  );
                  return parsed == null || parsed <= 0
                      ? 'Debe ser mayor que cero'
                      : null;
                },
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    Text(
                      'Costo unitario: ${_unitCostText(preview, _unit)}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade800,
                      ),
                    ),
                    if (UnitConverter.familyOf(_unit) != 'count') ...[
                      const SizedBox(height: 7),
                      Text(
                        _equivalenceText(_unit, preview, detailed: true),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.green.shade800,
                        ),
                      ),
                    ],
                  ],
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
              : Text(_editing ? 'Guardar cambios' : 'Guardar'),
        ),
      ],
    );
  }
}

class _MetricBox extends StatelessWidget {
  const _MetricBox({
    required this.label,
    required this.value,
    required this.color,
    this.large = false,
  });

  final String label;
  final String value;
  final Color color;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(large ? 14 : 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: color)),
          const SizedBox(height: 5),
          Text(
            value,
            style: TextStyle(
              fontSize: large ? 23 : 17,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfitabilityRow {
  const _ProfitabilityRow({
    required this.productName,
    required this.cost,
    required this.price,
    required this.margin,
    this.variantName,
  });

  final String productName;
  final String? variantName;
  final double cost;
  final double price;
  final double margin;

  String get displayName => variantName == null
      ? '$productName (Base)'
      : '$productName · $variantName';
}
