import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'settings_category_layout.dart';
import 'settings_tile.dart';

/// The app quota and the free space on the selected volume are independent.
class DownloadStorageSummary extends StatefulWidget {
  const DownloadStorageSummary({
    super.key,
    required this.manager,
    required this.es,
    required this.manage,
    this.openFolder,
  });
  final EpisodeDownloadManager manager;
  final bool es;
  final VoidCallback manage;
  final Future<void> Function(String path)? openFolder;

  @override
  State<DownloadStorageSummary> createState() => _DownloadStorageSummaryState();
}

class _DownloadStorageSummaryState extends State<DownloadStorageSummary> {
  String _t(String es, String en) => widget.es ? es : en;
  String _size(int bytes) {
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    var value = bytes.toDouble();
    var index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    final number = value.toStringAsFixed(
      value % 1 == 0 || value >= 100 ? 0 : 1,
    );
    return '${widget.es ? number.replaceAll(".", ",") : number} ${units[index]}';
  }

  @override
  void initState() {
    super.initState();
    widget.manager.initialize();
  }

  @override
  void didUpdateWidget(DownloadStorageSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) widget.manager.initialize();
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final path = manager.folder;
        final used = manager.totalBytes;
        return SettingsSection(
          icon: Icons.storage_outlined,
          title: _t('Almacenamiento de episodios', 'Episode storage'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (manager.ready) ...[
                const SizedBox(height: 16),
                Text(
                  _t(
                    '${_size(used)} usados de ${_size(manager.quotaBytes)} para descargas',
                    '${_size(used)} of ${_size(manager.quotaBytes)} download quota',
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: (used / manager.quotaBytes).clamp(0.0, 1.0),
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(6),
                ),
                if (path != null && manager.spaceProbe != null)
                  _FreeSpace(
                    key: ValueKey((manager, path)),
                    read: () => manager.spaceProbe!(Directory(path)),
                    format: _size,
                    es: widget.es,
                    reserve: manager.diskReserveBytes,
                  ),
              ] else if (manager.storageError != null)
                SettingsTile(
                  title: _t(
                    'No se pudo leer la carpeta',
                    'Could not read the folder',
                  ),
                  trailing: Text(_t('Reintentar', 'Retry')),
                  onTap: manager.initialize,
                )
              else
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                ),
              SettingsTile(
                title: 'settings.manage-downloads'.i18n,
                buildSubtitle: () =>
                    'settings.manage-downloads-description'.i18n,
                onTap: widget.manage,
              ),
              if (path != null && widget.openFolder != null)
                SettingsTile(
                  title: _t('Abrir carpeta', 'Open folder'),
                  trailing: const Icon(Icons.folder_open_rounded),
                  onTap: () => widget.openFolder!(path),
                ),
              if (path != null)
                ExpansionTile(
                  key: const ValueKey('download-path'),
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  title: Text(
                    _t('Ver ubicación', 'Show location'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(path, style: theme.textTheme.bodySmall),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

// Never run a storage probe on each progress event from the download queue.
class _FreeSpace extends StatefulWidget {
  const _FreeSpace({
    super.key,
    required this.es,
    required this.read,
    required this.format,
    required this.reserve,
  });
  final Future<int?> Function() read;
  final String Function(int bytes) format;
  final bool es;
  final int reserve;

  @override
  State<_FreeSpace> createState() => _FreeSpaceState();
}

class _FreeSpaceState extends State<_FreeSpace> {
  // Handle unavailable volumes even if the probe fails before the next frame.
  Future<int?> _read() async {
    try {
      return await widget.read();
    } catch (_) {
      return null;
    }
  }

  late Future<int?> _value = _read();

  void _refresh() {
    final next = _read();
    setState(() {
      _value = next;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int?>(
    future: _value,
    builder: (context, state) {
      final busy = state.connectionState == ConnectionState.waiting;
      final bytes = state.data;
      final es = widget.es;
      final style = Theme.of(context);
      final label = bytes == null
          ? (es ? 'Espacio libre no disponible' : 'Free space unavailable')
          : (es
                ? '${widget.format(bytes)} libres en el disco'
                : '${widget.format(bytes)} free on disk');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  busy && bytes == null
                      ? (es ? 'Consultando espacio…' : 'Checking space…')
                      : label,
                  style: style.textTheme.bodyMedium,
                ),
              ),
              IconButton(
                tooltip: es
                    ? 'Actualizar espacio disponible'
                    : 'Refresh available space',
                onPressed: busy ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          if (bytes != null && bytes <= widget.reserve)
            Text(
              es
                  ? 'Queda muy poco espacio. Libera espacio antes de descargar más episodios.'
                  : 'Disk space is running low. Free up space before downloading more episodes.',
              style: style.textTheme.bodyMedium?.copyWith(
                color: style.colorScheme.error,
              ),
            ),
        ],
      );
    },
  );
}
