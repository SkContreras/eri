import 'dart:async';
import 'package:jiruhub/views/pages/settings/settings_page.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:get/get.dart' show Get, Inst;
import 'dart:collection';
import 'package:jiruhub/views/widgets/sameeri_overlay_theme.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/services/community/desktop_links.dart';
import 'package:jiruhub/services/repository_link.dart';
import 'package:jiruhub/views/dialogs/extension_repositories.dart';
import 'package:jiruhub/services/achievements/medal_account.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/watch/video/watch_party_dialog.dart';
import 'package:window_manager/window_manager.dart';
import 'forum.dart';
import 'link_discord_guild.dart';
import 'profile_art.dart';
import 'social_panel.dart';
import 'shared_anime_card.dart';
import 'shared_extension_card.dart';
import 'welcome.dart';

class SocialBar extends StatefulWidget {
  const SocialBar({super.key, this.mobile = false});
  final bool mobile;
  @override
  State<SocialBar> createState() => SocialBarState();
}

class SocialBarState extends State<SocialBar> {
  final c = Community.shared;
  final desktop = DesktopRoom.shared;
  PartySession get room => desktop.session;
  StreamSubscription<EriLink>? _links;
  StreamSubscription<RepositoryLink>? _repositories;
  bool _showing = false;
  int _musicRequest = 0;
  final _pending = Queue<Future<void> Function()>();
  bool get es => JiruHubStorage.getSetting(SettingKey.language) == 'es';
  String t(String spanish, String english) => es ? spanish : english;
  Future<void> openRoom() => _open();

  @override
  void initState() {
    super.initState();
    if (widget.mobile) return; // Android restores the account in MainApp.
    _links = DesktopLinks.shared.links.listen((link) {
      _pending.add(() => _openLink(link));
      if (mounted) unawaited(_handlePending());
    });
    _repositories = DesktopLinks.shared.repositories.listen((link) {
      _pending.add(() => showExtensionRepositories(context, link: link));
      if (mounted) unawaited(_handlePending());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Restore existing accounts. Sign-in is requested only by social actions.
      if (mounted) unawaited(c.start());
    });
  }

  Future<void> _handlePending() async {
    if (_showing || _pending.isEmpty || !mounted) return;
    final open = _pending.removeFirst();
    _showing = true;
    try {
      if (!widget.mobile)
        try {
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      if (!mounted) return;
      await open();
    } finally {
      _showing = false;
      unawaited(_handlePending());
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _profile() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: ProfileArt(c.card, size: 38),
                title: Text(t('Mi perfil', 'My profile')),
                subtitle: Text(
                  t(
                    'Perfil social y personalización',
                    'Social profile and customization',
                  ),
                ),
                onTap: () => Navigator.pop(sheet, 'me'),
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(
                  c.provider == null
                      ? t('Conectar cuenta', 'Connect account')
                      : t('Cuentas vinculadas', 'Linked accounts'),
                ),
                subtitle: const Text(
                  'Google · Discord · AniList · AnimeThemes',
                ),
                onTap: () => Navigator.pop(sheet, 'account'),
              ),
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: Text(t('Perfiles y biblioteca', 'Profiles and library')),
                onTap: () => Navigator.pop(sheet, 'profiles'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'me') {
      await _panel(SocialPage.me);
    } else {
      await _push(
        SettingsPage(
          account: action == 'account',
          profiles: action == 'profiles',
        ),
      );
    }
  }

  Future<void> _openLink(EriLink link) async {
    switch (link.kind) {
      case EriDestination.discordGuild:
        final ticket = GuildTicket.parse(link.value);
        if (ticket != null) await linkDiscordGuild(context, ticket, es: es);
      case EriDestination.accounts:
        if (widget.mobile) return _push(const SettingsPage(account: true));
        router.go('/settings?section=account', extra: ++_musicRequest);
      case EriDestination.catalog:
        await openCatalogExtension(context, link.value, es: es);
      case EriDestination.room:
        await _room(link.value.isEmpty ? null : link.value);
      case EriDestination.music:
        if (link.musicId != null) {
          // Opening the same message again should reveal the song even
          // when the retained library has moved on to another gallery.
          if (widget.mobile)
            return _push(
              MusicLibraryPage(
                sharedTrack: link.musicId.toString(),
                sharedRequest: ++_musicRequest,
              ),
            );
          router.go('/music?track=${link.musicId}', extra: ++_musicRequest);
        }
      case EriDestination.post:
        await showForum(context, link: link, spanish: es);
      case EriDestination.anime:
        if (link is LocalFavoriteLink) {
          final row = link.local;
          if (SearchSourceAccess.canOpen(row.package, requireAvailable: true) &&
              DiscoverNavigation.detailLocation(row.package, row.url) != null) {
            await DetailPage.open(context, package: row.package, url: row.url);
            break;
          }
        }
        if (link.animeId != null) {
          await openSharedAnime(context, link, es: es);
          break;
        }
        if (widget.mobile) {
          Get.find<MainController>().searchMobile(
            link.value,
            type: ExtensionType.bangumi,
            mediaId: link.animeId,
          );
          return;
        }
        router.go(
          DiscoverNavigation.searchLocation(
            link.value,
            type: ExtensionType.bangumi,
            mediaId: link.animeId,
          ),
        );
      case EriDestination.friends:
      case EriDestination.friend:
        await _panel(
          SocialPage.friends,
          target: link.kind == EriDestination.friend ? link.value : null,
        );
    }
  }

  Future<void> _panel(SocialPage page, {String? target}) async {
    await c.waitForIdentity();
    if (!mounted) return;
    if (!c.linked) {
      if (!await welcome(context, es: es) || !mounted) return;
    }
    if (!mounted || !c.linked) return;
    final result = await showDialog<EriLink>(
      context: context,
      builder: (_) {
        final performance = HomePerformanceProfile.parse(
          JiruHubStorage.settings.get(SettingKey.homePerformanceProfile),
        );
        final panel = SocialPanel(
          community: c,
          es: es,
          initial: page,
          target: target,
          profileBlur: performance != HomePerformanceProfile.economy,
          medalSync: MedalAccount.shared.sync,
          showcaseStore: ShowcaseStore.onDevice(JiruHubStorage.settings),
        );
        return SameeriOverlayTheme(child: panel);
      },
    );
    if (result != null) _pending.add(() => _openLink(result));
  }

  Future<void> _room([String? invitation]) async {
    // Opening a card for the current room shows its controls, including
    // when the host taps an invitation they sent, without reconnecting.
    if (invitation != null && room.matchesInvitation(invitation)) {
      invitation = null;
    }
    final door = RoomLink.parse(invitation ?? '');
    var admitted = false;
    if (door != null) {
      if (room.lobby.link?.code == door.code) {
        invitation = null;
      } else {
        invitation = await requestRoomAccess(context, door, es: es);
        if (!mounted || invitation == null) return;
        admitted = true;
      }
    }
    // Keep the current room until after an approval and a confirmed switch.
    if (invitation != null && room.active) {
      final change = await showDialog<bool>(
        context: context,
        builder: (dialog) => SameeriOverlayTheme(
          child: AlertDialog(
            title: Text(t('¿Cambiar de sala?', 'Switch rooms?')),
            content: Text(
              room.following
                  ? t(
                      'Saldrás de tu sala actual.',
                      'You will leave your current room.',
                    )
                  : t(
                      'Tu sala actual terminará para todos.',
                      'Your current room will end for everyone.',
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('Cancelar', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(t('Cambiar', 'Switch')),
              ),
            ],
          ),
        ),
      );
      if (change != true || !mounted) return;
      await room.leave();
    }
    if (!mounted) return;
    if (admitted && invitation != null && room.canStart) {
      await room.join(invitation);
      if (!mounted || room.active) return;
      invitation = null;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => WatchPartyDialog(
        session: room,
        es: es,
        startJoining: true,
        invitation: invitation,
      ),
    );
  }

  Future<void> _open([SocialPage? page]) async {
    if (_showing) return;
    _showing = true;
    try {
      if (page == null) {
        await _room();
      } else if (widget.mobile && page == SocialPage.me) {
        await _profile();
      } else {
        await _panel(page);
      }
    } finally {
      _showing = false;
      unawaited(_handlePending());
    }
  }

  @override
  void dispose() {
    _links?.cancel();
    _repositories?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => StreamBuilder<void>(
      stream: room.changes,
      builder: (context, _) => ValueListenableBuilder<String?>(
        valueListenable: desktop.issue,
        builder: (context, issue, _) {
          final narrow = widget.mobile
              ? MediaQuery.sizeOf(context).width < 1100 ||
                    MediaQuery.textScalerOf(context).scale(14) > 16
              : MediaQuery.sizeOf(context).width < 780;
          final attention =
              room.active &&
              (issue != null ||
                  room.phase == PartyPhase.mismatch ||
                  room.phase == PartyPhase.reconnecting);
          final label = attention
              ? t('Revisar sala', 'Check room')
              : room.active
              ? room.holding
                    ? t(
                        'Esperando · ${room.waitingFor}',
                        'Waiting · ${room.waitingFor}',
                      )
                    : t('En sala · ${room.people}', 'Room · ${room.people}')
              : widget.mobile
              ? t('Crear o unirse a sala', 'Create or join room')
              : t('Unirse a sala', 'Join room');
          return CommunityActions(
            es: es,
            compact: narrow,
            card: c.card,
            activity: c.activityCount,
            messages: c.unread,
            requests: c.requests.length,
            active: room.active,
            warning: attention,
            label: label,
            open: _open,
          );
        },
      ),
    ),
  );
}

class CommunityActions extends StatelessWidget {
  const CommunityActions({
    super.key,
    required this.es,
    required this.compact,
    required this.card,
    required this.activity,
    required this.messages,
    required this.requests,
    required this.active,
    required this.warning,
    required this.label,
    required this.open,
    this.openForum,
  });
  final bool es, compact, active, warning;
  final int activity, messages, requests;
  final String label;
  final Map<String, dynamic> card;
  final void Function([SocialPage?]) open;
  final VoidCallback? openForum;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = warning ? Colors.amberAccent : scheme.primary;
    Widget action(SocialPage page, IconData icon, String title, int n) =>
        IconButton(
          tooltip: title,
          onPressed: () => open(page),
          icon: Badge.count(
            count: n,
            isLabelVisible: n > 0,
            backgroundColor: scheme.primary,
            textColor: scheme.onPrimary,
            child: Icon(icon, size: 21),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          IconButton(
            tooltip: label,
            color: color,
            onPressed: () => open(),
            icon: Icon(
              active ? Icons.groups_rounded : Icons.meeting_room_outlined,
            ),
          )
        else
          FilledButton.tonalIcon(
            onPressed: () => open(),
            style: FilledButton.styleFrom(
              foregroundColor: color,
              backgroundColor: color.withValues(alpha: .13),
              minimumSize: const Size(0, 36),
            ),
            icon: Icon(
              warning
                  ? Icons.sync_problem
                  : active
                  ? Icons.groups_rounded
                  : Icons.meeting_room_outlined,
              size: 19,
            ),
            label: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        if (!compact) const SizedBox(width: 10),
        if (openForum != null)
          IconButton(
            tooltip: es ? 'Comunidad' : 'Community',
            icon: const Icon(Icons.forum_outlined, size: 21),
            onPressed: openForum,
          ),
        action(
          SocialPage.friends,
          Icons.people_outline_rounded,
          es ? 'Amigos y solicitudes' : 'Friends and requests',
          requests,
        ),
        action(
          SocialPage.inbox,
          Icons.send_outlined,
          es ? 'Mensajes' : 'Messages',
          messages,
        ),
        action(
          SocialPage.alerts,
          Icons.notifications_none_rounded,
          es ? 'Notificaciones' : 'Notifications',
          activity,
        ),
        IconButton(
          tooltip: es ? 'Mi perfil' : 'My profile',
          onPressed: () => open(SocialPage.me),
          icon: ProfileArt(card, size: 32),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}
