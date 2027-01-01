import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'desktop_toolbar.dart';
import 'eri_guide.dart';
import 'eri_wordmark.dart';
import 'mobile_navigation.dart';
import 'neon_background.dart';

class MobileDetailActions {
  const MobileDetailActions({
    required this.back,
    required this.web,
    required this.items,
  });
  final VoidCallback back;
  final VoidCallback? web;
  final List<PopupMenuEntry<VoidCallback>> items;
}

/// Same navigation hierarchy as desktop, with touch controls and Android routes.
class EriMobileFrame extends StatefulWidget {
  const EriMobileFrame({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onSearch,
    required this.onGuide,
    required this.onAdd,
    required this.rail,
    this.social,
    this.detail,
    this.windowCaption = const bool.fromEnvironment('ERI_BLUESTACKS'),
    required this.child,
  });
  // BlueStacks supplies a separate caption above the Flutter window.
  final bool windowCaption;
  final int selected;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onSearch;
  final VoidCallback onGuide, onAdd;
  final Widget Function(bool expanded) rail;
  final Widget? social;
  final MobileDetailActions? detail;
  final Widget child;

  @override
  State<EriMobileFrame> createState() => _EriMobileFrameState();
}

class _EriMobileFrameState extends State<EriMobileFrame> {
  final _focus = FocusNode();
  final _query = TextEditingController();
  bool? _expanded;
  bool _searching = false;

  void _submit(String value) {
    _query.clear();
    if (_searching) setState(() => _searching = false);
    widget.onSearch(value.trim());
  }

  @override
  void dispose() {
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  Widget _toolbar(double width, bool es, bool canExpand, bool expanded) {
    final detail = widget.detail;
    final space = width - (detail == null ? 0 : 40);
    final small = space < 400;
    final inline = space >= 454;
    final separate = space >= 540;
    final web = es ? 'Abrir web de la fuente' : 'Open source website';
    final showHelp = separate && (detail == null || width >= 610);
    final showWeb = detail != null && width >= 550 && detail.web != null;
    final target = width < 360 && detail != null
        ? 36.0
        : width < 640
        ? 40.0
        : 48.0;
    final search = es ? 'Buscar' : 'Search';
    final help = es ? 'Guía de Eri' : 'Eri guide';
    final add = es ? 'Agregar fuente' : 'Add source';
    if (_searching && !inline) {
      return Row(children: [
        IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            _focus.unfocus();
            setState(() => _searching = false);
          },
        ),
        Expanded(child: EriToolbarSearch(
          controller: _query, searchFocus: _focus, onSearch: _submit,
        )),
        const SizedBox(width: 10),
      ]);
    }
    final logo = SizedBox(width: small ? 60 : 80, child: const EriWordmark());
    Widget menu({Widget? child}) => PopupMenuButton<VoidCallback>(
      tooltip: es ? 'Opciones' : 'Options',
      onSelected: (action) => action(),
      icon: child == null
          ? Icon(detail == null ? Icons.more_vert : Icons.more_horiz)
          : null,
      itemBuilder: (_) => [
        if (detail != null) ...detail.items,
        if (detail != null && !showWeb && detail.web != null)
          PopupMenuItem(value: detail.web, child: Text(web)),
        PopupMenuItem(value: widget.onAdd, child: Text(add)),
        if (!showHelp) PopupMenuItem(value: widget.onGuide, child: Text(help)),
      ],
      child: child,
    );
    final tiny = space < 380;
    final logoWidth = (space - 262).clamp(40.0, 82.0).toDouble();
    final side = width < 380 ? 6.0 : 12.0;
    final buttons =
        (detail != null ? 1 : 0) +
        (canExpand ? 1 : 0) +
        (showHelp ? 1 : 0) +
        (showWeb ? 1 : 0) +
        (tiny ? 0 : 1) +
        (inline ? 0 : 1);
    final reserved =
        side +
        (tiny
            ? logoWidth
            : small
            ? 64
            : 92) +
        buttons * target +
        (inline ? 92 : 0);
    return Row(
      children: [
        if (detail != null)
          IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: detail.back,
            icon: const Icon(Icons.arrow_back_rounded, size: 22),
          ),
        if (canExpand)
          IconButton(
            tooltip: expanded
                ? (es ? 'Contraer menú' : 'Collapse menu')
                : (es ? 'Expandir menú' : 'Expand menu'),
            icon: const Icon(Icons.menu_rounded, size: 22),
            onPressed: () => setState(() => _expanded = !expanded),
          ),
        if (tiny)
          menu(
            child: SizedBox(
              width: logoWidth,
              height: 44,
              child: const Row(
                children: [
                  Expanded(child: EriWordmark()),
                  Icon(Icons.arrow_drop_down, size: 14),
                ],
              ),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.only(right: small ? 4 : 12),
            child: logo,
          ),
        if (inline)
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 396),
                child: EriToolbarSearch(
                  controller: _query,
                  searchFocus: _focus,
                  compact: width < 820,
                  onSearch: _submit,
                ),
              ),
            ),
          )
        else ...[
          const Spacer(),
          IconButton(
            tooltip: search,
            icon: const Icon(Icons.search_rounded),
            onPressed: () {
              setState(() => _searching = true);
              _focus.requestFocus();
            },
          ),
        ],
        if (showHelp)
          IconButton(
            tooltip: help,
            onPressed: widget.onGuide,
            icon: const Icon(Icons.help_outline_rounded, size: 21),
          ),
        if (showWeb)
          IconButton(
            tooltip: web,
            onPressed: detail.web,
            icon: const Icon(Icons.public, size: 21),
          ),
        if (separate && detail == null)
          IconButton(
            tooltip: add,
            onPressed: widget.onAdd,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 21),
          )
        else if (!tiny)
          SizedBox(width: target, child: menu()),
        if (widget.social != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (width - reserved).clamp(0.0, 560.0).toDouble(),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: widget.social!,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final black = theme.scaffoldBackgroundColor == Colors.black;
    final es = eriSpanish(context);
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final width = size.width - safe.horizontal;
    final top = widget.windowCaption ? 0.0 : safe.top;
    final wide = width >= 640;
    final canExpand = widget.detail == null && width >= 750;
    final expanded = canExpand && (_expanded ?? width >= 750);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final compact = (size.height < 340 && widget.social == null) || keyboard;

    final glass = dark ? colors.surface.withValues(alpha: .66) : colors.surface;
    final border = dark ? Colors.white12 : colors.outlineVariant;
    final iconStyle = dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    final frameTheme = theme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: theme.appBarTheme.copyWith(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: iconStyle,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: glass,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        indicatorColor: colors.primary.withValues(alpha: .18),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurfaceVariant,
            size: 23,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ),
    );
    final content = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!compact || _focus.hasFocus)
              DecoratedBox(
                key: const ValueKey('eri-top-bar'),
                decoration: dark
                    ? eriToolbarDecoration
                    : eriToolbarDecoration.copyWith(
                        color: const Color(0xff292833),
                      ),
                child: Padding(
                  padding: EdgeInsets.only(
                    top: top,
                    left: width < 380 ? 4 : 10,
                    right: 2,
                  ),
                  child: SizedBox(
                    height: size.height < 430 ? 48 : (wide ? 62 : 56),
                    child: Theme(
                      data: theme.copyWith(
                        iconTheme: const IconThemeData(
                          color: Color(0xffdae0f6),
                        ),
                        iconButtonTheme: IconButtonThemeData(
                          style: IconButton.styleFrom(
                            foregroundColor: const Color(0xffdae0f6),
                            minimumSize: Size.square(
                              width < 360 && widget.detail != null
                                  ? 36
                                  : width < 640
                                  ? 40
                                  : 48,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.all(4),
                          ),
                        ),
                      ),
                      child: _toolbar(width, es, canExpand, expanded),
                    ),
                  ),
                ),
              )
            else
              SizedBox(height: top),
            Expanded(
              key: const ValueKey('workspace'),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide && widget.detail == null)
                    ColoredBox(
                      color: dark
                          ? Colors.transparent
                          : const Color(0xff191b31),
                      child: widget.rail(expanded),
                    ),
                  Expanded(key: const ValueKey('content'), child: widget.child),
                ],
              ),
            ),
            if (!wide && !keyboard && widget.detail == null)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: border)),
                ),
                child: EriMobileNavigation(
                  selected: widget.selected,
                  onSelect: widget.onSelect,
                  onGuide: widget.onGuide,
                ),
              ),
          ],
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: iconStyle.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: theme.scaffoldBackgroundColor,
      ),
      child: EriShortcuts(
        searchFocus: _focus,
        onGuide: widget.onGuide,
        onDiscover: () => widget.onSelect(1),
        child: Scaffold(
          drawer: wide || widget.detail != null ? null : Drawer(
            width: (width * .8).clamp(216.0, 300.0),
            backgroundColor: dark ? colors.surface : const Color(0xff191b31),
            child: SafeArea(child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 10, 8),
                  child: Row(children: [
                    const SizedBox(width: 84, child: EriWordmark()),
                    const Spacer(),
                    Builder(builder: (drawer) => IconButton(
                      tooltip: es ? 'Guía de Eri' : 'Eri guide',
                      color: Colors.white,
                      icon: const Icon(Icons.help_outline_rounded),
                      onPressed: () {
                        Scaffold.of(drawer).closeDrawer();
                        widget.onGuide();
                      },
                    )),
                  ]),
                ),
                const Divider(height: 1, color: Colors.white12),
                Expanded(child: widget.rail(true)),
              ],
            )),
          ),
          body: Theme(
            data: frameTheme,
            child: black
                ? content
                : NeonBackground(light: !dark, child: content),
          ),
        ),
      ),
    );
  }
}
