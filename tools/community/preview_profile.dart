// Run with flutter run -d linux -t tools/community/preview_profile.dart.
// Local fixtures only. This entry point neither signs in nor writes to Hive.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/profiles/vault.dart';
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

class PreviewCommunity extends Community {
  // Drop a file named after any fixture ID in the asset folder to test it.
  static Future<PreviewCommunity> fromAssets() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    return PreviewCommunity(assets: manifest.listAssets().toSet());
  }

  late final Json _showcase;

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
    'favorites': ['Kimi no Na wa', 'Nana'],
  };

  @override
  Future<bool> act(String action, [Json args = const {}]) async {
    if (action == 'edit') {
      card = {...card, ...args};
      name = card['name'] as String;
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
      ),
    );
    if (link != null && mounted) {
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
