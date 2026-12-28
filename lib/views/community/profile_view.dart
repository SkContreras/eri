import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/profiles/vault.dart';

import '../achievements/experience_sheet.dart';
import 'profile_glass.dart';
import 'profile_identity.dart';
import 'showcase_view.dart';

/// The parent keys this view by account and target. A normal roster poll can
/// refresh the inventory without losing a draft or the current scroll position.
class ProfileView extends StatefulWidget {
  const ProfileView({
    super.key,
    required this.card,
    required this.mine,
    required this.es,
    required this.actions,
    required this.sections,
    required this.loading,
    required this.refresh,
    required this.blur,
    this.back,
    this.changeCover,
    this.collection,
    this.achievements,
    this.verified,
    this.online,
    this.notice,
    this.store,
    this.bio,
    this.recommendations,
  });
  final Json card;
  final bool mine, es, loading, blur;
  final bool? online;
  final VoidCallback? back, refresh, changeCover;
  final Widget actions, sections;
  final Widget? achievements, verified;
  final ProfileShowcase? collection;
  final Widget? notice, bio, recommendations;
  final ShowcaseStore? store;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  final _scroll = ScrollController();
  late ProfileShowcase _data =
      widget.collection ?? ProfileShowcase.parse(widget.card['showcase']);
  ShowcaseStore? get _store => widget.mine ? widget.store : null;
  String get _owner => widget.card['code'] as String;
  late ProfileLook _look = _data.resolve(_store?.readLocal?.call(_owner));
  ProfileLook? _draft;
  bool _saving = false;
  bool _failure = false;
  double _previousOffset = 0;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void didUpdateWidget(ProfileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.card['showcase'], widget.card['showcase']) ||
        oldWidget.collection != widget.collection ||
        oldWidget.store != widget.store) {
      _data =
          widget.collection ?? ProfileShowcase.parse(widget.card['showcase']);
      _look = _data.resolve(_store?.readLocal?.call(_owner));
      if (_draft != null) _draft = _data.resolve(_draft!.toJson());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _experience() async {
    final source = _data;
    final xp = source.experience;
    if (!widget.mine || xp == null) return;
    final reward = await showExperience(
      context,
      xp: xp,
      verified: source.verifiedXp,
      es: widget.es,
      preview: _store != null,
      blur: widget.blur,
    );
    if (!mounted ||
        reward == null ||
        _store == null ||
        source.verifiedXp != _data.verifiedXp) {
      return;
    }
    final item = _data.items[reward.id];
    if (item == null) return;
    _open();
    if (!_look.includes(item)) setState(() => _draft = _look.toggle(item));
  }

  void _open() {
    _previousOffset = _scroll.hasClients ? _scroll.offset : 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _draft = _look);
  }

  void _close() {
    if (_saving) return;
    setState(() {
      _failure = false;
      _draft = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _draft != null) return;
      _scroll.jumpTo(
        _previousOffset.clamp(0, _scroll.position.maxScrollExtent),
      );
    });
  }

  Future<void> _save() async {
    final store = _store;
    final selection = _draft;
    if (_saving || selection == null || store == null) return;
    setState(() {
      _saving = true;
      _failure = false;
    });
    try {
      await store.save(_owner, selection.toJson());
      if (!mounted) return;
      _look = _data.resolve(selection.toJson());
      _saving = false;
      _close();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failure = true;
        });
      }
    }
  }

  Widget _toolbar(bool editing) {
    final canEdit = _store != null;
    final title = editing
        ? (canEdit
              ? t('Personalizar perfil', 'Customize profile')
              : t(
                  'Colección · ${_data.items.length}',
                  'Collection · ${_data.items.length}',
                ))
        : (widget.mine ? t('Mi perfil', 'My profile') : t('Perfil', 'Profile'));
    Widget control(String tooltip, IconData icon, VoidCallback? action) =>
        IconButton(
          tooltip: tooltip,
          onPressed: action,
          icon: Icon(icon, size: 21),
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: const Color(0x780e0e1c),
            disabledForegroundColor: Colors.white54,
            side: const BorderSide(color: Color(0x36ffffff)),
          ),
        );
    return ListenableBuilder(
      listenable: _scroll,
      builder: (context, child) {
        final scrolled = !editing && _scroll.hasClients
            ? (_scroll.offset / 64).clamp(0.0, 1.0)
            : 0.0;
        // At the top the pennant behind the toolbar is still tappable.
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !editing && scrolled < .1,
                child: ColoredBox(
                  color: profileInk.withValues(
                    alpha: editing ? .97 : .97 * scrolled,
                  ),
                ),
              ),
            ),
            child!,
          ],
        );
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 13, 8),
        child: Row(
          children: [
            if (widget.back != null || editing) ...[
              control(
                t('Volver', 'Back'),
                Icons.arrow_back_rounded,
                _saving
                    ? null
                    : editing
                    ? _close
                    : widget.back,
              ),
              const SizedBox(width: 8),
            ] else
              const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 10)],
                ),
              ),
            ),
            if (!editing) ...[
              if (_look.worn.containsKey(ShowcaseKind.banner))
                SizedBox(
                  width: MediaQuery.sizeOf(context).width < 484 ? 65 : 100,
                ),
              control(
                t('Actualizar', 'Refresh'),
                Icons.refresh_rounded,
                widget.refresh,
              ),
              const SizedBox(width: 5),
            ],
            control(
              t('Cerrar', 'Close'),
              Icons.close_rounded,
              _saving ? null : () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_saving) const LinearProgressIndicator(minHeight: 2),
        if (_failure)
          Text(
            t(
              'No se pudo guardar. Inténtalo de nuevo.',
              'Could not save. Please try again.',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 6,
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_store?.readLocal != null)
              Text(
                t(
                  'Solo visible en este dispositivo.',
                  'Only visible on this device.',
                ),
                style: const TextStyle(fontSize: 12, color: profileMuted),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _saving ? null : _close,
                  child: Text(t('Cancelar', 'Cancel')),
                ),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(t('Guardar cambios', 'Save changes')),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  );

  Widget _identity(
    BuildContext context,
    ProfileLook look, {
    bool preview = false,
  }) => ProfileIdentity(
    card: widget.card,
    es: widget.es,
    collection: _data,
    look: look,
    online: widget.online,
    preview: preview,
    inspect: (item) => showProfileItem(context, item, widget.es),
    changeCover: !preview && widget.mine ? widget.changeCover : null,
    actions: preview ? null : widget.actions,
    bio: preview ? null : widget.bio,
  );

  Widget _summary(BuildContext context, double gutter) {
    final canEdit = _store != null;
    final hasProgress = _data.level != null || _data.stats.isNotEmpty;
    final showShelf = canEdit || _look.pins.isNotEmpty;
    final showCollection = canEdit || _data.items.isNotEmpty;
    final dense = shortProfile(context);
    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          shrinkWrap: true,
          slivers: [
            SliverToBoxAdapter(child: _identity(context, _look)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                dense ? 10 : 14,
                gutter,
                dense ? 10 : 18,
              ),
              sliver: SliverList.list(
                children: [
                  if (widget.notice != null) widget.notice!,
                  if (hasProgress)
                    ProfileProgress(
                      _data,
                      es: widget.es,
                      onExperience: widget.mine && _data.experience != null
                          ? _experience
                          : null,
                    ),
                  if (showShelf || showCollection) ...[
                    if (hasProgress) SizedBox(height: dense ? 11 : 14),
                    ProfileHeading(
                      Icons.emoji_events_outlined,
                      t('Vitrina', 'Showcase'),
                      trailing: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        children: [
                          ?widget.achievements,
                          if (showCollection)
                            TextButton.icon(
                              onPressed: _open,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(36, 36),
                              ),
                              icon: Icon(
                                canEdit
                                    ? Icons.tune_rounded
                                    : Icons.grid_view_rounded,
                                size: 17,
                              ),
                              label: Text(
                                canEdit
                                    ? t('Personalizar', 'Customize')
                                    : t('Ver colección', 'Collection'),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (showShelf)
                      ProfileShelf(es: widget.es, data: _data, look: _look),
                  ],
                  ?widget.verified,
                  if (widget.recommendations != null) widget.recommendations!,
                  if (showShelf || hasProgress)
                    SizedBox(height: dense ? 11 : 17),
                  widget.sections,
                ],
              ),
            ),
          ],
        ),
        Positioned(top: 0, left: 0, right: 0, child: _toolbar(false)),
        if (widget.loading)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  Widget _collection(
    BuildContext context,
    ProfileLook look,
    Color automatic,
    bool wide,
  ) {
    final canEdit = _store != null;
    void change(ProfileLook next) {
      if (!mounted || _draft == null || _saving) return;
      setState(() => _draft = _data.resolve(next.toJson()));
    }

    final catalog = ProfileCollection(
      es: widget.es,
      data: _data,
      look: look,
      change: canEdit ? change : null,
      gutter: wide ? 22 : 16,
    );
    if (!canEdit) return CustomScrollView(slivers: [catalog]);
    final preview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _identity(context, look, preview: true),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ProfileColors(
                es: widget.es,
                look: look,
                automatic: automatic,
                change: change,
              ),
              const SizedBox(height: 20),
              ProfileHeading(
                Icons.emoji_events_outlined,
                t('Vitrina', 'Showcase'),
                trailing: Text(
                  '${look.pins.length} / ${ProfileLook.maxPins}',
                  style: const TextStyle(fontSize: 13, color: profileMuted),
                ),
              ),
              ProfileShelf(
                es: widget.es,
                data: _data,
                look: look,
                change: change,
              ),
              if (look.pins.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  t(
                    'Arrastra para ordenar o pulsa una insignia para moverla o quitarla.',
                    'Drag to reorder or select an item to move or remove it.',
                  ),
                  style: const TextStyle(color: profileMuted, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    if (!wide || _data.items.isEmpty) {
      return CustomScrollView(
        shrinkWrap: _data.items.isEmpty,
        slivers: [
          SliverToBoxAdapter(child: preview),
          if (_data.items.isNotEmpty) catalog,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SingleChildScrollView(primary: false, child: preview)),
        const VerticalDivider(width: 1, color: Colors.white12),
        Expanded(child: CustomScrollView(slivers: [catalog])),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final automatic = Theme.of(context).colorScheme.primary;
    final draft = _draft;
    return ProfileGlass(
      accent: (draft ?? _look).accent,
      blur: widget.blur,
      child: PopScope(
        canPop: draft == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && draft != null) _close();
        },
        child: LayoutBuilder(
          builder: (context, box) {
            if (draft == null) {
              return _summary(context, box.maxWidth < 460 ? 16 : 26);
            }
            final wide =
                box.maxWidth >= 740 &&
                MediaQuery.textScalerOf(context).scale(14) <= 19;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _toolbar(true),
                const Divider(height: 1, color: Colors.white12),
                Flexible(
                  child: AbsorbPointer(
                    absorbing: _saving,
                    child: _collection(context, draft, automatic, wide),
                  ),
                ),
                if (_store != null) ...[
                  const Divider(height: 1, color: Colors.white12),
                  _footer(),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
