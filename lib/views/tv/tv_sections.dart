import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/services/accounts/tv_account.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/widgets/favorite_navigation.dart';

import 'tv_account_page.dart';
import 'tv_catalog.dart';
import 'tv_navigation.dart';

class _Section extends StatelessWidget {
  const _Section(this.title, this.subtitle, this.child);
  final String title, subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 26),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 3),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 15, color: Color(0xffd3cdeb)),
        ),
        const SizedBox(height: 10),
        Expanded(child: child),
      ],
    ),
  );
}

/// The layout and arrow coordinates must use the same column count.
class _SectionGrid extends StatelessWidget {
  const _SectionGrid({
    required this.width,
    required this.height,
    required this.count,
    required this.builder,
  });

  final double width, height;
  final int count;
  final IndexedWidgetBuilder builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const spacing = 14.0;
      final columns = ((bounds.maxWidth - 6 + spacing) / (width + spacing))
          .ceil().clamp(1, 10).toInt();
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(3, 8, 3, 18),
        cacheExtent: height + 2 * spacing,
        itemCount: count,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: height,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
        ),
        itemBuilder: (context, index) => TvCell(
          index ~/ columns,
          index % columns,
          child: builder(context, index),
        ),
      );
    },
  );
}

class TvLibrary extends StatefulWidget {
  const TvLibrary({super.key});
  @override
  State<TvLibrary> createState() => _TvLibraryState();
}

class _TvLibraryState extends State<TvLibrary> {
  late Future<List<Favorite>> items = load();
  Future<List<Favorite>> load() =>
      DatabaseService.getFavoritesByType(type: ExtensionType.bangumi);

  Future<void> open(Favorite favorite) async {
    await openFavorite(context, favorite, const FavoriteReleases());
    if (mounted) setState(() => items = load());
  }

  @override
  Widget build(BuildContext context) => _Section(
    'Biblioteca',
    'Aquí aparecen los videos que guardas en favoritos.',
    FutureBuilder<List<Favorite>>(
      future: items,
      builder: (context, data) {
        if (data.hasError) {
          return Center(
            child: TvButton(
              row: 0,
              onTap: () => setState(() => items = load()),
              child: const Text('Volver a cargar'),
            ),
          );
        }
        if (!data.hasData)
          return const Center(child: CircularProgressIndicator());
        final list = data.requireData
            .where((item) => !ExtensionUtils.internalPackage(item.package))
            .toList();
        if (list.isEmpty)
          return Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: TvButton(
                row: 0,
                onTap: () => TvShell.open(context, 1),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.search),
                    SizedBox(width: 8),
                    Text('Buscar títulos'),
                  ],
                ),
              ),
            ),
          );
        return _SectionGrid(
          width: 192,
          height: 216,
          count: list.length,
          builder: (context, i) {
            final f = list[i];
            return TvCover(
              key: ValueKey(f.id),
              title: f.title,
              cover: f.cover,
              subtitle:
                  ExtensionUtils.installedExtensions[f.package]?.name ?? '',
              onTap: () => open(f),
            );
          },
        );
      },
    ),
  );
}

class TvSources extends StatefulWidget {
  const TvSources({super.key});
  @override
  State<TvSources> createState() => _TvSourcesState();
}

class _TvSourcesState extends State<TvSources> {
  String? pending;
  Future<void> toggle(Extension source) async {
    if (pending != null) return;
    final package = source.package;
    setState(() => pending = package);
    try {
      await ExtensionUtils.setEnabled(
        package,
        !ExtensionUtils.isEnabled(package),
        context: context,
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo cambiar esta fuente. Vuelve a intentarlo.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => pending = null);
    }
  }

  @override
  Widget build(BuildContext context) => _Section(
    'Fuentes de video',
    'Pulsa OK para activar o desactivar una fuente. Explora sus títulos desde Buscar.',
    ValueListenableBuilder<int>(
      valueListenable: ExtensionUtils.runtimeChanges,
      builder: (context, value, child) {
        final sources =
            ExtensionUtils.installedExtensions.values
                .where(
                  (source) =>
                      source.type == ExtensionType.bangumi &&
                      SearchSourceAccess.allows(
                        source,
                        adultAllowed: SearchSourceAccess.adultAllowed(),
                      ),
                )
                .toList()
              ..sort((a, b) => a.name.compareTo(b.name));
        if (sources.isEmpty)
          return const Center(
            child: Text('No hay fuentes de video instaladas.'),
          );
        return _SectionGrid(
          width: 360,
          height: 68,
          count: sources.length,
          builder: (context, index) {
            final entry = sources[index];
            final on = ExtensionUtils.isEnabled(entry.package);
            return TvButton(
              key: ValueKey(entry.package),
              onTap: () => toggle(entry),
              child: Row(
                children: [
                  Icon(
                    on
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          pending == entry.package
                              ? 'Actualizando…'
                              : on
                              ? 'Activa'
                              : ExtensionUtils.needsReview(entry.package)
                              ? 'Pendiente de revisión'
                              : 'Desactivada',
                          style: const TextStyle(
                            fontWeight: FontWeight.w400,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

class TvSettings extends StatefulWidget {
  const TvSettings({super.key});
  @override
  State<TvSettings> createState() => _TvSettingsState();
}

class _TvSettingsState extends State<TvSettings> {
  bool saving = false;
  Future<void> save(String key, Object value) async {
    if (saving) return;
    saving = true;
    try {
      await JiruHubStorage.setSetting(key, value);
      if (key == SettingKey.discoverConcurrency)
        MiruRequest.refreshConcurrency();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo guardar el cambio.')),
        );
    } finally {
      saving = false;
      if (mounted) setState(() {});
    }
  }

  Widget setting(
    IconData icon,
    String label,
    String key,
    String value,
    Object next,
  ) => TvButton(
    key: ValueKey(key),
    onTap: () => unawaited(save(key, next)),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    child: Row(
      children: [
        Icon(icon),
        const SizedBox(width: 14),
        Expanded(child: Text(label)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w400)),
        const SizedBox(width: 12),
        const Icon(Icons.chevron_right_rounded),
      ],
    ),
  );
  Widget flag(IconData icon, String label, String key) {
    final enabled = JiruHubStorage.getSetting(key) != false;
    return setting(icon, label, key, enabled ? 'Sí' : 'No', !enabled);
  }

  @override
  Widget build(BuildContext context) {
    const sizes = [22.0, 30.0, 38.0, 46.0];
    final current =
        (JiruHubStorage.getSetting(SettingKey.subtitleFontSize) as num?)
            ?.toDouble() ??
        30;
    final network = MiruRequest.discoveryLimit;
    final options = [
      ListenableBuilder(
        listenable: TvAccount.shared,
        builder: (context, _) {
          final account = TvAccount.shared;
          return TvButton(
            key: const ValueKey('tv-account'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const TvAccountPage()),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                const Icon(Icons.account_circle_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    account.connected ? 'Cuenta de Eri · ${account.label}' : 'Iniciar sesión',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(account.connected ? 'Administrar' : 'Con tu PC'),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right),
              ],
            ),
          );
        },
      ),
      flag(
        Icons.skip_next_rounded,
        'Saltar la introducción',
        SettingKey.introAutoSkip,
      ),
      flag(
        Icons.play_circle_rounded,
        'Pasar al siguiente episodio en los créditos',
        SettingKey.creditsAutoNext,
      ),
      setting(
        Icons.subtitles_outlined,
        'Tamaño de subtítulos',
        SettingKey.subtitleFontSize,
        current.round().toString(),
        sizes[(sizes.indexOf(current) + 1) % sizes.length],
      ),
      setting(
        Icons.wifi_rounded,
        'Consultas simultáneas a las fuentes',
        SettingKey.discoverConcurrency,
        network.toString(),
        network == 1 ? 2 : 1,
      ),
    ];
    return _Section(
      'Ajustes de la TV',
      'Pulsa OK para cambiar una opción. Los cambios se guardan en esta TV.',
      ListView.separated(
        padding: const EdgeInsets.fromLTRB(3, 8, 3, 26),
        itemCount: options.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => i < options.length
            ? TvCell(i, 0, child: options[i])
            : const Padding(
                padding: EdgeInsets.fromLTRB(4, 8, 4, 2),
                child: Text(
                  'Durante el video, OK reproduce o pausa. Usa ◀ y ▶ para saltar 10 s y baja para ver las opciones.',
                  style: TextStyle(color: Color(0xffd3cdeb), fontSize: 14),
                ),
              ),
      ),
    );
  }
}
