import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/desktop_players.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/settings/settings_radios_tile.dart';

class DesktopPlayerPicker extends StatefulWidget {
  const DesktopPlayerPicker({
    super.key,
    required this.es,
    required this.selected,
    required this.save,
    this.scan = DesktopPlayers.installed,
  });

  final bool es;
  final String Function() selected;
  final Future<void> Function(String) save;
  final Future<Map<String, String>> Function() scan;

  @override
  State<DesktopPlayerPicker> createState() => _DesktopPlayerPickerState();
}

class _DesktopPlayerPickerState extends State<DesktopPlayerPicker>
    with WidgetsBindingObserver {
  late Future<Map<String, String>> _scan;
  String _t(String es, String en) => widget.es ? es : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scan = widget.scan();
  }

  void _refresh() {
    final scan = widget.scan();
    setState(() {
      _scan = scan;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, String>>(
    future: _scan,
    builder: (context, result) {
      final names = DesktopPlayers.names;
      final missing = names.keys.toSet()
        ..removeAll(result.data?.keys ?? const []);
      final checking = result.connectionState != ConnectionState.done;
      String status(String id) {
        if (checking) return names[id]!;
        final label = missing.contains(id)
            ? _t('No detectado', 'Not detected')
            : _t('Disponible', 'Available');
        return '${names[id]} · $label';
      }

      String subtitle() {
        if (checking) {
          return _t('Buscando reproductores…', 'Looking for players…');
        }
        if (result.hasError) {
          return _t(
            'No se pudieron comprobar los reproductores.',
            'Could not check players.',
          );
        }
        final selected = widget.selected();
        if (selected == 'built-in' || result.data!.containsKey(selected)) {
          return '';
        }
        return _t(
          'Se usará el reproductor incorporado hasta que se detecte el elegido.',
          'The built-in player will be used until the selected player is detected.',
        );
      }

      return Row(
        children: [
          Expanded(
            child: SettingsRadiosTile<String>(
              title: 'settings.external-player'.i18n,
              buildSubtitle: subtitle,
              itemNameValue: {
                'settings.external-player-builtin'.i18n: 'built-in',
                for (final id in names.keys) status(id): id,
              },
              disabledValues: missing,
              applyValue: widget.save,
              buildGroupValue: widget.selected,
            ),
          ),
          IconButton(
            tooltip: _t(
              'Volver a buscar reproductores',
              'Scan for players again',
            ),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: checking ? null : _refresh,
          ),
        ],
      );
    },
  );
}
