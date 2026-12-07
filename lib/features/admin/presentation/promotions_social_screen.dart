import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
      length: 2,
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
            ],
          ),
        ),
        body: const SafeArea(
          child: TabBarView(children: [_PromotionsTab(), _SocialLinksTab()]),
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
      _showMessage('No se pudieron cargar las promociones: $error');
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
      _showMessage('Promoción creada correctamente.');
      await _loadData();
    } catch (error) {
      _showMessage('No se pudo crear la promoción: $error');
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
      _showMessage('No se pudo actualizar la promoción: $error');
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
      _showMessage('Promoción eliminada.');
      await _loadData();
    } catch (error) {
      _showMessage('No se pudo eliminar la promoción: $error');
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickAndUploadImage() async {
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (error) {
      _showMessage('No se pudo abrir la galería: $error');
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
      _showMessage('Selecciona una imagen GIF, JPG, JPEG, PNG o WEBP.');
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
        _showMessage('Imagen subida correctamente.');
      }
    } catch (error) {
      _showMessage('No se pudo subir la imagen: $error');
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
      _showMessage('No se pudieron cargar las redes sociales: $error');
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
      );
      await _loadLinks();
    } catch (error) {
      _showMessage('No se pudo guardar la red social: $error');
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
      _showMessage('No se pudo actualizar la red social: $error');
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
      _showMessage('Red social eliminada.');
      await _loadLinks();
    } catch (error) {
      _showMessage('No se pudo eliminar la red social: $error');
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
