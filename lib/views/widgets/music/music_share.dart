import 'package:flutter/material.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/community/forum_actions.dart';

/// Only the public theme ID and a short caption travel in a message. The
/// recipient's catalog looks up the media using its own permission settings.
EriLink? musicReference(AnimeTheme track) {
  if (track.spoiler || track.nsfw) return null;
  final caption = [track.title, ...track.artists].join(' · ');
  return EriLink.music(track.id, caption);
}

class MusicShareButton extends StatelessWidget {
  const MusicShareButton({super.key, required this.track, required this.es});
  final AnimeTheme track;
  final bool es;

  @override
  Widget build(BuildContext context) {
    final link = musicReference(track);
    if (link == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: es ? 'Compartir canción' : 'Share track',
      icon: const Icon(Icons.share_outlined, size: 20),
      onPressed: () => shareCommunityLink(context, Community.shared, link, es),
    );
  }
}

/// An anchored menu belongs to the visible tile. Pushing a popup route here
/// would hide the artwork and leave the popup on the retained tab navigator.
class MusicTrackMenu extends StatelessWidget {
  const MusicTrackMenu({
    super.key,
    required this.track,
    required this.es,
    required this.tooltip,
    required this.actions,
    this.horizontal = false,
  });

  final AnimeTheme track;
  final bool es, horizontal;
  final String tooltip;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      if (musicReference(track) case final link?)
        MenuItemButton(
          leadingIcon: const Icon(Icons.share_outlined, size: 18),
          onPressed: () =>
              shareCommunityLink(context, Community.shared, link, es),
          child: Text(es ? 'Compartir' : 'Share'),
        ),
      ...actions,
    ],
    builder: (_, menu, _) => IconButton(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      icon: horizontal
          ? const Icon(Icons.more_horiz_rounded, size: 19)
          : const Icon(Icons.more_vert_rounded),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}
