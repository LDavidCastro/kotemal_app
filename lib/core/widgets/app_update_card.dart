import 'package:flutter/material.dart';
import 'package:ota_update/ota_update.dart';
import '../services/update_service.dart';
import '../utils/app_notifications.dart';

class AppUpdateCard extends StatefulWidget {
  final Color? backgroundColor;
  final Color? accentColor;

  const AppUpdateCard({super.key, this.backgroundColor, this.accentColor});

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  bool _isChecking = false;
  bool _isExpanded = false;
  AppUpdateInfo? _updateInfo;
  String? _downloadProgress;
  String? _checkError;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _isChecking = true;
      _checkError = null;
    });

    try {
      final info = await UpdateService.checkForUpdate();
      if (!mounted) return;
      setState(() => _updateInfo = info);
      if (info.hasUpdate && info.downloadUrl == null) {
        AppNotifications.show(
          context,
          'Hay una nueva versión, pero no se encontró el instalador para Android.',
          type: AppMessageType.warning,
        );
      }
    } catch (e) {
      if (!mounted) return;
      final message = AppNotifications.translateToSpanish(e);
      setState(() {
        _updateInfo = null;
        _checkError = message;
      });
      AppNotifications.show(
        context,
        message,
        type: AppMessageType.error,
      );
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
  }

  void _startUpdate(String apkUrl) {
    try {
      UpdateService.downloadAndInstall(apkUrl).listen((OtaEvent event) {
        setState(() {
          if (event.status == OtaStatus.DOWNLOADING) {
            _downloadProgress = 'Descargando actualización: ${event.value}%';
          } else if (event.status == OtaStatus.INSTALLING) {
            _downloadProgress = 'Abriendo instalador del sistema...';
          } else {
            _downloadProgress = null;
          }
        });
      }, onError: (e) {
        if (!mounted) return;
        setState(() => _downloadProgress = null);
        AppNotifications.show(
          context,
          'No se pudo descargar la actualización: ${AppNotifications.translateToSpanish(e)}',
          type: AppMessageType.error,
        );
      });
    } catch (e) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        'No se pudo iniciar la descarga: ${AppNotifications.translateToSpanish(e)}',
        type: AppMessageType.error,
      );
    }
  }

  void _toggleExpanded() {
    setState(() => _isExpanded = !_isExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = widget.accentColor ?? Colors.deepOrange;
    final info = _updateInfo;
    final hasUpdate = info?.hasUpdate ?? false;
    final downloadUrl = info?.downloadUrl;
    final canDownload = hasUpdate && downloadUrl != null;
    final isDownloading = _downloadProgress != null;
    final releaseNotes = info?.releaseNotes ?? '';
    final currentVersion = info?.currentVersion ?? '1.0.0';

    return Card(
      color: widget.backgroundColor,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: _toggleExpanded,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.system_update, color: accentColor, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          const Flexible(
                            child: Text(
                              'Versión del Sistema',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'v$currentVersion',
                            maxLines: 1,
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                    if (_isChecking)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (hasUpdate) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.green.shade600,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '¡Nueva v${info!.latestVersion}!',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Icon(
                        _isExpanded ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                        color: Colors.green.shade700,
                      ),
                    ] else
                      IconButton(
                        icon: const Icon(Icons.refresh, size: 18),
                        tooltip: 'Buscar actualizaciones',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: _check,
                      ),
                  ],
                ),
              ),
            ),

            if (isDownloading) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(
                color: accentColor,
                backgroundColor: accentColor.withAlpha(38),
              ),
              const SizedBox(height: 6),
              Text(
                _downloadProgress!,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ] else if (canDownload) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text(
                    'Descargar e Instalar Actualización',
                    style: TextStyle(fontSize: 13),
                  ),
                  onPressed: () => _startUpdate(downloadUrl),
                ),
              ),
            ],

            if (_checkError != null && !_isChecking) ...[
              const SizedBox(height: 6),
              Text(
                _checkError!,
                style: const TextStyle(
                  color: Color(0xFFC62828),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (hasUpdate && !canDownload && !isDownloading) ...[
              const SizedBox(height: 6),
              Text(
                'Nueva versión v${info!.latestVersion} disponible, pero no se encontró el instalador para Android.',
                style: TextStyle(
                  color: Colors.orange.shade900,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],

            if (canDownload && _isExpanded && releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Novedades de la versión v${info!.latestVersion}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(releaseNotes, style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ],

            if (!hasUpdate && !_isChecking && _checkError == null && _isExpanded) ...[
              const SizedBox(height: 6),
              const Text(
                '✓ Cuentas con la versión más reciente.',
                style: TextStyle(color: Colors.green, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}