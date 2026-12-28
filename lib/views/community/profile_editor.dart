import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/community/anime_share.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'profile_art.dart';
import 'profile_identity.dart';
import 'text_limit.dart';

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({
    super.key,
    required this.es,
    required this.onSaved,
    this.suggestedAnime,
    this.appearance,
    required this.community,
  });
  final bool es;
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
  late final owner = c.code;
  late final name = TextEditingController(text: c.name);
  late final bio = TextEditingController(text: c.card['bio'] as String?);
  late final alias = TextEditingController(
    text: c.alias ?? _suggest(c.name ?? ''),
  );
  late final favorites = List<String>.from(
    c.card['favorites'] as List? ?? const [],
  );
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
    revision = c.card['revision'] as int? ?? 0;
    final link = widget.suggestedAnime;
    if (link != null) {
      final next = SharedAnime.appendToBio(bio.text, link);
      if (next != null) bio.text = next;
    }
    _library();
  }

  Future<void> _library() async {
    try {
      final list = await DatabaseService.getFavoritesByType(
        type: ExtensionType.bangumi,
        limit: 80,
      );
      if (mounted) {
        setState(
          () => library = list
              .map((f) => f.title.trim())
              .where((s) => s.isNotEmpty && s.runes.length <= 90)
              .toSet()
              .toList(),
        );
      }
    } catch (_) {
      /* Manual entry works with an empty or unavailable library. */
    }
  }

  @override
  void dispose() {
    name.dispose();
    bio.dispose();
    title.dispose();
    alias.dispose();
    super.dispose();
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
      if (mounted)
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
    } finally {
      if (mounted) setState(() => reading = false);
    }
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
            TextButton.icon(
              onPressed: reading ? null : () => _select(slot),
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: Text(t('Subir foto', 'Upload photo')),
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

  @override
  Widget build(BuildContext context) {
    final slug = alias.text.trim().toLowerCase();
    final valid = EriLink.validAlias(slug);
    final possible = library.where((item) => !favorites.contains(item)).take(8);
    return ExcludeFocus(
      excluding: saving,
      child: AbsorbPointer(
        absorbing: saving,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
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
                labelText: t('Alias para compartir', 'Shareable alias'),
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
                  final next = SharedAnime.appendToBio(value.text, link);
                  if (next == null) {
                    return Text(
                      t(
                        'Deja espacio para el enlace sin borrar tu biografía actual.',
                        'Make space for the link in your bio.',
                      ),
                    );
                  }
                  if (next == value.text.trim()) return const SizedBox.shrink();
                  return TextButton.icon(
                    icon: const Icon(Icons.add_link),
                    onPressed: () => bio.text = next,
                    label: Text(t('Añadir anime', 'Add anime')),
                  );
                },
              ),
            const SizedBox(height: 12),
            Text(
              t(
                'Animes favoritos · ${favorites.length}/8',
                'Favorite anime · ${favorites.length}/8',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final item in favorites)
                  InputChip(
                    label: Text(item, overflow: TextOverflow.ellipsis),
                    onDeleted: () => setState(() => favorites.remove(item)),
                  ),
              ],
            ),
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
                        label: Text(item, overflow: TextOverflow.ellipsis),
                        onPressed: () => _add(item, suggestion: true),
                      ),
                  ],
                ),
              ],
            ],
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: discoverable,
              onChanged: (v) => setState(() => discoverable = v),
              title: Text(t('Mostrar mi red de amigos', 'Show my friends')),
              subtitle: Text(
                t(
                  'Solo aparecen amistades que también activaron esta opción.',
                  'Only friends who also enabled this option are shown.',
                ),
              ),
            ),
            Text(
              t(
                'Quien tenga tu enlace en Eri podrá ver tu perfil y los títulos que elegiste.',
                'Anyone with your link in Eri can see your profile and selected titles.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (issue != null || c.problem != null)
              Text(
                issue ?? contactProblem(c.problem, widget.es),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: reading || c.busy ? null : _save,
              icon: const Icon(Icons.check_rounded),
              label: Text(t('Guardar perfil', 'Save profile')),
            ),
          ],
        ),
      ),
    );
  }
}
