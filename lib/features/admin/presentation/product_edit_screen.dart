import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../menu/domain/product.dart';
import '../../menu/presentation/widgets/product_image_viewer.dart';
import '../../../core/utils/app_notifications.dart';
import '../../../core/utils/image_focus_helper.dart';
import '../../../core/widgets/image_focus_dialog.dart';

class ProductEditScreen extends StatefulWidget {
  final Product? product; // Si es null, estamos CREANDO un producto nuevo

  const ProductEditScreen({super.key, this.product});

  @override
  State<ProductEditScreen> createState() => _ProductEditScreenState();
}

class _ProductEditScreenState extends State<ProductEditScreen> {
  final _supabase = Supabase.instance.client;

  late TextEditingController _nameController;
  late TextEditingController _descController;
  late TextEditingController _priceController;

  final _extraNameController = TextEditingController();
  final _extraPriceController = TextEditingController();
  final _removableController = TextEditingController();
  final _variantNameController = TextEditingController();
  final _variantPriceController = TextEditingController();

  String _category = 'Comidas';
  bool _isAvailable = true;
  String? _imageUrl;
  bool _isUploading = false;
  bool _isSaving = false;

  List<Map<String, dynamic>> _customizations = [];
  int? _createdProductId;
  int? _uploadingVariantId;
  int? _selectedRemovableVariantId;
  int? _selectedExtraVariantId;

  bool get isEditing => widget.product != null || _createdProductId != null;
  int? get currentProductId => widget.product?.id ?? _createdProductId;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.product?.name ?? '');
    _descController = TextEditingController(
      text: widget.product?.description ?? '',
    );
    _priceController = TextEditingController(
      text: widget.product != null
          ? widget.product!.price.toStringAsFixed(2)
          : '',
    );
    _category = widget.product?.category ?? 'Comidas';
    _isAvailable = widget.product?.isAvailable ?? true;
    _imageUrl = widget.product?.imageUrl;

    if (widget.product != null) {
      _loadCustomizations();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    _priceController.dispose();
    _extraNameController.dispose();
    _extraPriceController.dispose();
    _removableController.dispose();
    _variantNameController.dispose();
    _variantPriceController.dispose();
    super.dispose();
  }

  Future<void> _loadCustomizations() async {
    if (currentProductId == null) return;
    try {
      final res = await _supabase
          .from('product_customizations')
          .select(
            'id, product_id, name, type, price, is_available, image_url, variant_id',
          )
          .eq('product_id', currentProductId!);
      if (mounted) {
        final customizations = List<Map<String, dynamic>>.from(res);
        final variants = customizations
            .where((c) => c['type'] == 'variant')
            .toList();
        setState(() {
          _customizations = customizations;
          if (!variants.any((v) => v['id'] == _selectedRemovableVariantId)) {
            _selectedRemovableVariantId = null;
          }
          if (!variants.any((v) => v['id'] == _selectedExtraVariantId)) {
            _selectedExtraVariantId = null;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _pickAndUploadImage() async {
    final picker = ImagePicker();
    // Sin `imageQuality`: se sube el archivo original tal cual lo entrega el
    // dispositivo, sin recortes ni recompresión.
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    if (!mounted) return;

    // 1. Subimos el archivo ORIGINAL completo, sin recortes ni reprocesos.
    setState(() => _isUploading = true);
    String? publicUrl;
    try {
      final file = File(picked.path);
      final extension = picked.path.split('.').last.toLowerCase();
      final safeExtension =
          const {'jpg', 'jpeg', 'png', 'webp'}.contains(extension)
          ? extension
          : 'jpg';
      final fileName =
          '${DateTime.now().millisecondsSinceEpoch}.$safeExtension';

      await _supabase.storage.from('menu-images').upload(fileName, file);
      publicUrl = _supabase.storage.from('menu-images').getPublicUrl(fileName);
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'Error al subir la imagen: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }

    if (publicUrl == null || !mounted) return;

    // 2. Vinculamos la URL base y luego dejamos elegir el punto de enfoque.
    await _saveImageUrl(publicUrl);
    if (!mounted) return;
    await _adjustImageFocus(publicUrl);

    if (mounted) {
      AppNotifications.show(
        context,
        'Foto lista y vinculada ✓',
        type: AppMessageType.success,
      );
    }
  }

  /// Guarda la URL de la foto en el producto (si ya existe) y en el estado.
  Future<void> _saveImageUrl(String url) async {
    setState(() => _imageUrl = url);

    if (isEditing && currentProductId != null) {
      try {
        await _supabase
            .from('products')
            .update({'image_url': url})
            .eq('id', currentProductId!);
      } catch (e) {
        if (mounted) {
          AppNotifications.show(
            context,
            'No se pudo guardar la foto en el producto: ${AppNotifications.translateToSpanish(e)}',
            type: AppMessageType.error,
          );
        }
      }
    }
  }

  /// Abre el modal de punto de enfoque y guarda `#focus=x,y` en la URL.
  Future<void> _adjustImageFocus(String imageUrl) async {
    final baseUrl = stripImageFocus(imageUrl);

    final alignment = await showDialog<Alignment>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ImageFocusDialog(
        imageUrl: baseUrl,
        title: _nameController.text.trim().isEmpty
            ? 'Foto del producto'
            : _nameController.text.trim(),
        initialAlignment: parseImageFocus(_imageUrl ?? baseUrl),
      ),
    );

    if (alignment == null || !mounted) return;

    await _saveImageUrl(applyImageFocus(baseUrl, alignment));
    if (mounted) {
      AppNotifications.show(
        context,
        'Enfoque de la foto guardado ✓',
        type: AppMessageType.success,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Fotos individuales por variante / opción de precio
  // ---------------------------------------------------------------------------

  String _safeImageExtension(String path) {
    final extension = path.split('.').last.toLowerCase();
    return const {'jpg', 'jpeg', 'png', 'webp'}.contains(extension)
        ? extension
        : 'jpg';
  }

  /// Sube una foto para una variante y la guarda en
  /// `product_customizations.image_url`, luego permite ajustar el enfoque.
  Future<void> _pickAndUploadVariantImage(Map<String, dynamic> variant) async {
    final variantId = variant['id'] as int?;
    if (variantId == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;

    setState(() => _uploadingVariantId = variantId);
    String? publicUrl;
    try {
      final file = File(picked.path);
      final fileName =
          'variant_${currentProductId ?? 'x'}_${variantId}_'
          '${DateTime.now().millisecondsSinceEpoch}.'
          '${_safeImageExtension(picked.path)}';

      await _supabase.storage.from('menu-images').upload(fileName, file);
      publicUrl = _supabase.storage.from('menu-images').getPublicUrl(fileName);
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'Error al subir la foto de la opción: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingVariantId = null);
    }

    if (publicUrl == null || !mounted) return;

    await _saveVariantImageUrl(variantId, publicUrl);
    if (!mounted) return;
    await _adjustVariantImageFocusUrl(
      variantId,
      publicUrl,
      variant['name'] as String? ?? '',
    );

    if (mounted) {
      AppNotifications.show(
        context,
        'Foto de la opción lista ✓',
        type: AppMessageType.success,
      );
    }
  }

  /// Guarda la URL de la foto en la fila de `product_customizations`.
  Future<void> _saveVariantImageUrl(int variantId, String url) async {
    try {
      await _supabase
          .from('product_customizations')
          .update({'image_url': url})
          .eq('id', variantId);
      await _loadCustomizations();
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'No se pudo guardar la foto de la opción: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    }
  }

  /// Ajusta el enfoque de la foto de una variante existente.
  Future<void> _adjustVariantImageFocus(Map<String, dynamic> variant) async {
    final variantId = variant['id'] as int?;
    final imageUrl = variant['image_url'] as String?;
    if (variantId == null || imageUrl == null || imageUrl.isEmpty) return;

    await _adjustVariantImageFocusUrl(
      variantId,
      imageUrl,
      variant['name'] as String? ?? '',
    );
  }

  Future<void> _adjustVariantImageFocusUrl(
    int variantId,
    String imageUrl,
    String variantName,
  ) async {
    final baseUrl = stripImageFocus(imageUrl);

    final alignment = await showDialog<Alignment>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ImageFocusDialog(
        imageUrl: baseUrl,
        title: variantName.trim().isEmpty
            ? 'Foto de la opción'
            : variantName.trim(),
        initialAlignment: parseImageFocus(imageUrl),
      ),
    );

    if (alignment == null || !mounted) return;

    await _saveVariantImageUrl(variantId, applyImageFocus(baseUrl, alignment));
  }

  // Guardar o Actualizar Datos Principales
  Future<void> _saveProductData() async {
    final name = _nameController.text.trim();
    final price = double.tryParse(_priceController.text.trim());

    if (name.isEmpty || price == null) {
      AppNotifications.show(
        context,
        'Ingresa un nombre y precio válidos.',
        type: AppMessageType.warning,
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      if (isEditing && currentProductId != null) {
        // Actualizar producto existente
        await _supabase
            .from('products')
            .update({
              'name': name,
              'description': _descController.text.trim(),
              'price': price,
              'category': _category,
              'is_available': _isAvailable,
              if (_imageUrl != null) 'image_url': _imageUrl,
            })
            .eq('id', currentProductId!);

        if (mounted) {
          AppNotifications.show(
            context,
            'Producto actualizado exitosamente.',
            type: AppMessageType.success,
          );
          Navigator.pop(context, true);
        }
      } else {
        // Insertar producto nuevo
        final res = await _supabase
            .from('products')
            .insert({
              'name': name,
              'description': _descController.text.trim(),
              'price': price,
              'category': _category,
              'is_available': _isAvailable,
              'image_url': _imageUrl,
            })
            .select('id')
            .single();

        final newId = res['id'] as int;
        setState(() {
          _createdProductId = newId;
        });

        if (mounted) {
          AppNotifications.show(
            context,
            '¡Producto creado! Ahora puedes agregarle ingredientes y extras.',
            type: AppMessageType.success,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'No se pudo guardar el producto: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // Eliminar Producto Definitivamente
  Future<void> _deleteProduct() async {
    if (currentProductId == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar producto?'),
        content: Text(
          '¿Seguro que deseas eliminar permanentemente "${_nameController.text}"? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Eliminar',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isSaving = true);
    try {
      await _supabase.from('products').delete().eq('id', currentProductId!);
      if (mounted) {
        AppNotifications.show(
          context,
          'Producto eliminado del menú.',
          type: AppMessageType.success,
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'Error al eliminar el producto: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _addCustomization({
    required String name,
    required String type,
    double price = 0.0,
    int? variantId,
  }) async {
    if (currentProductId == null || name.trim().isEmpty) return;
    await _supabase.from('product_customizations').insert({
      'product_id': currentProductId,
      'name': name.trim(),
      'type': type,
      'price': price,
      'variant_id': variantId,
    });
    _loadCustomizations();
  }

  Future<void> _deleteCustomization(int id) async {
    await _supabase.from('product_customizations').delete().eq('id', id);
    _loadCustomizations();
  }

  /// Edita nombre y precio de una variante existente sin tocar su foto.
  Future<void> _editVariantDialog(Map<String, dynamic> variant) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _VariantEditDialog(variant: variant),
    );

    if (result == null || !mounted) return;

    try {
      await _supabase
          .from('product_customizations')
          .update({'name': result['name'], 'price': result['price']})
          .eq('id', variant['id']);

      await _loadCustomizations();

      if (mounted) {
        AppNotifications.show(
          context,
          'Variante actualizada ✓',
          type: AppMessageType.success,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotifications.show(
          context,
          'No se pudo actualizar la variante: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      }
    }
  }

  /// Miniatura 44x44 de la foto de la variante (o ícono de cámara si no tiene).
  Widget _buildVariantThumbnail(Map<String, dynamic> variant) {
    final imageUrl = variant['image_url'] as String?;
    final hasImage = imageUrl != null && imageUrl.isNotEmpty;
    final name = variant['name'] as String? ?? 'Opción';

    return GestureDetector(
      onTap: hasImage
          ? () =>
                showProductImageViewer(context, imageUrl: imageUrl, title: name)
          : () => _pickAndUploadVariantImage(variant),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: hasImage
            ? Image.network(
                stripImageFocus(imageUrl),
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                alignment: parseImageFocus(imageUrl),
                errorBuilder: (_, _, _) => _variantThumbnailPlaceholder(),
              )
            : _variantThumbnailPlaceholder(),
      ),
    );
  }

  Widget _variantThumbnailPlaceholder() {
    return Container(
      width: 44,
      height: 44,
      color: Colors.grey.shade200,
      child: const Icon(
        Icons.add_a_photo_outlined,
        size: 20,
        color: Colors.grey,
      ),
    );
  }

  Widget _buildVariantScopeDropdown({
    required List<Map<String, dynamic>> variants,
    required int? selectedVariantId,
    required ValueChanged<int?> onChanged,
  }) {
    final validSelectedId = variants.any((v) => v['id'] == selectedVariantId)
        ? selectedVariantId
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DropdownButtonFormField<int>(
        initialValue: validSelectedId ?? 0,
        isExpanded: true,
        style: const TextStyle(fontSize: 13, color: Colors.black87),
        decoration: const InputDecoration(
          labelText: 'Aplica a:',
          border: OutlineInputBorder(),
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        items: [
          const DropdownMenuItem(
            value: 0,
            child: Text(
              'Todas las opciones (General)',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...variants.map(
            (variant) => DropdownMenuItem<int>(
              value: variant['id'] as int,
              child: Text(
                'Solo: ${variant['name']}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
        onChanged: (value) => onChanged(value == 0 ? null : value),
      ),
    );
  }

  String _customizationDisplayName(
    Map<String, dynamic> customization,
    List<Map<String, dynamic>> variants,
  ) {
    final name = customization['name']?.toString() ?? '';
    final variantId = customization['variant_id'];
    if (variantId == null) return name;

    for (final variant in variants) {
      if (variant['id'] == variantId) {
        return '$name (Solo ${variant['name']})';
      }
    }
    return '$name (Solo variante)';
  }

  @override
  Widget build(BuildContext context) {
    final removables = _customizations
        .where((c) => c['type'] == 'removable')
        .toList();
    final extras = _customizations.where((c) => c['type'] == 'extra').toList();
    final variants = _customizations
        .where((c) => c['type'] == 'variant')
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Editar Producto' : 'Nuevo Producto'),
        backgroundColor: Colors.deepOrange,
        foregroundColor: Colors.white,
        actions: [
          if (isEditing)
            IconButton(
              icon: const Icon(Icons.delete_forever),
              tooltip: 'Eliminar producto',
              onPressed: _isSaving ? null : _deleteProduct,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Selector de Foto
            Center(
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _imageUrl != null && _imageUrl!.isNotEmpty
                        ? GestureDetector(
                            onTap: () => showProductImageViewer(
                              context,
                              imageUrl: _imageUrl!,
                              title: _nameController.text.trim().isEmpty
                                  ? 'Foto del producto'
                                  : _nameController.text.trim(),
                            ),
                            child: Stack(
                              children: [
                                Image.network(
                                  stripImageFocus(_imageUrl!),
                                  width: double.infinity,
                                  height: 170,
                                  fit: BoxFit.cover,
                                  alignment: parseImageFocus(_imageUrl),
                                ),
                                Positioned(
                                  bottom: 6,
                                  left: 8,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: Colors.black45,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Icon(
                                      Icons.zoom_in,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Container(
                            width: double.infinity,
                            height: 170,
                            color: Colors.grey.shade200,
                            child: const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.add_a_photo,
                                  size: 40,
                                  color: Colors.grey,
                                ),
                                SizedBox(height: 6),
                                Text(
                                  'Toca para agregar foto',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                  ),
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_imageUrl != null && _imageUrl!.isNotEmpty) ...[
                          FloatingActionButton.extended(
                            heroTag: 'btn_focus_image',
                            backgroundColor: Colors.black54,
                            foregroundColor: Colors.white,
                            onPressed: _isUploading
                                ? null
                                : () => _adjustImageFocus(_imageUrl!),
                            icon: const Icon(
                              Icons.center_focus_strong,
                              size: 18,
                            ),
                            label: const Text(
                              'Ajustar enfoque',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        FloatingActionButton.small(
                          heroTag: 'btn_pick_image',
                          backgroundColor: Colors.deepOrange,
                          foregroundColor: Colors.white,
                          tooltip: 'Cambiar foto',
                          onPressed: _isUploading ? null : _pickAndUploadImage,
                          child: _isUploading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.camera_alt),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 2. Interruptor de Disponibilidad (Agotado / Disponible)
            Card(
              color: _isAvailable ? Colors.green.shade50 : Colors.red.shade50,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              child: SwitchListTile(
                title: Text(
                  _isAvailable
                      ? 'PRODUCTO DISPONIBLE'
                      : 'PRODUCTO AGOTADO / DESACTIVADO',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: _isAvailable
                        ? Colors.green.shade800
                        : Colors.red.shade800,
                  ),
                ),
                subtitle: Text(
                  _isAvailable
                      ? 'Los clientes pueden pedirlo en el menú'
                      : 'Oculto o bloqueado para los clientes',
                  style: const TextStyle(fontSize: 12),
                ),
                value: _isAvailable,
                activeThumbColor: Colors.green,
                onChanged: (val) => setState(() => _isAvailable = val),
              ),
            ),
            const SizedBox(height: 14),

            // 3. Campos Principales
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nombre del Platillo / Bebida *',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _priceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Precio (Q) *',
                      prefixText: 'Q ',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Categoría',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'Comidas',
                        child: Text('Comidas'),
                      ),
                      DropdownMenuItem(
                        value: 'Bebidas',
                        child: Text('Bebidas'),
                      ),
                      DropdownMenuItem(
                        value: 'Postres',
                        child: Text('Postres'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _category = val);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            TextField(
              controller: _descController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Descripción / Ingredientes base',
                hintText: 'Ej. Carne marinada, frijoles y queso derretido',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),

            // Botón de guardar datos principales
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepOrange,
                  foregroundColor: Colors.white,
                ),
                onPressed: _isSaving ? null : _saveProductData,
                icon: const Icon(Icons.save),
                label: Text(
                  _isSaving
                      ? 'Guardando...'
                      : (isEditing ? 'Guardar Cambios' : 'Crear Producto'),
                ),
              ),
            ),

            // 4. Sección de Ingredientes y Extras (Solo visible si ya tiene ID creado)
            if (isEditing) ...[
              const Divider(height: 36),
              const Text(
                '0. Variantes / Opciones de Precio (Ej. De Embutidos Q25, De Carne Q35):',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _variantNameController,
                      decoration: const InputDecoration(
                        hintText: 'Ej. De Carne',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _variantPriceController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(hintText: 'Precio Q'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.add_circle,
                      color: Colors.blue,
                      size: 28,
                    ),
                    onPressed: () {
                      final price =
                          double.tryParse(_variantPriceController.text) ?? 0.0;
                      _addCustomization(
                        name: _variantNameController.text,
                        type: 'variant',
                        price: price,
                      );
                      _variantNameController.clear();
                      _variantPriceController.clear();
                    },
                  ),
                ],
              ),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: variants.length,
                itemBuilder: (ctx, i) {
                  final v = variants[i];
                  final variantId = v['id'] as int;
                  final imageUrl = v['image_url'] as String?;
                  final hasImage = imageUrl != null && imageUrl.isNotEmpty;
                  final isUploading = _uploadingVariantId == variantId;

                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _buildVariantThumbnail(v),
                    title: GestureDetector(
                      onTap: () => _editVariantDialog(v),
                      child: Text(v['name'] as String? ?? ''),
                    ),
                    subtitle: GestureDetector(
                      onTap: () => _editVariantDialog(v),
                      child: Text(
                        'Q${(v['price'] as num).toStringAsFixed(2)}'
                        '${hasImage ? ' · Con foto' : ' · Sin foto'}',
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: const Icon(
                            Icons.edit,
                            size: 20,
                            color: Colors.blueGrey,
                          ),
                          tooltip: 'Editar nombre o precio',
                          onPressed: () => _editVariantDialog(v),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: isUploading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  Icons.camera_alt,
                                  size: 20,
                                  color: hasImage
                                      ? Colors.blueGrey
                                      : Colors.deepOrange,
                                ),
                          tooltip: hasImage
                              ? 'Cambiar foto de la opción'
                              : 'Agregar foto de la opción',
                          onPressed: _uploadingVariantId != null
                              ? null
                              : () => _pickAndUploadVariantImage(v),
                        ),
                        if (hasImage)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            icon: const Icon(
                              Icons.center_focus_strong,
                              size: 20,
                              color: Colors.blueGrey,
                            ),
                            tooltip: 'Ajustar enfoque de la opción',
                            onPressed: _uploadingVariantId != null
                                ? null
                                : () => _adjustVariantImageFocus(v),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: const Icon(
                            Icons.delete,
                            size: 20,
                            color: Colors.red,
                          ),
                          tooltip: 'Eliminar opción',
                          onPressed: () => _deleteCustomization(variantId),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),

              const Text(
                '1. Ingredientes que el cliente puede QUITAR:',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _removableController,
                      decoration: const InputDecoration(
                        hintText: 'Ej. Cebolla, Tomate',
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.add_circle,
                      color: Colors.green,
                      size: 28,
                    ),
                    onPressed: () {
                      _addCustomization(
                        name: _removableController.text,
                        type: 'removable',
                        variantId: _selectedRemovableVariantId,
                      );
                      _removableController.clear();
                    },
                  ),
                ],
              ),
              if (variants.isNotEmpty)
                _buildVariantScopeDropdown(
                  variants: variants,
                  selectedVariantId: _selectedRemovableVariantId,
                  onChanged: (variantId) =>
                      setState(() => _selectedRemovableVariantId = variantId),
                ),
              Wrap(
                spacing: 8,
                children: removables
                    .map(
                      (r) => Chip(
                        label: Text(
                          _customizationDisplayName(r, variants),
                          style: const TextStyle(fontSize: 12),
                        ),
                        onDeleted: () => _deleteCustomization(r['id']),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 20),

              const Text(
                '2. Extras con COSTO ADICIONAL:',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _extraNameController,
                      decoration: const InputDecoration(
                        hintText: 'Ej. Queso extra',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _extraPriceController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: 'Precio Q'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.add_circle,
                      color: Colors.deepOrange,
                      size: 28,
                    ),
                    onPressed: () {
                      final price =
                          double.tryParse(_extraPriceController.text) ?? 0.0;
                      _addCustomization(
                        name: _extraNameController.text,
                        type: 'extra',
                        price: price,
                        variantId: _selectedExtraVariantId,
                      );
                      _extraNameController.clear();
                      _extraPriceController.clear();
                    },
                  ),
                ],
              ),
              if (variants.isNotEmpty)
                _buildVariantScopeDropdown(
                  variants: variants,
                  selectedVariantId: _selectedExtraVariantId,
                  onChanged: (variantId) =>
                      setState(() => _selectedExtraVariantId = variantId),
                ),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: extras.length,
                itemBuilder: (ctx, i) {
                  final ex = extras[i];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(_customizationDisplayName(ex, variants)),
                    subtitle: Text(
                      '+Q${(ex['price'] as num).toStringAsFixed(2)}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => _deleteCustomization(ex['id']),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Diálogo para editar el nombre y el precio de una variante existente.
///
/// Mantiene sus propios controladores temporales para poder liberarlos en
/// [dispose] sin tocar la foto ni el resto de datos de la variante.
class _VariantEditDialog extends StatefulWidget {
  final Map<String, dynamic> variant;

  const _VariantEditDialog({required this.variant});

  @override
  State<_VariantEditDialog> createState() => _VariantEditDialogState();
}

class _VariantEditDialogState extends State<_VariantEditDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.variant['name']?.toString() ?? '',
    );
    _priceController = TextEditingController(
      text: (widget.variant['price'] as num?)?.toStringAsFixed(2) ?? '0.00',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  void _submit() {
    final newName = _nameController.text.trim();
    final newPrice = double.tryParse(_priceController.text.trim());

    if (newName.isEmpty) {
      setState(() => _errorText = 'Ingresa un nombre válido.');
      return;
    }
    if (newPrice == null || newPrice < 0) {
      setState(() => _errorText = 'Ingresa un precio válido (Q 0.00 o mayor).');
      return;
    }

    Navigator.pop(context, {'name': newName, 'price': newPrice});
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Editar Variante'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameController,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Nombre',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _priceController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Precio',
              prefixText: 'Q ',
              border: OutlineInputBorder(),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorText!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(onPressed: _submit, child: const Text('Guardar')),
      ],
    );
  }
}
