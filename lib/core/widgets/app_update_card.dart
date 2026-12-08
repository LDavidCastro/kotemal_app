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

  @override
  Widget build(BuildContext context) {
    final accentColor = widget.accentColor ?? Colors.deepOrange;

    return Card(
      color: widget.backgroundColor,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.system_update, color: accentColor),
                const SizedBox(width: 8),
                const Text(
                  'Versión del Sistema',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                if (_isChecking)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 20),
                    tooltip: 'Buscar actualizaciones',
                    onPressed: _check,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Versión actual: v${_updateInfo?.currentVersion ?? '1.0.0'}',
              style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
            ),
            const SizedBox(height: 10),

            if (_downloadProgress != null) ...[
              LinearProgressIndicator(color: accentColor, backgroundColor: accentColor.withAlpha(38)),
              const SizedBox(height: 6),
              Text(_downloadProgress!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
            ] else if (_updateInfo != null && _updateInfo!.hasUpdate && _updateInfo!.downloadUrl != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '¡Nueva versión v${_updateInfo!.latestVersion} disponible!',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade900),
                    ),
                    if (_updateInfo!.releaseNotes != null && _updateInfo!.releaseNotes!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(_updateInfo!.releaseNotes!, style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.download),
                  label: const Text('Descargar e Instalar Actualización'),
                  onPressed: () => _startUpdate(_updateInfo!.downloadUrl!),
                ),
              ),
            ] else if (_checkError != null && !_isChecking) ...[
              Text(
                _checkError!,
                style: const TextStyle(
                  color: Color(0xFFC62828),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (_updateInfo != null && _updateInfo!.hasUpdate) ...[
              Text(
                'Nueva versión v${_updateInfo!.latestVersion} disponible, pero no se encontró el instalador para Android.',
                style: TextStyle(
                  color: Colors.orange.shade900,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (!_isChecking) ...[
              const Text(
                '✓ Cuentas con la versión más reciente.',
                style: TextStyle(color: Colors.green, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}