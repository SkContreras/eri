// Run with flutter run -d linux -t tools/community/preview_profile.dart.
// Local fixtures only. This entry point neither signs in nor writes to Hive.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/community/profile_glass.dart';
import 'package:jiruhub/views/community/social_panel.dart';
import 'package:window_manager/window_manager.dart';

const sampleShowcase = <String, Object>{
  'level': {'number': 42, 'xp': 7350, 'nextXp': 10000},
  'stats': {'anime': 142, 'hours': 520, 'rooms': 28},
  'look': {
    'accent': 'peach',
    'pins': ['marathon', 'night', 'host', 'music', 'original'],
    'frame': 'solar',
    'banner': 'aurora',
    'decoration': 'sky',
    'title': 'otaku',
  },
  'items': [
    {
      'id': 'marathon',
      'kind': 'medal',
      'name': 'Maratonista',
      'rarity': 'legendary',
      'glyph': 'fire',
      'description': 'Terminaste una temporada entera en un fin de semana.',
    },
    {
      'id': 'night',
      'kind': 'achievement',
      'name': 'Noctámbulo',
      'rarity': 'epic',
      'glyph': 'moon',
      'description':
          'Viste un episodio después de medianoche en siete noches distintas.',
    },
    {
      'id': 'host',
      'kind': 'medal',
      'name': 'Anfitrión',
      'rarity': 'rare',
      'glyph': 'star',
      'description': 'Reuniste a tus amigos en diez salas de Eri.',
    },
    {
      'id': 'music',
      'kind': 'achievement',
      'name': 'Melómano',
      'rarity': 'special',
      'glyph': 'music',
      'description': 'Guardaste 50 canciones en tus listas.',
    },
    {
      'id': 'original',
      'kind': 'medal',
      'name': 'Pionero',
      'rarity': 'common',
      'glyph': 'rocket',
      'description': 'Participaste en la primera temporada de la comunidad.',
    },
    {
      'id': 'spring',
      'kind': 'achievement',
      'name': 'Primavera',
      'rarity': 'special',
      'glyph': 'flower',
    },
    {
      'id': 'aurora',
      'kind': 'banner',
      'name': 'Aurora',
      'rarity': 'epic',
      'glyph': 'spark',
    },
    {
      'id': 'eclipse',
      'kind': 'banner',
      'name': 'Eclipse',
      'rarity': 'legendary',
      'glyph': 'moon',
    },
    {
      'id': 'solar',
      'kind': 'frame',
      'name': 'Órbita solar',
      'rarity': 'legendary',
    },
    {'id': 'ocean', 'kind': 'frame', 'name': 'Mar profundo', 'rarity': 'rare'},
    {
      'id': 'sky',
      'kind': 'decoration',
      'name': 'Lluvia de estrellas',
      'rarity': 'legendary',
    },
    {'id': 'otaku', 'kind': 'title', 'name': 'Otaku', 'rarity': 'legendary'},
    {'id': 'fan', 'kind': 'title', 'name': 'Fan del anime', 'rarity': 'epic'},
  ],
};

/// Fictional shows and local illustrations keep the preview usable offline.
/// The main app uses AniList and the normal Eri detail page instead.
class PreviewCatalog implements BannerCatalog {
  const PreviewCatalog();
  static const _titles = [
    (
      'Entre nubes',
      'sky-courier',
      'Una mensajera recorre islas suspendidas en el cielo en busca de una ciudad perdida.',
    ),
    (
      'Medianoche',
      'night-courier',
      'Un último viaje en moto cambiará el destino de un joven repartidor.',
    ),
    (
      'Un verano azul',
      'c2',
      'Dos amigos prometen volver al santuario al terminar el verano.',
    ),
    (
      'Luna creciente',
      'welcome',
      'En cada película que ven juntos aparece un nuevo mensaje.',
    ),
    (
      'Último tren',
      'c0',
      'Un tren cruza el mar al caer la tarde una vez al año.',
    ),
    ('Neón', 'c1', 'La lluvia despierta un secreto en las calles de Tokio.'),
  ];
  static final items = [
    for (final (i, row) in _titles.indexed) _entry(i, row.$1, row.$2),
  ];
  static BannerMatch _entry(int i, String title, String asset) {
    final uri = Uri.parse('asset:assets/community/$asset.webp');
    return BannerMatch(
      title: title,
      id: 99000001 + i,
      year: 2026 - i,
      banner: asset == 'night-courier' ? null : uri,
      thumbnail: uri,
      poster: uri,
      card: uri,
    );
  }

  @override
  String get name => 'Catálogo de muestra';
  @override
  bool get enabled => true;
  @override
  Stream<bool> get permissions => const Stream.empty();
  @override
  Future<List<LibraryAnime>> library() async => const [];
  @override
  Future<List<BannerMatch>> byId(Set<int> ids, CancelToken cancel) async =>
      items.where((i) => ids.contains(i.id)).toList();
  @override
  Future<List<BannerMatch>> search(
    BannerFavorite favorite,
    CancelToken cancel,
  ) async => items
      .where(
        (row) => favorite.releaseId != null
            ? row.id == favorite.releaseId
            : row.title.toLowerCase().contains(favorite.title.toLowerCase()),
      )
      .toList();
  @override
  Future<Uint8List> image(Uri uri, CancelToken cancel) async {
    if (!items.any((entry) => entry.poster == uri)) {
      throw const FormatException();
    }
    return Uint8List.sublistView(await rootBundle.load(uri.path));
  }

  static Future<void> details(BuildContext context, BannerMatch match) =>
      showDialog<void>(
        context: context,
        builder: (context) => ProfileGlass(
          width: 520,
          height: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Image.asset(
                  match.poster!.path,
                  fit: BoxFit.cover,
                  height: 245,
                  alignment: const Alignment(0, -.65),
                ),
                ListTile(
                  title: Text(
                    match.title,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text('${match.year} · Ficha de muestra'),
                  trailing: const CloseButton(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Text(_titles[items.indexOf(match)].$3),
                ),
              ],
            ),
          ),
        ),
      );
}

String _demoEpisode(int id, int number) => episodeStamp(
  package: 'preview',
  detail: '',
  group: 0,
  locator: '',
  canonical: (releaseId: id, number: number),
);

MedalBook previewMedals() {
  final day = DateTime(2026, 12, 5, 19);
  final book = MedalBook(clock: () => day);
  book.start({
    'counts': {
      'episodes': 30,
      'sunset': 14,
      'offline': 5,
      'together': 3,
      'series': 12,
    },
    'days': [for (int i = 1; i <= 18; i++) 20261100 + i],
    // Seed two complete 12-episode installments in the local demo ledger.
    'finished': [
      for (var i = 1; i <= 3; i++)
        for (var n = 1; n <= (i < 3 ? 12 : 6); n++) _demoEpisode(i, n),
    ],
    'anime': [_demoEpisode(1, 1), _demoEpisode(2, 1)],
  }, (_) async {});
  return book
    ..pin(Prize.reel)
    ..pin(Prize.twilight)
    ..feature(Prize.reel);
}

class PreviewCommunity extends Community {
  // Drop a file named after any fixture ID in the asset folder to test it.
  static Future<PreviewCommunity> fromAssets() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final result = PreviewCommunity(assets: manifest.listAssets().toSet());
    result.activity.bind(result.code, visible: result.visible);
    result.activity.feed.report(
      result,
      ActivityItem.anime(
        'Medianoche',
        season: 1,
        episode: '7',
        id: PreviewCatalog.items[1].id,
      ),
    );
    result.card['bio'] = 'Entre nubes es mi favorito.';
    result._showcase['stats'] = {'hours': 12, 'rooms': 3};
    result.card['favorites'] = [
      for (final item in PreviewCatalog.items.take(4)) item.title,
    ];
    result.card['favoriteIds'] = [
      for (final item in PreviewCatalog.items.take(4)) item.id,
    ];
    final look = Map<String, Object>.from(result._showcase['look'] as Map);
    final pins = [
      Prize.reel,
      Prize.pilot,
      Prize.twilight,
      Prize.lantern,
      Prize.trio,
    ];
    result._showcase['look'] = {
      ...look,
      'pins': [for (final p in pins) 'eri-prize-${p.name}'],
    };
    return result;
  }

  @override
  late final ProfileActivity activity = ProfileActivity(
    feed: PlaybackFeed(),
    readSettings: (_) => null,
    saveSettings: (_, _) async {},
    request: (action, args) async {
      if (action == 'activity_read') {
        return {
          'status': 'ok',
          if (args['target'] == 'BBBBBBBBBBBB') ...{
            'item': {
              'kind': 'music',
              'title': 'Luz de verano',
              'artist': 'Mika Hoshi',
              'id': 99000101,
            },
            'ttl': 60,
          },
        };
      }
      return {'status': 'ok', 'active': true};
    },
  );
  late final Json _showcase;
  late final medals = previewMedals();

  PreviewCommunity({Set<String> assets = const {}}) {
    String? icon(String id) {
      for (final file in ['$id.webp', '$id.png']) {
        if (assets.contains('${ShowcaseItem.assetDirectory}$file')) return file;
      }
      return null;
    }

    _showcase = {
      ...sampleShowcase,
      'items': [
        for (final item
            in (sampleShowcase['items']! as List<Object?>).cast<Json>())
          {
            ...item,
            if (icon(item['id'] as String) case final file?) 'icon': file,
          },
      ],
    };
    name = 'Shark';
    code = 'AAAAAAAAAAAA';
    visible = true;
    card = {
      'code': code,
      'name': name,
      'alias': 'shark',
      'avatar': 'a2',
      'cover': 'c1',
      'revision': 1,
      'bio': 'Mushoku Tensei es mi favorito.',
      'favorites': [
        'Mushoku Tensei',
        'Dandadan',
        'Sousou no Frieren',
        'Boku no Kokoro no Yabai Yatsu',
      ],
      'showcase': _showcase,
    };
    contacts = [
      {
        'kind': 'friend',
        'code': 'BBBBBBBBBBBB',
        'name': 'Luna',
        'alias': 'luna',
        'avatar': 'a0',
        'online': true,
      },
      {
        'kind': 'friend',
        'code': 'CCCCCCCCCCCC',
        'name': 'Haru',
        'alias': 'haru',
        'avatar': 'a1',
        'online': false,
      },
    ];
  }

  final _selection = <String, Object>{};
  late final store = ShowcaseStore(
    readLocal: (owner) => _selection[owner],
    save: (owner, look) async {
      _selection[owner] = look;
    },
  );

  @override
  Future<bool> refresh() async {
    notifyListeners();
    return true;
  }

  final _messages = <String, List<Json>>{};

  @override
  Future<Json> thread(
    String target, {
    String? send,
    String? clientId,
    String? stamp,
  }) async {
    final rows = _messages.putIfAbsent(target, () => []);
    if (send != null) {
      rows.add({
        'id': rows.length + 1,
        'text': send,
        'clientId': clientId,
        'mine': true,
        'at': DateTime.now().toUtc().toIso8601String(),
      });
    }
    return {
      'stamp': '${rows.length}',
      if (stamp != '${rows.length}') 'messages': List.of(rows),
    };
  }

  @override
  Future<void> acknowledge(String target, List<int> ids) async {}

  @override
  Future<Json> profile(String target) async => {
    ...contacts.firstWhere(
      (e) => e['code'] == target || '@${e['alias']}' == target,
    ),
    'cover': 'c0',
    'showcase': {
      ..._showcase,
      'look': {
        'accent': 'rose',
        'pins': ['spring', 'night'],
        'title': 'fan',
        'frame': 'ocean',
      },
    },
    'favorites': [for (final item in PreviewCatalog.items.skip(4)) item.title],
    'favoriteIds': [for (final item in PreviewCatalog.items.skip(4)) item.id],
  };

  @override
  Future<bool> act(String action, [Json args = const {}]) async {
    if (action == 'edit') {
      card = {...card, ...args, 'revision': (card['revision'] as int) + 1};
      if (!args.containsKey('favoriteIds')) card.remove('favoriteIds');
      for (final key in ['avatar', 'cover']) {
        final value = args[key];
        if (value is String && value.startsWith('png:')) {
          card[key] = base64Decode(value.substring(4));
        }
      }
      name = card['name'] as String;
    } else if (action == 'visible') {
      visible = args['show'] == true;
      activity.bind(code, visible: visible);
    } else if (action == 'remove') {
      contacts.removeWhere((e) => e['code'] == args['target']);
    } else {
      return false;
    }
    notifyListeners();
    return true;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    await windowManager.ensureInitialized();
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    await windowManager.setTitle('Eri · Perfil de muestra');
  }
  runApp(ProfilePreview(community: await PreviewCommunity.fromAssets()));
}

class ProfilePreview extends StatelessWidget {
  const ProfilePreview({super.key, required this.community, this.fontFamily});
  final PreviewCommunity community;
  final String? fontFamily;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    locale: const Locale('es'),
    supportedLocales: const [Locale('es')],
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xffffb27a),
        brightness: Brightness.dark,
        primary: const Color(0xffffb27a),
      ),
    ),
    home: _PreviewHome(community),
  );
}

class _PreviewHome extends StatefulWidget {
  const _PreviewHome(this.community);
  final PreviewCommunity community;

  @override
  State<_PreviewHome> createState() => _PreviewHomeState();
}

class _PreviewHomeState extends State<_PreviewHome> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open();
    });
  }

  Future<void> _open() async {
    final link = await showDialog<EriLink>(
      context: context,
      builder: (context) => SocialPanel(
        es: true,
        initial: SocialPage.me,
        community: widget.community,
        showcaseStore: widget.community.store,
        medalBook: widget.community.medals,
        bannerCatalog: const PreviewCatalog(),
      ),
    );
    if (link != null && mounted) {
      final match = PreviewCatalog.items
          .where((i) => i.id == link.animeId)
          .firstOrNull;
      if (match != null) {
        await PreviewCatalog.details(context, match);
        if (mounted) await _open();
        return;
      }
      if (link.musicId == 99000101) {
        await showDialog<void>(
          context: context,
          builder: (dialog) => ProfileGlass(
            width: 380,
            height: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/community/c0.webp',
                    height: 185,
                    width: 380,
                    fit: BoxFit.cover,
                  ),
                  const ListTile(
                    leading: Icon(Icons.graphic_eq_rounded),
                    title: Text('Luz de verano'),
                    subtitle: Text('Mika Hoshi · Canción de muestra'),
                    trailing: CloseButton(),
                  ),
                ],
              ),
            ),
          ),
        );
        if (mounted) await _open();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Selección de prueba · ${link.value}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      fit: StackFit.expand,
      children: [
        Image.asset('assets/community/c0.webp', fit: BoxFit.cover),
        const ColoredBox(color: Color(0x77090717)),
        Center(
          child: FilledButton(
            onPressed: _open,
            child: const Text('Abrir perfil de muestra'),
          ),
        ),
      ],
    ),
  );
}
