import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';

import 'profile_glass.dart';

void showActivitySettings(BuildContext context, Community community, bool es) {
  final owner = community.code;
  if (owner == null) return;
  showDialog<void>(
    context: context,
    builder: (_) =>
        _ActivitySettings(community: community, es: es, owner: owner),
  );
}

/// Only an open friend's profile needs a remote poll. The owner's caption
/// comes directly from playback, including when sharing is turned off.
class ProfileNowPlaying extends StatefulWidget {
  const ProfileNowPlaying({
    super.key,
    required this.community,
    required this.code,
    required this.es,
    required this.mine,
  });
  final Community community;
  final String code;
  final bool es, mine;

  @override
  State<ProfileNowPlaying> createState() => _ProfileNowPlayingState();
}

class _ProfileNowPlayingState extends State<ProfileNowPlaying>
    with WidgetsBindingObserver {
  Timer? _next, _expiry;
  int _version = 0;
  ActivityItem? _remote;
  ProfileActivity get activity => widget.community.activity;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void initState() {
    super.initState();
    if (!widget.mine) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _read();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _read();
    } else {
      _cancel();
      if (_remote != null) setState(() => _remote = null);
    }
  }

  void _cancel() {
    ++_version;
    _next?.cancel();
    _expiry?.cancel();
  }

  @override
  void dispose() {
    if (!widget.mine) WidgetsBinding.instance.removeObserver(this);
    _cancel();
    super.dispose();
  }

  Future<void> _read() async {
    if (!mounted || widget.mine) return;
    _next?.cancel();
    final version = ++_version;
    if (ModalRoute.isCurrentOf(context) == true) {
      final elapsed = Stopwatch()..start();
      try {
        final fresh = await activity.read(widget.code);
        if (!mounted || version != _version) return;
        _expiry?.cancel();
        final remaining = Duration(seconds: fresh?.ttl ?? 0) - elapsed.elapsed;
        setState(() => _remote = remaining.isNegative ? null : fresh?.item);
        if (_remote != null) {
          _expiry = Timer(remaining, () {
            if (mounted) setState(() => _remote = null);
          });
        }
      } catch (_) {
        // Never show a stale title on failure or after permissions change.
        if (mounted && version == _version) setState(() => _remote = null);
      }
    }
    if (mounted && version == _version) {
      _next = Timer(const Duration(seconds: 12), _read);
    }
  }

  void _settings() =>
      showActivitySettings(context, widget.community, widget.es);

  Widget _card(ActivityItem item) {
    final music = item.kind == ActivityKind.music;
    final tint = music ? const Color(0xffc5afff) : const Color(0xff78e2cb);
    final label = music
        ? t('Escuchando', 'Listening to')
        : t('Viendo', 'Watching');
    final detail = [
      if (music && item.artist != null) item.artist!,
      if (item.season != null) '${widget.es ? "T" : "S"}${item.season}',
      if (item.episode != null) 'Ep. ${item.episode}',
    ].join(' · ');
    final link = item.link;
    final status = activity.shared
        ? t('Amigos', 'Friends')
        : activity.unavailable
        ? t('Sin compartir', 'Not shared')
        : t('Solo tú', 'Only you');
    final caption = detail.isEmpty ? label : '$label · $detail';
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: GlassTile(
        key: const Key('profile-now-playing'),
        tint: tint,
        radius: 13,
        padding: const EdgeInsets.fromLTRB(9, 6, 5, 6),
        onTap: link == null
            ? (widget.mine ? _settings : null)
            : () => Navigator.pop(context, link),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tint.withValues(alpha: .12),
                shape: music ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: music ? null : BorderRadius.circular(9),
              ),
              child: SizedBox.square(
                dimension: 34,
                child: Icon(
                  music ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                  color: tint,
                  size: 23,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Tooltip(
                message: [item.title, caption].join('\n'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tint,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.mine)
              IconButton(
                key: const Key('profile-activity-settings'),
                tooltip: t('Mi actividad · $status', 'My activity · $status'),
                onPressed: _settings,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  activity.shared
                      ? Icons.people_alt_outlined
                      : activity.unavailable
                      ? Icons.cloud_off_outlined
                      : Icons.lock_outline_rounded,
                  size: 17,
                  color: profileMuted,
                ),
              )
            else if (link != null)
              const Icon(
                Icons.chevron_right_rounded,
                color: profileMuted,
                size: 18,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.mine) {
      return _remote == null ? const SizedBox.shrink() : _card(_remote!);
    }
    return ListenableBuilder(
      listenable: activity,
      builder: (_, _) {
        final item = activity.current;
        if (item != null) return _card(item);
        return Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('profile-activity-settings'),
            icon: const Icon(Icons.graphic_eq_rounded, size: 18),
            label: Text(t('Mi actividad', 'My activity')),
            onPressed: _settings,
            style: TextButton.styleFrom(
              foregroundColor: profileMuted,
              textStyle: const TextStyle(fontSize: 13),
              minimumSize: const Size(40, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        );
      },
    );
  }
}

class _ActivitySettings extends StatefulWidget {
  const _ActivitySettings({
    required this.community,
    required this.owner,
    required this.es,
  });
  final Community community;
  final String owner;
  final bool es;

  @override
  State<_ActivitySettings> createState() => _ActivitySettingsState();
}

class _ActivitySettingsState extends State<_ActivitySettings> {
  Community get c => widget.community;
  String t(String es, String en) => widget.es ? es : en;
  bool failed = false;

  Future<void> _save(Future<bool> change) async {
    final success = await change;
    if (mounted) setState(() => failed = !success);
  }

  @override
  Widget build(BuildContext context) {
    final a = c.activity;
    return ProfileGlass(
      width: 466,
      height: 580,
      blur: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([c, a]),
        builder: (context, _) {
          if (widget.owner != c.code) return const CloseButton();
          final online = c.visible;
          final busy = c.busy || a.saving;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('Mi actividad', 'My activity'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const CloseButton(),
                  ],
                ),
                Text(
                  t(
                    'Tú siempre ves lo que reproduces. Elige qué pueden ver tus amigos en tu perfil desde este equipo.',
                    'You always see your playback. Choose what friends can see on your profile from this device.',
                  ),
                  style: const TextStyle(color: profileMuted),
                ),
                const SizedBox(height: 10),
                SwitchListTile.adaptive(
                  key: const Key('activity-visible'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('Mostrarme en línea', 'Show me online')),
                  subtitle: Text(
                    t('Ajuste general de tu cuenta', 'Account-wide setting'),
                  ),
                  value: online,
                  onChanged: busy
                      ? null
                      : (v) => _save(c.act('visible', {'show': v})),
                ),
                const Divider(color: Colors.white12),
                for (final kind in ActivityKind.values)
                  SwitchListTile.adaptive(
                    key: ValueKey('share-${kind.name}'),
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(
                      kind == ActivityKind.music
                          ? Icons.headphones_rounded
                          : Icons.live_tv_rounded,
                    ),
                    title: Text(
                      kind == ActivityKind.music
                          ? t('Música', 'Music')
                          : 'Anime',
                    ),
                    subtitle: Text(
                      kind == ActivityKind.music
                          ? t('Canción y artista', 'Song and artist')
                          : t(
                              'Título, temporada y episodio',
                              'Title, season and episode',
                            ),
                    ),
                    value: a.allowed(kind),
                    onChanged: busy || (!online && !a.allowed(kind))
                        ? null
                        : (v) => _save(a.setAllowed(kind, v)),
                  ),
                const SizedBox(height: 8),
                if (!online)
                  Text(
                    t(
                      'Activa «Mostrarme en línea» para compartir actividad.',
                      'Enable “Show me online” to share activity.',
                    ),
                  ),
                if (failed || a.unavailable)
                  Text(
                    failed
                        ? t(
                            'No se pudo guardar. Vuelve a intentarlo.',
                            'Could not save. Try again.',
                          )
                        : t(
                            'No se pudo compartir la actividad.',
                            'Could not share activity.',
                          ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  t(
                    'Incluye descargas compatibles. Al pausar o cerrar se retira el estado. Si se pierde la conexión, caduca en un minuto. Eri no guarda un historial de actividad compartida.',
                    'Includes supported downloads. Pausing or closing clears the status. It expires after one minute if disconnected. Eri keeps no shared activity history.',
                  ),
                  style: const TextStyle(fontSize: 12, color: profileMuted),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
