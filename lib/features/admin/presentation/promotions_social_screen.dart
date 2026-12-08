import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/app_notifications.dart';

const _backgroundColor = Color(0xFFF3ECE4);
const _textColor = Color(0xFF4B2618);
const _accentColor = Color(0xFFC25229);
const _cardColor = Color(0xFFFAF6F1);

const _imageContentTypes = <String, String>{
  'gif': 'image/gif',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
};

bool _isValidHttpUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Administración de banners promocionales y enlaces de redes sociales.
class PromotionsSocialScreen extends StatefulWidget {
  const PromotionsSocialScreen({super.key});

  @override
  State<PromotionsSocialScreen> createState() => _PromotionsSocialScreenState();
}

class _PromotionsSocialScreenState extends State<PromotionsSocialScreen> {
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: _backgroundColor,
        appBar: AppBar(
          title: const Text('Promociones y Redes Sociales'),
          centerTitle: true,
          backgroundColor: const Color(0xFFE9E1D9),
          foregroundColor: _textColor,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          bottom: const TabBar(
            labelColor: _accentColor,
            unselectedLabelColor: _textColor,
            indicatorColor: _accentColor,
            tabs: [
              Tab(text: 'Promociones / GIFs'),
              Tab(text: 'Redes Sociales'),
              Tab(text: 'Mensajes'),
            ],
          ),
        ),
        body: const SafeArea(
          child: TabBarView(
            children: [
              _PromotionsTab(),
              _SocialLinksTab(),
              _AnnouncementsTab(),
            ],
          ),
        ),
      ),
    );
  }
}

class _PromotionsTab extends StatefulWidget {
  const _PromotionsTab();

  @override
  State<_PromotionsTab> createState() => _PromotionsTabState();
}

class _PromotionsTabState extends State<_PromotionsTab> {
  final _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _banners = [];
  List<Map<String, dynamic>> _products = [];
  bool _isLoading = true;
  bool _isMutating = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  void _showMessage(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final bannersResponse = await _supabase
          .from('promo_banners')
          .select(
            'id, title, subtitle, image_url, product_id, is_active, sort_order',
          )
          .order('sort_order')
          .order('id');
      final productsResponse = await _supabase
          .from('products')
          .select('id, name')
          .order('name');

      if (mounted) {
        setState(() {
          _banners = List<Map<String, dynamic>>.from(bannersResponse);
          _products = List<Map<String, dynamic>>.from(productsResponse);
        });
      }
    } catch (error) {
      _showMessage(
        'No se pudieron cargar las promociones: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _createBanner() async {
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _PromotionFormDialog(products: _products),
    );
    if (data == null || !mounted) return;

    setState(() => _isMutating = true);
    try {
      await _supabase.from('promo_banners').insert(data);
      if (!mounted) return;
      _showMessage(
        'Promoción creada correctamente.',
        type: AppMessageType.success,
      );
      await _loadData();
    } catch (error) {
      _showMessage(
        'No se pudo crear la promoción: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _setBannerActive(
    Map<String, dynamic> banner,
    bool isActive,
  ) async {
    if (_isMutating) return;
    setState(() => _isMutating = true);
    try {
      await _supabase
          .from('promo_banners')
          .update({'is_active': isActive})
          .eq('id', banner['id']);
      await _loadData();
    } catch (error) {
      _showMessage(
        'No se pudo actualizar la promoción: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _deleteBanner(Map<String, dynamic> banner) async {
    final confirmed = await _confirmDelete(
      context,
      title: 'Eliminar promoción',
      message:
          '¿Deseas eliminar "${banner['title'] ?? 'esta promoción'}"? Esta acción no se puede deshacer.',
    );
    if (!confirmed || !mounted || _isMutating) return;

    setState(() => _isMutating = true);
    try {
      await _supabase.from('promo_banners').delete().eq('id', banner['id']);
      if (!mounted) return;
      _showMessage('Promoción eliminada.', type: AppMessageType.success);
      await _loadData();
    } catch (error) {
      _showMessage(
        'No se pudo eliminar la promoción: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  String? _productName(dynamic productId) {
    if (productId == null) return null;
    for (final product in _products) {
      if (product['id'] == productId) return product['name']?.toString();
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _accentColor),
              onPressed: _isMutating ? null : _createBanner,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Nueva promoción o GIF'),
            ),
          ),
        ),
        if (_isMutating)
          const LinearProgressIndicator(
            minHeight: 3,
            color: _accentColor,
            backgroundColor: Color(0xFFE2D8CE),
          ),
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: _accentColor),
                )
              : RefreshIndicator(
                  onRefresh: _loadData,
                  color: _accentColor,
                  child: _banners.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(32),
                          children: const [
                            SizedBox(height: 80),
                            Icon(
                              Icons.campaign_outlined,
                              size: 56,
                              color: _accentColor,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'Aún no hay promociones. Crea la primera para mostrarla a tus clientes.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _textColor),
                            ),
                          ],
                        )
                      : ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: _banners.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final banner = _banners[index];
                            return _PromotionCard(
                              banner: banner,
                              productName: _productName(banner['product_id']),
                              enabled: !_isMutating,
                              onActiveChanged: (value) =>
                                  _setBannerActive(banner, value),
                              onDelete: () => _deleteBanner(banner),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

class _PromotionFormDialog extends StatefulWidget {
  final List<Map<String, dynamic>> products;

  const _PromotionFormDialog({required this.products});

  @override
  State<_PromotionFormDialog> createState() => _PromotionFormDialogState();
}

class _PromotionFormDialogState extends State<_PromotionFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _subtitleController = TextEditingController();
  final _imageUrlController = TextEditingController();
  final _supabase = Supabase.instance.client;

  int? _productId;
  bool _isUploading = false;

  @override
  void dispose() {
    _titleController.dispose();
    _subtitleController.dispose();
    _imageUrlController.dispose();
    super.dispose();
  }

  void _showMessage(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }

  Future<void> _pickAndUploadImage() async {
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (error) {
      _showMessage(
        'No se pudo abrir la galería: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
      return;
    }
    if (file == null || !mounted) return;

    final originalName = file.name.isNotEmpty ? file.name : file.path;
    final cleanName = originalName.split('?').first;
    final extension = cleanName.contains('.')
        ? cleanName.split('.').last.toLowerCase()
        : '';
    final contentType = _imageContentTypes[extension];
    if (contentType == null) {
      _showMessage(
        'Selecciona una imagen GIF, JPG, JPEG, PNG o WEBP.',
        type: AppMessageType.warning,
      );
      return;
    }

    setState(() => _isUploading = true);
    try {
      // Se suben los bytes originales, sin recorte, calidad ni recompresión.
      final bytes = await file.readAsBytes();
      final path =
          'promos/promo_${DateTime.now().microsecondsSinceEpoch}.$extension';
      await _supabase.storage
          .from('menu-images')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: contentType),
          );
      final publicUrl = _supabase.storage
          .from('menu-images')
          .getPublicUrl(path);

      if (mounted) {
        setState(() => _imageUrlController.text = publicUrl);
        _showMessage(
          'Imagen subida correctamente.',
          type: AppMessageType.success,
        );
      }
    } catch (error) {
      _showMessage(
        'No se pudo subir la imagen: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _submit() {
    if (_isUploading || !_formKey.currentState!.validate()) return;
    Navigator.pop(context, <String, dynamic>{
      'title': _titleController.text.trim(),
      'subtitle': _subtitleController.text.trim(),
      'image_url': _imageUrlController.text.trim(),
      'product_id': _productId,
      'is_active': true,
      'sort_order': 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = _imageUrlController.text.trim();

    return AlertDialog(
      backgroundColor: _cardColor,
      title: const Text('Nueva promoción', style: TextStyle(color: _textColor)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _titleController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Título *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'El título es obligatorio.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _subtitleController,
                  textCapitalization: TextCapitalization.sentences,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: 'Subtítulo breve',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _imageUrlController,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'URL directa de imagen o GIF *',
                    hintText: 'https://...',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'La URL de la imagen es obligatoria.';
                    }
                    return _isValidHttpUrl(value)
                        ? null
                        : 'Ingresa una URL válida que inicie con http o https.';
                  },
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isUploading ? null : _pickAndUploadImage,
                  icon: _isUploading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.photo_library_outlined),
                  label: Text(
                    _isUploading
                        ? 'Subiendo archivo original...'
                        : 'Seleccionar imagen o GIF de la galería',
                  ),
                ),
                if (imageUrl.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 170,
                      color: const Color(0xFFE9E1D9),
                      child: Image.network(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.broken_image_outlined, size: 36),
                              SizedBox(height: 6),
                              Text('No se pudo cargar la vista previa'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: _productId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Producto relacionado (opcional)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Sin producto relacionado'),
                    ),
                    ...widget.products.map(
                      (product) => DropdownMenuItem<int?>(
                        value: (product['id'] as num).toInt(),
                        child: Text(
                          product['name']?.toString() ?? 'Producto sin nombre',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() => _productId = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isUploading ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _accentColor),
          onPressed: _isUploading ? null : _submit,
          child: const Text('Crear promoción'),
        ),
      ],
    );
  }
}

class _PromotionCard extends StatelessWidget {
  final Map<String, dynamic> banner;
  final String? productName;
  final bool enabled;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onDelete;

  const _PromotionCard({
    required this.banner,
    required this.productName,
    required this.enabled,
    required this.onActiveChanged,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = banner['is_active'] as bool? ?? false;
    final imageUrl = banner['image_url']?.toString() ?? '';
    final subtitle = banner['subtitle']?.toString() ?? '';

    return Card(
      color: _cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2D8CE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 86,
                height: 86,
                color: const Color(0xFFE9E1D9),
                child: imageUrl.isEmpty
                    ? const Icon(Icons.image_outlined, color: _accentColor)
                    : Image.network(
                        imageUrl,
                        width: 86,
                        height: 86,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.broken_image_outlined,
                          color: _accentColor,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    banner['title']?.toString() ?? 'Sin título',
                    style: const TextStyle(
                      color: _textColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF6E574F)),
                    ),
                  ],
                  if (productName != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      'Producto: $productName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF6E574F),
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: (isActive ? Colors.green : Colors.grey).withValues(
                        alpha: 0.12,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isActive ? 'Activa' : 'Inactiva',
                      style: TextStyle(
                        color: isActive
                            ? Colors.green.shade800
                            : Colors.grey.shade700,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              children: [
                Switch(
                  value: isActive,
                  activeThumbColor: _accentColor,
                  onChanged: enabled ? onActiveChanged : null,
                ),
                IconButton(
                  tooltip: 'Eliminar promoción',
                  onPressed: enabled ? onDelete : null,
                  icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnouncementTemplate {
  final String label;
  final String title;
  final String message;
  final String theme;
  final IconData icon;

  const _AnnouncementTemplate({
    required this.label,
    required this.title,
    required this.message,
    required this.theme,
    required this.icon,
  });
}

class _AnnouncementsTab extends StatefulWidget {
  const _AnnouncementsTab();

  @override
  State<_AnnouncementsTab> createState() => _AnnouncementsTabState();
}

class _AnnouncementsTabState extends State<_AnnouncementsTab> {
  static const _templates = [
    _AnnouncementTemplate(
      label: 'Navidad',
      title: "🎄 ¡Feliz Navidad de parte de K'OTEMAL!",
      message:
          'Que esta Navidad llene tu mesa de alegría y buenos momentos. ¡Gracias por compartirlos con K\'OTEMAL! 🎄',
      theme: 'navidad',
      icon: Icons.celebration_outlined,
    ),
    _AnnouncementTemplate(
      label: 'Año Nuevo',
      title: '🎆 ¡Feliz Año Nuevo!',
      message:
          '¡Gracias por acompañarnos este año! Brindemos por un nuevo año lleno de sabor, salud y momentos inolvidables. 🎆',
      theme: 'anio_nuevo',
      icon: Icons.auto_awesome_outlined,
    ),
    _AnnouncementTemplate(
      label: 'Aviso / Promo',
      title: '📣 ¡Novedad en K\'OTEMAL!',
      message:
          'Tenemos una sorpresa para ti. Visítanos y descubre las novedades y promociones que preparamos con mucho cariño. 📣',
      theme: 'general',
      icon: Icons.campaign_outlined,
    ),
  ];
  static const _themes = [
    'general',
    'navidad',
    'anio_nuevo',
    'promo',
    'san_valentin',
    'independencia',
    'noche_especial',
  ];

  final _supabase = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _messageController = TextEditingController();
  final _backgroundImageUrlController = TextEditingController();

  List<Map<String, dynamic>> _announcements = [];
  String _selectedTheme = 'general';
  bool _sendPushOnOpen = false;
  bool _isLoading = true;
  bool _isMutating = false;
  bool _isUploading = false;

  bool get _isBusy => _isMutating || _isUploading;

  @override
  void initState() {
    super.initState();
    _loadAnnouncements();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    _backgroundImageUrlController.dispose();
    super.dispose();
  }

  void _showMessage(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }

  Future<void> _loadAnnouncements() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final response = await _supabase
          .from('announcements')
          .select(
            'id, title, message, theme, bg_image_url, send_push_on_open, is_active, created_at',
          )
          .order('id', ascending: false);
      if (mounted) {
        setState(
          () => _announcements = List<Map<String, dynamic>>.from(response),
        );
      }
    } catch (error) {
      _showMessage(
        'No se pudieron cargar los comunicados: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _applyTemplate(_AnnouncementTemplate template) {
    if (_isBusy) return;
    setState(() {
      _titleController.text = template.title;
      _messageController.text = template.message;
      _selectedTheme = template.theme;
    });
  }

  void _clearForm() {
    _formKey.currentState?.reset();
    _titleController.clear();
    _messageController.clear();
    _backgroundImageUrlController.clear();
    setState(() {
      _selectedTheme = 'general';
      _sendPushOnOpen = false;
    });
  }

  Future<void> _pickAndUploadBackgroundImage() async {
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (error) {
      _showMessage(
        'No se pudo abrir la galería: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
      return;
    }
    if (file == null || !mounted) return;

    final originalName = file.name.isNotEmpty ? file.name : file.path;
    final cleanName = originalName.split('?').first;
    final extension = cleanName.contains('.')
        ? cleanName.split('.').last.toLowerCase()
        : '';
    final contentType = _imageContentTypes[extension];
    if (contentType == null) {
      _showMessage(
        'Selecciona una imagen GIF, JPG, JPEG, PNG o WEBP.',
        type: AppMessageType.warning,
      );
      return;
    }

    setState(() => _isUploading = true);
    try {
      // Conserva el archivo original, sin recorte, calidad ni recompresión.
      final bytes = await file.readAsBytes();
      final path =
          'announcements/announcement_${DateTime.now().microsecondsSinceEpoch}.$extension';
      await _supabase.storage
          .from('menu-images')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: contentType),
          );
      final publicUrl = _supabase.storage
          .from('menu-images')
          .getPublicUrl(path);

      if (mounted) {
        setState(() => _backgroundImageUrlController.text = publicUrl);
        _showMessage(
          'Imagen de fondo subida correctamente.',
          type: AppMessageType.success,
        );
      }
    } catch (error) {
      _showMessage(
        'No se pudo subir la imagen de fondo: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _publishAnnouncement() async {
    if (_isBusy || !_formKey.currentState!.validate()) return;

    final backgroundImageUrl = _backgroundImageUrlController.text.trim();

    setState(() => _isMutating = true);
    try {
      final inserted = await _supabase
          .from('announcements')
          .insert({
            'title': _titleController.text.trim(),
            'message': _messageController.text.trim(),
            'theme': _selectedTheme,
            'bg_image_url': backgroundImageUrl.isEmpty
                ? null
                : backgroundImageUrl,
            'send_push_on_open': _sendPushOnOpen,
            'is_active': true,
          })
          .select('id')
          .single();
      await _supabase
          .from('announcements')
          .update({'is_active': false})
          .eq('is_active', true)
          .neq('id', inserted['id']);
      if (!mounted) return;
      _clearForm();
      _showMessage(
        'Comunicado publicado y activado como principal.',
        type: AppMessageType.success,
      );
      await _loadAnnouncements();
    } catch (error) {
      _showMessage(
        'No se pudo publicar el comunicado: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _setAnnouncementActive(
    Map<String, dynamic> announcement,
    bool isActive,
  ) async {
    if (_isBusy) return;

    setState(() => _isMutating = true);
    try {
      await _supabase
          .from('announcements')
          .update({'is_active': isActive})
          .eq('id', announcement['id']);
      if (isActive) {
        await _supabase
            .from('announcements')
            .update({'is_active': false})
            .eq('is_active', true)
            .neq('id', announcement['id']);
      }
      if (!mounted) return;
      _showMessage(
        isActive
            ? 'Comunicado activado como principal.'
            : 'Comunicado desactivado.',
        type: AppMessageType.success,
      );
      await _loadAnnouncements();
    } catch (error) {
      _showMessage(
        'No se pudo actualizar el comunicado: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _deleteAnnouncement(Map<String, dynamic> announcement) async {
    final confirmed = await _confirmDelete(
      context,
      title: 'Eliminar comunicado',
      message:
          '¿Deseas eliminar "${announcement['title'] ?? 'este comunicado'}"? Esta acción no se puede deshacer.',
    );
    if (!confirmed || !mounted || _isBusy) return;

    setState(() => _isMutating = true);
    try {
      await _supabase
          .from('announcements')
          .delete()
          .eq('id', announcement['id']);
      if (!mounted) return;
      _showMessage('Comunicado eliminado.', type: AppMessageType.success);
      await _loadAnnouncements();
    } catch (error) {
      _showMessage(
        'No se pudo eliminar el comunicado: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Widget _buildForm() {
    return Card(
      color: _cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2D8CE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.edit_notifications_outlined, color: _accentColor),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Crear comunicado',
                      style: TextStyle(
                        color: _textColor,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Usa una plantilla de un toque o escribe tu propio mensaje.',
                style: TextStyle(color: Color(0xFF6E574F)),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _templates
                    .map(
                      (template) => ActionChip(
                        avatar: Icon(template.icon, size: 18),
                        label: Text(template.label),
                        onPressed: _isBusy
                            ? null
                            : () => _applyTemplate(template),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _titleController,
                enabled: !_isBusy,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Título *',
                  border: OutlineInputBorder(),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'El título es obligatorio.'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _messageController,
                enabled: !_isBusy,
                textCapitalization: TextCapitalization.sentences,
                minLines: 3,
                maxLines: 5,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Mensaje *',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'El mensaje es obligatorio.'
                    : null,
              ),
              const SizedBox(height: 16),
              const Text(
                'Tema visual',
                style: TextStyle(
                  color: _textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _themes.map((theme) {
                      final isSelected = _selectedTheme == theme;
                      return ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth,
                        ),
                        child: Material(
                          color: isSelected
                              ? _announcementThemeColor(theme)
                              : _cardColor,
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: isSelected
                                  ? _announcementThemeColor(theme)
                                  : const Color(0xFFE2D8CE),
                            ),
                          ),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: _isBusy
                                ? null
                                : () => setState(() => _selectedTheme = theme),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _AnnouncementPalettePreview(theme: theme),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      _announcementThemeLabel(theme),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isSelected
                                            ? Colors.white
                                            : _textColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              const SizedBox(height: 20),
              const Text(
                'Imagen de fondo (Opcional)',
                style: TextStyle(
                  color: _textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _backgroundImageUrlController,
                enabled: !_isBusy,
                keyboardType: TextInputType.url,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'URL directa de imagen o GIF',
                  hintText: 'https://...',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  return _isValidHttpUrl(value)
                      ? null
                      : 'Ingresa una URL válida que inicie con http o https.';
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _isBusy ? null : _pickAndUploadBackgroundImage,
                icon: _isUploading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.photo_library_outlined),
                label: Text(
                  _isUploading
                      ? 'Subiendo archivo original...'
                      : 'Seleccionar imagen o GIF de la galería',
                ),
              ),
              if (_isUploading) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(
                  minHeight: 3,
                  color: _accentColor,
                  backgroundColor: Color(0xFFE2D8CE),
                ),
              ],
              const SizedBox(height: 20),
              const Text(
                'Vista previa en vivo',
                style: TextStyle(
                  color: _textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              _AnnouncementPreview(
                title: _titleController.text,
                message: _messageController.text,
                theme: _selectedTheme,
                imageUrl: _backgroundImageUrlController.text,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Notificar en celular al abrir/usar la app'),
                value: _sendPushOnOpen,
                activeThumbColor: _accentColor,
                onChanged: _isBusy
                    ? null
                    : (value) => setState(() => _sendPushOnOpen = value),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _accentColor,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _isBusy ? null : _publishAnnouncement,
                icon: const Icon(Icons.send_outlined),
                label: const Text('Publicar comunicado'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_isBusy)
          const LinearProgressIndicator(
            minHeight: 3,
            color: _accentColor,
            backgroundColor: Color(0xFFE2D8CE),
          ),
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: _accentColor),
                )
              : RefreshIndicator(
                  onRefresh: _loadAnnouncements,
                  color: _accentColor,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    children: [
                      _buildForm(),
                      const SizedBox(height: 24),
                      const Text(
                        'Historial de comunicados',
                        style: TextStyle(
                          color: _textColor,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'El comunicado activo será el principal para los clientes.',
                        style: TextStyle(color: Color(0xFF6E574F)),
                      ),
                      const SizedBox(height: 12),
                      if (_announcements.isEmpty)
                        const Card(
                          color: _cardColor,
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'Aún no hay comunicados publicados.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _textColor),
                            ),
                          ),
                        )
                      else
                        ..._announcements.map(
                          (announcement) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _AnnouncementCard(
                              announcement: announcement,
                              enabled: !_isBusy,
                              onActiveChanged: (value) =>
                                  _setAnnouncementActive(announcement, value),
                              onDelete: () => _deleteAnnouncement(announcement),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

typedef _AnnouncementPalette = ({Color primary, Color secondary});

const _announcementThemePalettes = <String, _AnnouncementPalette>{
  'general': (primary: Color(0xFFC25229), secondary: Color(0xFF6B3E2E)),
  'navidad': (primary: Color(0xFFB71C1C), secondary: Color(0xFF14532D)),
  'anio_nuevo': (primary: Color(0xFF101D42), secondary: Color(0xFFD4AF37)),
  'promo': (primary: Color(0xFFF26A21), secondary: Color(0xFFFFB300)),
  'san_valentin': (primary: Color(0xFFD81B60), secondary: Color(0xFF9F1239)),
  'independencia': (primary: Color(0xFF6EC6E8), secondary: Color(0xFFFFFFFF)),
  'noche_especial': (primary: Color(0xFF252525), secondary: Color(0xFFD4AF37)),
};

String _normalizeAnnouncementTheme(String theme) => switch (theme) {
  'christmas' => 'navidad',
  'new_year' => 'anio_nuevo',
  _ => theme,
};

_AnnouncementPalette _announcementThemePalette(String theme) {
  final normalizedTheme = _normalizeAnnouncementTheme(theme);
  return _announcementThemePalettes[normalizedTheme] ??
      _announcementThemePalettes['general']!;
}

String _announcementThemeLabel(String theme) =>
    switch (_normalizeAnnouncementTheme(theme)) {
      'general' => "K'OTEMAL Clásico",
      'navidad' => 'Navidad',
      'anio_nuevo' => 'Año Nuevo',
      'promo' => 'Oferta / 2x1',
      'san_valentin' => 'Amor y Amistad',
      'independencia' => 'Fiestas Patrias / Guatemala',
      'noche_especial' => 'Elegante Oscuro',
      _ => "K'OTEMAL Clásico",
    };

IconData _announcementThemeIcon(String theme) =>
    switch (_normalizeAnnouncementTheme(theme)) {
      'navidad' => Icons.celebration_outlined,
      'anio_nuevo' => Icons.auto_awesome_outlined,
      'promo' => Icons.local_offer_outlined,
      'san_valentin' => Icons.favorite_outline,
      'independencia' => Icons.flag_outlined,
      'noche_especial' => Icons.dark_mode_outlined,
      _ => Icons.campaign_outlined,
    };

Color _announcementThemeColor(String theme) =>
    _announcementThemePalette(theme).primary;

class _AnnouncementPalettePreview extends StatelessWidget {
  final String theme;

  const _AnnouncementPalettePreview({required this.theme});

  @override
  Widget build(BuildContext context) {
    final palette = _announcementThemePalette(theme);
    return SizedBox(
      width: 32,
      height: 20,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _PaletteColorDot(color: palette.primary),
          const SizedBox(width: 3),
          _PaletteColorDot(color: palette.secondary),
        ],
      ),
    );
  }
}

class _PaletteColorDot extends StatelessWidget {
  final Color color;

  const _PaletteColorDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black.withValues(alpha: 0.18)),
      ),
    );
  }
}

class _AnnouncementPreview extends StatelessWidget {
  final String title;
  final String message;
  final String theme;
  final String imageUrl;

  const _AnnouncementPreview({
    required this.title,
    required this.message,
    required this.theme,
    required this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final palette = _announcementThemePalette(theme);
    final trimmedImageUrl = imageUrl.trim();
    final hasValidImage = _isValidHttpUrl(trimmedImageUrl);
    final trimmedTitle = title.trim();
    final trimmedMessage = message.trim();

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 230,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [palette.primary, palette.secondary],
          ),
          image: hasValidImage
              ? DecorationImage(
                  image: NetworkImage(trimmedImageUrl),
                  fit: BoxFit.cover,
                  onError: (_, _) {},
                )
              : null,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: hasValidImage ? 0.52 : 0.28,
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.34),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 21),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 20,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    trimmedTitle.isEmpty
                        ? 'El título de tu comunicado'
                        : trimmedTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                      height: 1.2,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    trimmedMessage.isEmpty
                        ? 'Escribe un mensaje para ver aquí la vista previa.'
                        : trimmedMessage,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.4,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnouncementCard extends StatelessWidget {
  final Map<String, dynamic> announcement;
  final bool enabled;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onDelete;

  const _AnnouncementCard({
    required this.announcement,
    required this.enabled,
    required this.onActiveChanged,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = announcement['theme']?.toString() ?? 'general';
    final themeColor = _announcementThemeColor(theme);
    final isActive = announcement['is_active'] as bool? ?? false;
    final sendPushOnOpen = announcement['send_push_on_open'] as bool? ?? false;
    final backgroundImageUrl =
        announcement['bg_image_url']?.toString().trim() ?? '';
    final hasBackgroundImage = _isValidHttpUrl(backgroundImageUrl);

    return Card(
      color: _cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isActive ? themeColor : const Color(0xFFE2D8CE),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasBackgroundImage) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: double.infinity,
                  height: 130,
                  color: themeColor.withValues(alpha: 0.12),
                  child: Image.network(
                    backgroundImageUrl,
                    fit: BoxFit.cover,
                    loadingBuilder: (context, child, loadingProgress) {
                      if (loadingProgress == null) return child;
                      return const Center(
                        child: CircularProgressIndicator(
                          color: _accentColor,
                          strokeWidth: 2,
                        ),
                      );
                    },
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: themeColor,
                        size: 36,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: themeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(_announcementThemeIcon(theme), color: themeColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    announcement['title']?.toString() ?? 'Sin título',
                    style: const TextStyle(
                      color: _textColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: (isActive ? Colors.green : Colors.grey).withValues(
                      alpha: 0.12,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    isActive ? 'Activo' : 'Inactivo',
                    style: TextStyle(
                      color: isActive
                          ? Colors.green.shade800
                          : Colors.grey.shade700,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              announcement['message']?.toString() ?? '',
              style: const TextStyle(color: Color(0xFF6E574F), height: 1.35),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: Icon(
                    _announcementThemeIcon(theme),
                    size: 17,
                    color: themeColor,
                  ),
                  label: Text('Tema: ${_announcementThemeLabel(theme)}'),
                  visualDensity: VisualDensity.compact,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      sendPushOnOpen
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined,
                      size: 18,
                      color: sendPushOnOpen ? _accentColor : Colors.grey,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      sendPushOnOpen
                          ? 'Notificación al abrir habilitada'
                          : 'Sin notificación al abrir',
                      style: const TextStyle(
                        color: Color(0xFF6E574F),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Activar/Desactivar'),
              subtitle: Text(
                isActive ? 'Comunicado principal' : 'Comunicado inactivo',
              ),
              value: isActive,
              activeThumbColor: _accentColor,
              onChanged: enabled ? onActiveChanged : null,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: enabled ? onDelete : null,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Eliminar'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SocialLinksTab extends StatefulWidget {
  const _SocialLinksTab();

  @override
  State<_SocialLinksTab> createState() => _SocialLinksTabState();
}

class _SocialLinksTabState extends State<_SocialLinksTab> {
  final _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _links = [];
  bool _isLoading = true;
  bool _isMutating = false;

  @override
  void initState() {
    super.initState();
    _loadLinks();
  }

  void _showMessage(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    if (!mounted) return;
    AppNotifications.show(context, message, type: type);
  }

  Future<void> _loadLinks() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final response = await _supabase
          .from('social_links')
          .select('id, platform, label, url, reward_points, is_active')
          .order('id');
      if (mounted) {
        setState(() => _links = List<Map<String, dynamic>>.from(response));
      }
    } catch (error) {
      _showMessage(
        'No se pudieron cargar las redes sociales: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _openForm({Map<String, dynamic>? link}) async {
    final isEditing = link != null;
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _SocialLinkFormDialog(existing: link),
    );
    if (data == null || !mounted) return;

    setState(() => _isMutating = true);
    try {
      if (isEditing) {
        await _supabase.from('social_links').update(data).eq('id', link['id']);
      } else {
        await _supabase.from('social_links').insert(data);
      }
      if (!mounted) return;
      _showMessage(
        isEditing ? 'Red social actualizada.' : 'Red social agregada.',
        type: AppMessageType.success,
      );
      await _loadLinks();
    } catch (error) {
      _showMessage(
        'No se pudo guardar la red social: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _setLinkActive(Map<String, dynamic> link, bool isActive) async {
    if (_isMutating) return;
    setState(() => _isMutating = true);
    try {
      await _supabase
          .from('social_links')
          .update({'is_active': isActive})
          .eq('id', link['id']);
      await _loadLinks();
    } catch (error) {
      _showMessage(
        'No se pudo actualizar la red social: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _deleteLink(Map<String, dynamic> link) async {
    final confirmed = await _confirmDelete(
      context,
      title: 'Eliminar red social',
      message:
          '¿Deseas eliminar "${link['label'] ?? 'esta red social'}"? Esta acción no se puede deshacer.',
    );
    if (!confirmed || !mounted || _isMutating) return;

    setState(() => _isMutating = true);
    try {
      await _supabase.from('social_links').delete().eq('id', link['id']);
      if (!mounted) return;
      _showMessage('Red social eliminada.', type: AppMessageType.success);
      await _loadLinks();
    } catch (error) {
      _showMessage(
        'No se pudo eliminar la red social: ${AppNotifications.translateToSpanish(error)}',
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _accentColor),
              onPressed: _isMutating ? null : () => _openForm(),
              icon: const Icon(Icons.add_link),
              label: const Text('Agregar red social'),
            ),
          ),
        ),
        if (_isMutating)
          const LinearProgressIndicator(
            minHeight: 3,
            color: _accentColor,
            backgroundColor: Color(0xFFE2D8CE),
          ),
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: _accentColor),
                )
              : RefreshIndicator(
                  onRefresh: _loadLinks,
                  color: _accentColor,
                  child: _links.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(32),
                          children: const [
                            SizedBox(height: 80),
                            Icon(
                              Icons.share_outlined,
                              size: 56,
                              color: _accentColor,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'Aún no hay redes sociales. Agrega una para compartirla con tus clientes.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: _textColor),
                            ),
                          ],
                        )
                      : ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: _links.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final link = _links[index];
                            return _SocialLinkCard(
                              link: link,
                              enabled: !_isMutating,
                              onActiveChanged: (value) =>
                                  _setLinkActive(link, value),
                              onEdit: () => _openForm(link: link),
                              onDelete: () => _deleteLink(link),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

class _SocialLinkFormDialog extends StatefulWidget {
  final Map<String, dynamic>? existing;

  const _SocialLinkFormDialog({this.existing});

  @override
  State<_SocialLinkFormDialog> createState() => _SocialLinkFormDialogState();
}

class _SocialLinkFormDialogState extends State<_SocialLinkFormDialog> {
  static const _platforms = ['instagram', 'facebook', 'tiktok', 'whatsapp'];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _labelController;
  late final TextEditingController _urlController;
  late final TextEditingController _rewardController;
  late String _platform;
  late bool _isActive;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _labelController = TextEditingController(
      text: existing?['label']?.toString() ?? '',
    );
    _urlController = TextEditingController(
      text: existing?['url']?.toString() ?? '',
    );
    _rewardController = TextEditingController(
      text: (existing?['reward_points'] ?? 15).toString(),
    );
    final existingPlatform = existing?['platform']?.toString();
    _platform = _platforms.contains(existingPlatform)
        ? existingPlatform!
        : 'instagram';
    _isActive = existing?['is_active'] as bool? ?? true;
  }

  @override
  void dispose() {
    _labelController.dispose();
    _urlController.dispose();
    _rewardController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, <String, dynamic>{
      'platform': _platform,
      'label': _labelController.text.trim(),
      'url': _urlController.text.trim(),
      'reward_points': int.parse(_rewardController.text.trim()),
      'is_active': _isActive,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: _cardColor,
      title: Text(
        _isEditing ? 'Editar red social' : 'Agregar red social',
        style: const TextStyle(color: _textColor),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _platform,
                  decoration: const InputDecoration(
                    labelText: 'Plataforma',
                    border: OutlineInputBorder(),
                  ),
                  items: _platforms
                      .map(
                        (platform) => DropdownMenuItem(
                          value: platform,
                          child: Text(_platformLabel(platform)),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setState(() => _platform = value);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _labelController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Etiqueta *',
                    hintText: 'Ej. Síguenos en Instagram',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'La etiqueta es obligatoria.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _urlController,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'URL *',
                    hintText: 'https://...',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'La URL es obligatoria.';
                    }
                    return _isValidHttpUrl(value)
                        ? null
                        : 'Ingresa una URL válida que inicie con http o https.';
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _rewardController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Puntos de recompensa',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final points = int.tryParse(value?.trim() ?? '');
                    if (points == null) {
                      return 'Ingresa un número entero.';
                    }
                    if (points < 0) {
                      return 'Los puntos no pueden ser negativos.';
                    }
                    return null;
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Red social activa'),
                  value: _isActive,
                  activeThumbColor: _accentColor,
                  onChanged: (value) => setState(() => _isActive = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _accentColor),
          onPressed: _submit,
          child: Text(_isEditing ? 'Guardar cambios' : 'Agregar'),
        ),
      ],
    );
  }
}

String _platformLabel(String platform) => switch (platform) {
  'instagram' => 'Instagram',
  'facebook' => 'Facebook',
  'tiktok' => 'TikTok',
  'whatsapp' => 'WhatsApp',
  _ => platform,
};

IconData _platformIcon(String platform) => switch (platform) {
  'instagram' => Icons.photo_camera_outlined,
  'facebook' => Icons.facebook,
  'tiktok' => Icons.music_note,
  'whatsapp' => Icons.chat_outlined,
  _ => Icons.link,
};

Color _platformColor(String platform) => switch (platform) {
  'instagram' => const Color(0xFFC13584),
  'facebook' => const Color(0xFF1877F2),
  'tiktok' => const Color(0xFF171717),
  'whatsapp' => const Color(0xFF25D366),
  _ => _accentColor,
};

class _SocialLinkCard extends StatelessWidget {
  final Map<String, dynamic> link;
  final bool enabled;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _SocialLinkCard({
    required this.link,
    required this.enabled,
    required this.onActiveChanged,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final platform = link['platform']?.toString() ?? '';
    final color = _platformColor(platform);
    final isActive = link['is_active'] as bool? ?? false;
    final rewardPoints = link['reward_points'] ?? 0;

    return Card(
      color: _cardColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2D8CE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(_platformIcon(platform), color: color, size: 28),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    link['label']?.toString() ?? _platformLabel(platform),
                    style: const TextStyle(
                      color: _textColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    link['url']?.toString() ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF6E574F),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$rewardPoints puntos de recompensa · ${isActive ? 'Activa' : 'Inactiva'}',
                    style: TextStyle(
                      color: isActive
                          ? Colors.green.shade800
                          : Colors.grey.shade700,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Column(
              children: [
                Switch(
                  value: isActive,
                  activeThumbColor: _accentColor,
                  onChanged: enabled ? onActiveChanged : null,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Editar red social',
                      onPressed: enabled ? onEdit : null,
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: _accentColor,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: 'Eliminar red social',
                      onPressed: enabled ? onDelete : null,
                      icon: Icon(
                        Icons.delete_outline,
                        color: Colors.red.shade700,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
