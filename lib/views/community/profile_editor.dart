import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/views/achievements/showcase.dart';
import 'package:jiruhub/services/community/anime_share.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'profile_art.dart';
import 'profile_banner_gallery.dart';
import 'profile_banner_studio.dart';
import 'profile_identity.dart';
import 'text_limit.dart';

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({
    super.key,
    required this.es,
    required this.onSaved,
    this.suggestedAnime,
    this.appearance,
    this.initialCover,
    this.favoritesOnly = false,
    this.medalBook,
    this.coverBook,
    this.blur = true,
    this.bannerCatalog = const AniListBannerCatalog(),
    required this.community,
  });
  final bool es, blur, favoritesOnly;
  final Uint8List? initialCover;
  final MedalBook? medalBook, coverBook;
  final BannerCatalog bannerCatalog;
  final Community community;
  final VoidCallback onSaved;
  final EriLink? suggestedAnime;
  final ({ProfileShowcase collection, ProfileLook look})? appearance;
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  Community get c => widget.community;
  String t(String es, String en) => widget.es ? es : en;
  late final String? owner;
  final _scroll = ScrollController();
  late final StreamSubscription<bool> _permissions;
  late final name = TextEditingController(text: c.name);
  late final bio = TextEditingController(text: c.card['bio'] as String?);
  late final alias = TextEditingController(
    text: c.alias ?? _suggest(c.name ?? ''),
  );
  late final favorites = List<String>.from(
    c.card['favorites'] as List? ?? const [],
  );
  late final Map<String, int> releaseIds;
  final _libraryIds = <String, int>{};
  late bool discoverable = c.card['discoverable'] == true;
  final title = TextEditingController();
  final presets = <String, String>{};
  final photos = <String, Uint8List>{};
  String? issue;
  bool reading = false, saving = false;
  late final int revision;
  List<String> library = const [];
  String _suggest(String value) {
    final candidate = value
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9_]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return EriLink.validAlias(candidate) ? candidate : '';
  }

  @override
  void initState() {
    super.initState();
    owner = c.code;
    // Bind the initial reference order to the same revision as the form.
    releaseIds = profileFavoriteIds(favorites, c.card['favoriteIds']);
    if (widget.initialCover case final cover?) photos['cover'] = cover;
    revision = c.card['revision'] as int? ?? 0;
    final link = widget.suggestedAnime;
    if (link != null) {
      final next = SharedAnime.appendToBio(bio.text, link);
      if (next != null) bio.text = next;
    }
    _library();
    _permissions = widget.bannerCatalog.permissions.listen((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _library() async {
    try {
      final list = await widget.bannerCatalog.library();
      if (!mounted || owner != c.code) return;
      final labels = list
          .map((f) => f.title.trim())
          .where((s) => s.isNotEmpty && s.runes.length <= 90)
          .toSet();
      for (final label in labels) {
        final ids = list
            .where((f) => f.title.trim() == label)
            .map((f) => f.releaseId)
            .toSet();
        if (ids.length == 1 &&
            ids.first != null &&
            ids.first! > 0 &&
            ids.first! <= 99999999) {
          _libraryIds[label] = ids.first!;
          if (favorites.contains(label)) {
            releaseIds.putIfAbsent(label, () => ids.first!);
          }
        }
      }
      setState(() => library = labels.toList());
    } catch (_) {
      /* Manual entry works with an empty or unavailable library. */
    }
  }

  @override
  void dispose() {
    _permissions.cancel();
    _scroll.dispose();
    name.dispose();
    bio.dispose();
    title.dispose();
    alias.dispose();
    super.dispose();
  }

  Future<void> _banner() async {
    if (reading || saving || owner != c.code) return;
    FocusScope.of(context).unfocus();
    final bytes = await chooseProfileBanner(
      context,
      community: c,
      es: widget.es,
      card: {
        ...c.card,
        ...presets,
        'name': name.text.trim(),
        'alias': alias.text.trim(),
      },
      favorites: List.of(favorites),
      releaseIds: releaseIds,
      catalog: widget.bannerCatalog,
      look: widget.appearance?.look,
      blur: widget.blur,
      avatar: photos['avatar'],
      draft: photos['cover'],
      book: widget.coverBook ?? widget.medalBook,
    );
    if (bytes == null || !mounted || owner != c.code) return;
    setState(() {
      issue = null;
      photos['cover'] = bytes;
      presets.remove('cover');
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _select(String slot) async {
    if (reading) return;
    setState(() {
      reading = true;
      issue = null;
    });
    try {
      final bytes = await pickProfilePicture(slot == 'avatar');
      if (bytes != null && mounted) {
        setState(() {
          photos[slot] = bytes;
          presets.remove(slot);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => issue = switch (e is FormatException ? e.message : null) {
            'pixels' => t(
              'Reduce la resolución a 40 megapíxeles o menos.',
              'Resize the image to 40 megapixels or less.',
            ),
            'aspect' => t(
              'Recorta la foto. Un lado supera los 4096 píxeles al ajustarla.',
              'Crop the image. A side exceeds 4096 pixels after resizing.',
            ),
            'output' => t(
              'El PNG resultante es demasiado grande. Prueba otra foto.',
              'The resulting PNG is too large. Try another picture.',
            ),
            'size' => t(
              'El archivo supera los 12 MB.',
              'The file exceeds 12 MB.',
            ),
            _ => t(
              'No se pudo leer la imagen. Elige un JPG, PNG o WebP válido.',
              'Cannot read this image. Choose a valid JPG, PNG or WebP.',
            ),
          },
        );
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Future<void> _pickAnime([String? existing]) async {
    if (saving || !widget.bannerCatalog.enabled) return;
    final typed = title.text.trim();
    final match = await pickFavoriteAnime(
      context,
      widget.bannerCatalog,
      es: widget.es,
      title: existing ?? (typed.isEmpty ? null : typed),
    );
    if (match == null || !mounted || owner != c.code) return;
    final label =
        existing ?? String.fromCharCodes(match.title.runes.take(90)).trim();
    if (releaseIds.entries.any((e) => e.value == match.id && e.key != label)) {
      setState(
        () => issue = t(
          'Este anime ya está en tus favoritos.',
          'Already in your favorites.',
        ),
      );
      return;
    }
    if (existing == null && !_add(label)) return;
    setState(() {
      issue = null;
      releaseIds[label] = match.id;
    });
  }

  bool _add(String item, {bool suggestion = false}) {
    item = item.trim();
    if (saving || item.isEmpty) return false;
    if (item.runes.length > 90 ||
        favorites.length >= 8 ||
        favorites.any((v) => v.toLowerCase() == item.toLowerCase())) {
      setState(
        () => issue = t(
          'Revisa el título. Se admiten 8 favoritos distintos de hasta 90 caracteres.',
          'Check the title. Add up to 8 different favorites of 90 characters each.',
        ),
      );
      return false;
    }
    setState(() {
      issue = null;
      favorites.add(item);
      if (_libraryIds.containsKey(item)) {
        releaseIds[item] = _libraryIds[item]!;
      }
      if (!suggestion) title.clear();
    });
    return true;
  }

  Future<void> _save() async {
    if (c.code != owner || c.busy || reading || saving) return;
    if (title.text.trim().isNotEmpty && !_add(title.text)) return;
    final slug = alias.text.trim().toLowerCase();
    if (!LocalProfile.validName(name.text) || !EriLink.validAlias(slug)) {
      setState(
        () => issue = t(
          'Revisa tu nombre y el alias del enlace.',
          'Check your name and link alias.',
        ),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      issue = null;
      saving = true;
    });
    final saved = await c.act('edit', {
      'name': name.text.trim(),
      'bio': bio.text.trim(),
      'alias': slug,
      'favorites': List.of(favorites),
      if (favorites.any(releaseIds.containsKey))
        'favoriteIds': [for (final label in favorites) releaseIds[label]],
      'revision': revision,
      'discoverable': discoverable,
      ...presets,
      for (final entry in photos.entries)
        entry.key: 'png:${base64Encode(entry.value)}',
    });
    if (mounted) setState(() => saving = false);
    if (mounted && saved && owner == c.code) widget.onSaved();
  }

  Widget _choices(String slot) {
    final avatar = slot == 'avatar';
    final length = avatar ? 6 : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                avatar ? t('Avatar', 'Avatar') : t('Portada', 'Cover'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Flexible(
              flex: 3,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: ValueKey('profile-edit-$slot'),
                  onPressed: reading
                      ? null
                      : avatar
                      ? () => _select(slot)
                      : _banner,
                  icon: Icon(
                    avatar
                        ? Icons.file_upload_outlined
                        : Icons.collections_outlined,
                    size: 18,
                  ),
                  label: Text(
                    avatar
                        ? t('Subir foto', 'Upload photo')
                        : t('Explorar banners', 'Explore banners'),
                  ),
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            for (int n = 0; n < length; n++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final key = avatar ? 'a$n' : 'c$n';
                    final selected =
                        !photos.containsKey(slot) &&
                        (presets[slot] ?? c.card[slot]) == key;
                    return Padding(
                      padding: const EdgeInsets.all(3),
                      child: Semantics(
                        selected: selected,
                        button: true,
                        label: avatar
                            ? t('Avatar ${n + 1}', 'Avatar ${n + 1}')
                            : t('Portada ${n + 1}', 'Cover ${n + 1}'),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(avatar ? 56 : 12),
                          onTap: () => setState(() {
                            presets[slot] = key;
                            photos.remove(slot);
                          }),
                          child: AspectRatio(
                            aspectRatio: avatar ? 1 : 2.4,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  avatar ? 56 : 12,
                                ),
                                border: Border.all(
                                  color: selected
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  avatar ? 56 : 8,
                                ),
                                child: ProfileArt({slot: key}, cover: !avatar),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ],
    );
  }

  void _move(int from, int to) {
    if (from == to || saving) return;
    setState(() => favorites.insert(to, favorites.removeAt(from)));
  }

  Widget _favoriteOrder() {
    final accent = Theme.of(context).colorScheme.primary;
    final online = widget.bannerCatalog.enabled;
    return ReorderableListView.builder(
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: 6),
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      buildDefaultDragHandles: false,
      onReorderItem: _move,
      itemCount: favorites.length,
      itemBuilder: (context, i) {
        final item = favorites[i];
        final linked = releaseIds.containsKey(item);
        final linkHint = linked
            ? t('Cambiar ficha de $item', 'Change $item details')
            : t('Vincular ficha de $item', 'Link $item details');
        return Padding(
          key: ValueKey('favorite-order-$item'),
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Material(
            color: Colors.white.withValues(alpha: .055),
            borderRadius: BorderRadius.circular(12),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: i,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Tooltip(
                      message: t('Arrastra para ordenar', 'Drag to reorder'),
                      child: const SizedBox.square(
                        dimension: 40,
                        child: Icon(Icons.drag_indicator_rounded, size: 18),
                      ),
                    ),
                  ),
                ),
                Text(
                  '${i + 1}'.padLeft(2, '0'),
                  style: TextStyle(
                    color: accent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (online)
                  IconButton(
                    tooltip: linkHint,
                    onPressed: () => _pickAnime(item),
                    icon: Icon(
                      linked ? Icons.link_rounded : Icons.add_link_rounded,
                      color: linked ? accent : null,
                      size: 19,
                    ),
                  ),
                PopupMenuButton<int>(
                  tooltip: t('Opciones de $item', 'Options for $item'),
                  onSelected: (index) {
                    if (index >= 0) {
                      _move(i, index);
                    } else {
                      setState(() {
                        favorites.remove(item);
                        releaseIds.remove(item);
                        issue = null;
                      });
                    }
                  },
                  itemBuilder: (_) => [
                    if (i > 1)
                      PopupMenuItem(
                        value: 0,
                        child: Text(t('Poner primero', 'Move to first')),
                      ),
                    if (i > 0)
                      PopupMenuItem(
                        value: i - 1,
                        child: Text(t('Subir', 'Move up')),
                      ),
                    if (i < favorites.length - 1)
                      PopupMenuItem(
                        value: i + 1,
                        child: Text(t('Bajar', 'Move down')),
                      ),
                    PopupMenuItem(
                      value: -1,
                      child: Text(
                        t('Quitar de favoritos', 'Remove from favorites'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final slug = alias.text.trim().toLowerCase();
    final valid = EriLink.validAlias(slug);
    final possible = library.where((item) => !favorites.contains(item)).take(8);
    final save = FilledButton.icon(
      onPressed: reading || c.busy ? null : _save,
      icon: const Icon(Icons.check_rounded),
      label: Text(t('Guardar perfil', 'Save profile')),
    );
    final error = issue == null && c.problem == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              issue ?? contactProblem(c.problem, widget.es),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          );
    final pinned =
        (photos.containsKey('cover') || widget.favoritesOnly) &&
        MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom >
            480;
    return ExcludeFocus(
      excluding: saving,
      child: AbsorbPointer(
        absorbing: saving,
        child: Column(
          mainAxisSize: widget.favoritesOnly
              ? MainAxisSize.min
              : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              fit: widget.favoritesOnly ? FlexFit.loose : FlexFit.tight,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!widget.favoritesOnly) ...[
                      if (widget.appearance case final appearance?)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: ValueListenableBuilder(
                            valueListenable: name,
                            builder: (context, value, _) => ProfileIdentity(
                              es: widget.es,
                              card: {
                                ...c.card,
                                ...presets,
                                'name': value.text.trim(),
                                'alias': slug.isEmpty ? null : slug,
                              },
                              collection: appearance.collection,
                              look: appearance.look,
                              preview: true,
                              avatarPreview: photos['avatar'],
                              coverPreview: photos['cover'],
                            ),
                          ),
                        )
                      else
                        ProfileHeader(
                          {...c.card, ...presets},
                          avatar: photos['avatar'],
                          cover: photos['cover'],
                        ),
                      _choices('avatar'),
                      _choices('cover'),
                      OutlinedButton.icon(
                        onPressed: reading
                            ? null
                            : () async {
                                final cover = await openMedalShowcase(
                                  context,
                                  es: widget.es,
                                  book: widget.medalBook,
                                  pickCover: true,
                                );
                                if (!mounted ||
                                    cover == null ||
                                    owner != c.code) {
                                  return;
                                }
                                setState(() {
                                  presets.remove('cover');
                                  photos['cover'] = cover;
                                });
                                if (_scroll.hasClients) _scroll.jumpTo(0);
                              },
                        icon: const Icon(Icons.emoji_events_outlined, size: 18),
                        label: Text(
                          t(
                            'Elegir portada de logros',
                            'Choose achievement cover',
                          ),
                        ),
                      ),
                      if (reading) const LinearProgressIndicator(),
                      const SizedBox(height: 16),
                      TextField(
                        controller: name,
                        maxLength: 32,
                        enabled: !saving,
                        inputFormatters: const [CodePointLimit(32)],
                        buildCounter: codePointCounter(name),
                        decoration: InputDecoration(
                          labelText: t('Nombre visible', 'Display name'),
                        ),
                      ),
                      TextField(
                        controller: alias,
                        enabled: !saving,
                        maxLength: 24,
                        onChanged: (_) => setState(() {}),
                        autocorrect: false,
                        decoration: InputDecoration(
                          prefixText: '@',
                          labelText: t(
                            'Alias para compartir',
                            'Shareable alias',
                          ),
                          helperMaxLines: 2,
                          helperText: valid
                              ? EriLink.friendUrl(slug, owner!)
                              : t(
                                  'Usa de 3 a 24 letras sin acentos, números o guion bajo.',
                                  'Use 3–24 letters, numbers or underscores. Start with a letter or number.',
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: bio,
                        autofocus: widget.suggestedAnime != null,
                        maxLength: 200,
                        enabled: !saving,
                        inputFormatters: const [CodePointLimit(200)],
                        buildCounter: codePointCounter(bio),
                        minLines: 2,
                        maxLines: 4,
                        decoration: InputDecoration(
                          labelText: t('Biografía', 'Bio'),
                          hintText: t(
                            '¿Qué serie recomiendas siempre?',
                            'What show do you always recommend?',
                          ),
                        ),
                      ),
                      if (widget.suggestedAnime case final link?)
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: bio,
                          builder: (context, value, _) {
                            final next = SharedAnime.appendToBio(
                              value.text,
                              link,
                            );
                            if (next == null) {
                              return Text(
                                t(
                                  'Deja espacio para el enlace sin borrar tu biografía actual.',
                                  'Make space for the link in your bio.',
                                ),
                              );
                            }
                            if (next == value.text.trim()) {
                              return const SizedBox.shrink();
                            }
                            return TextButton.icon(
                              icon: const Icon(Icons.add_link),
                              onPressed: () => bio.text = next,
                              label: Text(t('Añadir anime', 'Add anime')),
                            );
                          },
                        ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      widget.favoritesOnly
                          ? t(
                              'Orden de los pósteres · ${favorites.length}/8',
                              'Poster order · ${favorites.length}/8',
                            )
                          : t(
                              'Animes favoritos · ${favorites.length}/8',
                              'Favorite anime · ${favorites.length}/8',
                            ),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (favorites.isNotEmpty) _favoriteOrder(),
                    if (favorites.length < 8 || title.text.isNotEmpty) ...[
                      TextField(
                        controller: title,
                        maxLength: 90,
                        enabled: !saving,
                        inputFormatters: const [CodePointLimit(90)],
                        buildCounter: codePointCounter(title),
                        onSubmitted: _add,
                        decoration: InputDecoration(
                          hintText: t('Añadir título', 'Add a title'),
                          suffixIcon: IconButton(
                            tooltip: t('Añadir', 'Add'),
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () => _add(title.text),
                          ),
                        ),
                      ),
                      if (widget.bannerCatalog.enabled)
                        OutlinedButton.icon(
                          key: const Key('profile-find-favorite'),
                          icon: const Icon(Icons.search_rounded, size: 20),
                          label: Text(
                            t(
                              'Buscar anime con póster',
                              'Find anime with poster',
                            ),
                          ),
                          onPressed: _pickAnime,
                        ),
                      if (possible.isNotEmpty && favorites.length < 8) ...[
                        Text(
                          t('De tu biblioteca', 'From your library'),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final item in possible)
                              ActionChip(
                                avatar: const Icon(Icons.add, size: 14),
                                label: Text(
                                  item,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onPressed: () => _add(item, suggestion: true),
                              ),
                          ],
                        ),
                      ],
                    ],
                    if (!widget.favoritesOnly)
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: discoverable,
                        onChanged: (v) => setState(() => discoverable = v),
                        title: Text(
                          t('Mostrar mi red de amigos', 'Show my friends'),
                        ),
                        subtitle: Text(
                          t(
                            'Solo aparecen amistades que también activaron esta opción.',
                            'Only friends who also enabled this option are shown.',
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      t(
                        'Quien tenga tu enlace en Eri podrá ver tu perfil, tus favoritos y las fichas vinculadas.',
                        'Anyone with your Eri link can see your profile, favorites and linked anime.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (!pinned) ...[?error, const SizedBox(height: 18), save],
                  ],
                ),
              ),
            ),
            if (pinned)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [?error, save],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
