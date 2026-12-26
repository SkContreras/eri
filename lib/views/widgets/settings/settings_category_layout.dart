import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

class SettingsCategory {
  const SettingsCategory(
    this.id,
    this.title,
    this.icon,
    this.buildSections, {
    this.group = '',
    this.description = '',
    this.keywords = '',
    this.children = const [],
  });

  final String id, title, group, description, keywords;
  final IconData icon;
  final List<Widget> Function() buildSections;
  final List<SettingsCategory> children;

  // Search labels only. Opening a page can start work (downloads, indexes).
  bool matches(List<String> words, {String parent = ''}) {
    final text = _fold('$parent $title $description $keywords');
    return words.every(text.contains);
  }
}

String _fold(String value) => value
    .toLowerCase()
    .trim()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll(RegExp('[úü]'), 'u')
    .replaceAll('ñ', 'n');

class SettingsCategoryLayout extends StatefulWidget {
  const SettingsCategoryLayout({
    super.key,
    required this.title,
    this.description = '',
    required this.categories,
    this.initialCategory,
    this.searchHint,
    this.noResults = '',
  });
  final String title, description, noResults;
  final String? initialCategory;
  final String? searchHint;
  final List<SettingsCategory> categories;

  @override
  State<SettingsCategoryLayout> createState() => _SettingsCategoryLayoutState();
}

class _SettingsCategoryLayoutState extends State<SettingsCategoryLayout> {
  final _storage = PageStorageBucket();
  final _search = TextEditingController();
  final _contentFocus = FocusNode(skipTraversal: true);
  late String? _selected = widget.initialCategory;

  @override
  void dispose() {
    _contentFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _select(String id) {
    // Keep Escape scoped to Settings after the tapped link leaves the tree.
    _contentFocus.requestFocus();
    setState(() {
      _selected = id;
      _search.clear();
    });
  }

  Widget _field() {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      key: const ValueKey('settings-search'),
      controller: _search,
      maxLines: 1,
      autocorrect: false,
      textInputAction: TextInputAction.search,
      style: Theme.of(context).textTheme.bodyMedium,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) {
        if (_search.text.trim().isEmpty) return;
        final first = _matches().firstOrNull;
        if (first != null) _select(first.id);
      },
      decoration: InputDecoration(
        hintText: widget.searchHint,
        isDense: true,
        hintStyle: TextStyle(color: colors.onSurfaceVariant),
        filled: true,
        fillColor: colors.surfaceContainer.withValues(alpha: .75),
        prefixIcon: const Icon(Icons.search_rounded, size: 21),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                onPressed: () => setState(_search.clear),
                icon: const Icon(Icons.close_rounded, size: 19),
              ),
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
        border: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(12),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.primary),
        ),
      ),
    );
  }

  Iterable<SettingsCategory> _matches() sync* {
    final words = _fold(_search.text).split(RegExp(r'\s+'));
    for (final item in widget.categories) {
      if (item.matches(words)) yield item;
      for (final child in item.children) {
        if (child.matches(words, parent: item.title)) yield child;
      }
    }
  }

  Widget _navigation(SettingsCategory selected) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final items = widget.categories;
    return ListView(
      key: const PageStorageKey('settings-navigation'),
      primary: false,
      padding: const EdgeInsets.fromLTRB(0, 0, 16, 20),
      children: [
        SectionHeading(widget.title),
        if (widget.description.isNotEmpty)
          Text(widget.description, style: theme.textTheme.bodySmall),
        if (widget.searchHint != null) ...[
          const SizedBox(height: 18),
          _field(),
        ],
        for (final (i, item) in items.indexed) ...[
          if (item.group.isNotEmpty &&
              (i == 0 || items[i - 1].group != item.group))
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 22, 8, 8),
              child: Text(
                item.group.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: _NavigationButton(
              key: ValueKey('settings-nav-${item.id}'),
              item: item,
              selected: item.id == selected.id && _search.text.trim().isEmpty,
              onTap: () => _select(item.id),
            ),
          ),
        ],
      ],
    );
  }

  Widget _compactHeader(SettingsCategory selected) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.searchHint != null)
            _field()
          else
            SectionHeading(widget.title, compact: true),
          if (_search.text.trim().isEmpty) ...[
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('settings-category-selector'),
                    value: selected.id,
                    isExpanded: true,
                    itemHeight: null,
                    borderRadius: BorderRadius.circular(14),
                    dropdownColor: colors.surface,
                    icon: Icon(
                      Icons.expand_more_rounded,
                      color: colors.primary,
                    ),
                    items: [
                      for (final item in widget.categories)
                        DropdownMenuItem(
                          value: item.id,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                Icon(
                                  item.icon,
                                  size: 20,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    onChanged: (id) {
                      if (id != null) _select(id);
                    },
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? _parentTitle(SettingsCategory item) {
    for (final category in widget.categories) {
      if (category.children.contains(item)) return category.title;
    }
    return null;
  }

  Widget _link(SettingsCategory item, {bool searching = false}) {
    final path = searching ? _parentTitle(item) : null;
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Material(
      key: ValueKey('settings-open-${item.id}'),
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(15),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Icon(item.icon, color: colors.primary),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (path != null)
              Text(
                path,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            Text(
              item.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        subtitle: item.description.isEmpty
            ? null
            : Text(
                item.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _select(item.id),
      ),
    );
  }

  Widget _body(SettingsCategory parent, SettingsCategory current, bool wide) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final searching = _search.text.trim().isNotEmpty;
    final destinations = searching ? _matches().toList() : current.children;
    final nested = parent.id != current.id;
    final padding = wide ? 30.0 : 16.0;
    return PageStorage(
      bucket: _storage,
      child: ListView(
        key: searching
            ? ValueKey(('settings-results', _search.text))
            : PageStorageKey('settings-category-${current.id}'),
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(padding, wide ? 0 : 10, padding, 32),
        children: [
          if (!searching) ...[
            if (nested)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('settings-parent'),
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  onPressed: () => _select(parent.id),
                  label: Text(parent.title),
                ),
              ),
            if (wide || nested)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Semantics(
                  header: true,
                  child: Text(
                    current.title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.4,
                    ),
                  ),
                ),
              ),
            if (!nested && current.description.isNotEmpty && wide)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  current.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            for (final section in current.buildSections())
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: section,
              ),
          ] else if (destinations.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(widget.noResults, style: theme.textTheme.bodyLarge),
            ),
          for (final item in destinations)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _link(item, searching: searching),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.categories;
    if (items.isEmpty) return const SizedBox.shrink();
    final parent =
        items
            .where(
              (item) =>
                  item.id == _selected ||
                  item.children.any((c) => c.id == _selected),
            )
            .firstOrNull ??
        items.first;
    final current =
        parent.children.where((c) => c.id == _selected).firstOrNull ?? parent;
    final colors = Theme.of(context).colorScheme;
    final canGoBack = current.id != parent.id || _search.text.isNotEmpty;
    void back() => _select(_search.text.isNotEmpty ? current.id : parent.id);
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && canGoBack) back();
      },
      child: CallbackShortcuts(
        bindings: {
          if (canGoBack) const SingleActivator(LogicalKeyboardKey.escape): back,
        },
        child: Focus(
          focusNode: _contentFocus,
          skipTraversal: true,
          child: Material(
            type: MaterialType.transparency,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1240),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide =
                        box.maxWidth >= 880 &&
                        MediaQuery.textScalerOf(context).scale(14) <= 23;
                    if (!wide) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _compactHeader(parent),
                          Expanded(child: _body(parent, current, false)),
                        ],
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(24, 26, 0, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 270, child: _navigation(parent)),
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: colors.outlineVariant.withValues(alpha: .55),
                          ),
                          Expanded(child: _body(parent, current, true)),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationButton extends StatelessWidget {
  const _NavigationButton({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });
  final SettingsCategory item;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: .13)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              child: Row(
                children: [
                  Icon(item.icon, size: 21, color: foreground),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Text(
                      item.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: selected ? foreground : colors.onSurface,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (item.children.isNotEmpty)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: foreground,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.icon,
    this.androidIcon,
    this.leading,
    required this.title,
    this.subTitle = '',
    required this.content,
  });
  final IconData? icon, androidIcon;
  final Widget? leading;
  final String title, subTitle;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final iconData = theme.platform == TargetPlatform.android
        ? (androidIcon ?? icon)
        : (icon ?? androidIcon);
    final small = MediaQuery.sizeOf(context).width < 560;
    final inset = small ? 14.0 : 20.0;
    return Material(
      color: colors.surfaceContainer.withValues(alpha: .94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .38)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset, inset, inset, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (leading != null || iconData != null) ...[
                  Container(
                    height: 36,
                    width: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .11),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child:
                        leading ??
                        Icon(iconData, size: 21, color: colors.primary),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (subTitle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            subTitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 4),
              child: Divider(
                height: 1,
                color: colors.outlineVariant.withValues(alpha: .48),
              ),
            ),
            content,
          ],
        ),
      ),
    );
  }
}
