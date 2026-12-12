import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/detail_work_navigation.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

class DetailPersonPage extends StatefulWidget {
  const DetailPersonPage({super.key, required this.id, this.cast});

  final int id;
  final TMDBCast? cast;

  @override
  State<DetailPersonPage> createState() => _DetailPersonPageState();
}

class _DetailPersonPageState extends State<DetailPersonPage>
    with ArtworkPalette<DetailPersonPage> {
  late Future<DetailPerson> _person = TmdbApi.getPerson(widget.id);
  bool _opening = false;

  Future<void> _open(DetailWork work) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await openDetailWork(context, work);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = HomePerformanceProfile.parse(
      JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
    );
    return FutureBuilder<DetailPerson>(
      future: _person,
      builder: (context, snapshot) {
        final person = snapshot.data;
        final name = person?.name.isNotEmpty == true
            ? person!.name
            : widget.cast?.name ?? 'detail.cast'.i18n;
        final portrait =
            person?.headshot ?? DetailWork.image(widget.cast?.profilePath);
        final works = [...?person?.works]
          ..sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
        useArtwork(
          profile == HomePerformanceProfile.economy
              ? null
              : DiscoverArtworkColors.key(portrait, null),
          identity: 'person:${widget.id}',
          scope: context,
        );
        final accent = colors.accent;
        return Theme(
          data: colors.materialTheme(Theme.of(context)),
          child: Material(
            color: colors.background,
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: BackButton(
                        color: Colors.white,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
                  sliver: SliverToBoxAdapter(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color.lerp(colors.surface, accent, .12)!, colors.surface],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      padding: const EdgeInsets.all(22),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final mobile = constraints.maxWidth < 520;
                          final photo = ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: SizedBox(
                              width: mobile ? 115 : 168,
                              height: mobile ? 155 : 224,
                              child: Cover(
                                alt: name,
                                url: portrait,
                                headers: null,
                                noText: true,
                                thumbnail: true,
                                onThumbnailDecoded: sampleArtwork,
                                paletteRequest: paletteRevision,
                              ),
                            ),
                          );
                          final information = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                    ),
                              ),
                              if (widget.cast?.character.isNotEmpty == true)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    widget.cast!.character,
                                    style: TextStyle(color: accent),
                                  ),
                                ),
                              if (person != null &&
                                  (person.born.isNotEmpty ||
                                      person.birthplace.isNotEmpty))
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(
                                    [person.born, person.birthplace]
                                        .where((part) => part.isNotEmpty)
                                        .join(' · '),
                                    style: const TextStyle(
                                      color: Color(0xFFCBD5DC),
                                    ),
                                  ),
                                ),
                              if (person?.biography.isNotEmpty == true)
                                Padding(
                                  padding: const EdgeInsets.only(top: 14),
                                  child: Text(
                                    person!.biography,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      height: 1.55,
                                    ),
                                  ),
                                ),
                            ],
                          );
                          return mobile
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    photo,
                                    const SizedBox(height: 16),
                                    information,
                                  ],
                                )
                              : Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    photo,
                                    const SizedBox(width: 26),
                                    Expanded(child: information),
                                  ],
                                );
                        },
                      ),
                    ),
                  ),
                ),
                if (snapshot.connectionState == ConnectionState.waiting ||
                    _opening)
                  const SliverToBoxAdapter(child: LinearProgressIndicator()),
                if (snapshot.hasError)
                  SliverToBoxAdapter(
                    child: Center(
                      child: TextButton.icon(
                        onPressed: () => setState(
                          () => _person = TmdbApi.getPerson(widget.id),
                        ),
                        icon: const Icon(Icons.refresh),
                        label: Text('search.retry'.i18n),
                      ),
                    ),
                  ),
                if (person != null)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        'detail.filmography'.i18n,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                if (person != null && works.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        'detail.no-filmography'.i18n,
                        style: const TextStyle(color: Color(0xFFCBD5DC)),
                      ),
                    ),
                  ),
                if (works.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 185,
                            mainAxisSpacing: 14,
                            crossAxisSpacing: 14,
                            childAspectRatio: 1 / 1.54,
                          ),
                      itemCount: works.length,
                      itemBuilder: (context, index) {
                        final work = works[index];
                        return MediaPoster(
                          title: work.title,
                          subtitle: [
                            if (work.year != null) '${work.year}',
                            if (work.caption.isNotEmpty) work.caption,
                          ].join(' · '),
                          cover: work.poster,
                          headers: null,
                          onTap: () => _open(work),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
