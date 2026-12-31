import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'destination.dart';
import 'session.dart';

/// A single session belongs to the desktop shell. Episode controllers lend
/// it their decoder while mounted, so moving between series keeps the seat.
class DesktopRoom {
  static final shared = DesktopRoom();
  bool enabled = false;
  // Android uses a Navigator stack instead of the desktop GoRouter.
  void Function(PartyDestination? target)? mobileBrowse;
  Route<dynamic>? mobileDetail;
  PartyPlayer? _player;
  bool Function()? _prepared;
  PartyDestination? _watching;
  PartyDestination? _page = const PartyDestination.home();
  Object? _pageOwner;
  bool _detailReady = false;
  bool Function(PartyDestination)? _play;
  Future<void> Function()? _reload;
  Route<dynamic>? videoRoute;
  final issue = ValueNotifier<String?>(null);
  int _navigation = 0;

  late final session = PartySession(
    PartyPlayer(
      read: () => _player?.read(),
      completed: () => _player?.completed?.call() ?? false,
      select: (id) => _player?.select(id) ?? false,
      seek: (ms) async => _player?.seek(ms),
      play: () async => _player?.play(),
      pause: () async => _player?.pause(),
      rate: (rate) async => _player?.rate(rate),
      temporaryRate: (rate) => _player?.temporaryRate?.call(rate),
    ),
    location: () => _watching ?? _page,
    browse: _browse,
    prepared: () => _prepared?.call() == true,
    detailPrepared: (target) =>
        _detailReady && _pageOwner != null && target.samePage(_page),
  );

  // The guest receives explicit selections through the session only. Let a
  // host browse away to recover, but do not skip a pending detail barrier
  // by launching a player from the episode list or the resume button.
  bool get manualPlayBlocked =>
      enabled && session.active && (session.following || session.holding);

  void showDetail(
    Object owner,
    PartyDestination? detail,
    bool Function(PartyDestination) play, {
    required bool ready,
    bool failed = false,
    Future<void> Function()? reload,
  }) {
    if (!enabled) return;
    _pageOwner = owner;
    _page = detail;
    _detailReady = ready;
    _play = play;
    _reload = failed ? reload : null;
    if (!session.active) return;
    if (!session.following) {
      if (_player == null && videoRoute == null) {
        issue.value = detail == null || failed ? 'source' : null;
        unawaited(session.move(detail ?? const PartyDestination.home()));
      }
    } else if (session.destination?.samePage(detail) == true) {
      if (failed) issue.value = 'source';
      if (ready) {
        issue.value = null;
        launchIfReady();
      }
    }
    session.confirmDetail();
  }

  void hideDetail(Object owner) {
    if (!identical(owner, _pageOwner)) return;
    _play = null;
    _reload = null;
    _detailReady = false;
    _pageOwner = null;
    // A pushed detail may be popped without changing the shell's URI.
    // Let a replacement detail claim this slot before publishing Home.
    scheduleMicrotask(() {
      if (_pageOwner == null) home();
    });
  }

  void home() {
    if (!enabled || _player != null || videoRoute != null) return;
    _page = const PartyDestination.home();
    _detailReady = false;
    if (!session.following) issue.value = null;
    _pageOwner = null;
    _play = null;
    _reload = null;
    if (session.active && !session.following) unawaited(session.move(_page!));
  }

  void bind(PartyPlayer player, bool Function() ready) {
    _player = player;
    _prepared = ready;
  }

  void opening(PartyDestination? episode) {
    if (!enabled) return;
    _watching = episode;
    if (!session.active || session.following) return;
    if (episode == null) {
      // A non-catalogue stream must never be forwarded automatically.
      issue.value = 'unsupported';
      unawaited(session.move(const PartyDestination.home()));
      return;
    }
    issue.value = null;
    unawaited(session.move(episode, autoplay: true));
  }

  void detach(PartyPlayer player) {
    if (!identical(player, _player)) return;
    _player = null;
    _watching = null;
    _prepared = null;
    if (!session.active) return;
    if (!session.following) {
      unawaited(session.move(_page ?? const PartyDestination.home()));
    } else if (session.destination?.watching == true && !session.preparing) {
      // A guest who deliberately closes the player should not be dragged
      // back onto it by the next snapshot.
      unawaited(session.leave());
    }
  }

  void launchIfReady() {
    final target = session.destination;
    if (!session.following ||
        target == null ||
        !target.watching ||
        !target.samePage(_page) ||
        !_detailReady ||
        _player != null ||
        videoRoute != null) {
      return;
    }
    if (_play?.call(target) == true) issue.value = null;
  }

  bool _canOpen(PartyDestination target) {
    final runtime = ExtensionUtils.runtimes[target.package];
    return runtime != null &&
        runtime.extension.type == ExtensionType.bangumi &&
        !runtime.extension.nsfw &&
        SearchSourceAccess.canOpen(target.package, requireAvailable: true);
  }

  Future<void> _browse(PartyDestination? target) async {
    final epoch = ++_navigation;
    issue.value = null;
    if (target != null &&
        target.watching &&
        target.samePage(_watching) &&
        target.group == _watching?.group &&
        _player?.select(target.episode!) == true) {
      return;
    }

    final route = videoRoute;
    if (route != null && route.isActive) {
      // Remove just the episode and its controls. A settings form or an
      // unrelated modal in the root navigator must not be discarded.
      final navigator = route.navigator!;
      navigator.popUntil(
        (r) =>
            r == route ||
            !const {
              'eri/video-room',
              'eri/video-options',
            }.contains(r.settings.name),
      );
      if (route.isActive) navigator.removeRoute(route);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (epoch != _navigation || !enabled) return;
    if (target == null || target.home) {
      if (target == null && session.active) return;
      if (mobileBrowse != null) {
        mobileBrowse!(null);
        return;
      }
      router.go('/');
      return;
    }
    if (!session.following || target != session.destination) return;
    if (!_canOpen(target)) {
      issue.value = 'source';
      throw const FormatException('Unavailable room source');
    }
    if (target.samePage(_page) && _play != null) {
      launchIfReady();
    } else {
      if (mobileBrowse != null) {
        mobileBrowse!(target);
        return;
      }
      router.go(
        DiscoverNavigation.detailLocation(target.package, target.detail)!,
      );
    }
  }

  Future<void> retry() async {
    final target = session.destination;
    if (session.following && target != null) {
      try {
        final reload = _reload;
        if (target.samePage(_page) && !_detailReady && reload != null) {
          await reload();
        } else {
          await _browse(target);
        }
      } catch (_) {}
      session.confirmDetail();
    }
    session.resync();
  }
}
