import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'eri_wordmark.dart';
import 'guide_topics.dart';

class EriShortcuts extends StatelessWidget {
  const EriShortcuts({
    super.key,
    required this.searchFocus,
    required this.onGuide,
    required this.onDiscover,
    required this.child,
  });
  final FocusNode searchFocus;
  final VoidCallback onGuide, onDiscover;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.f1): onGuide,
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
        if (searchFocus.context == null || !searchFocus.canRequestFocus) {
          onDiscover();
        } else {
          searchFocus.requestFocus();
        }
      },
    },
    child: Focus(autofocus: true, skipTraversal: true, child: child),
  );
}

/// Keep the drag area separate from search, navigation and window controls.
class DesktopToolbar extends StatelessWidget {
  const DesktopToolbar({
    super.key,
    required this.onSearch,
    required this.searchFocus,
    required this.social,
    required this.actions,
    required this.caption,
    required this.onGuide,
    this.onBack,
    this.toggleRail,
    this.expanded = false,
  });
  final ValueChanged<String> onSearch;
  final FocusNode searchFocus;
  final Widget actions, social, caption;
  final VoidCallback onGuide;
  final VoidCallback? onBack, toggleRail;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    final primary = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Material(
          type: MaterialType.transparency,
          child: Container(
            height: 62,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x7021202c), Color(0x8c0a0912)],
              ),
              border: Border(bottom: BorderSide(color: Color(0x32ffffff))),
            ),
            child: Row(
              children: [
                if (toggleRail != null) ...[
                  const SizedBox(width: 10),
                  IconButton(
                    tooltip: expanded
                        ? (es ? 'Contraer menú' : 'Collapse menu')
                        : (es ? 'Expandir menú' : 'Expand menu'),
                    onPressed: toggleRail,
                    icon: const Icon(Icons.menu_rounded, size: 22),
                  ),
                ],
                if (onBack != null)
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded, size: 22),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final showSearch = box.maxWidth > 428;
                      return Row(
                        children: [
                          if (box.maxWidth >= 100)
                            SizedBox(
                              width: showSearch && expanded ? 154 : 100,
                              child: const DragToMoveArea(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: EdgeInsets.only(left: 13),
                                    child: EriWordmark(),
                                  ),
                                ),
                              ),
                            ),
                          if (showSearch)
                            Flexible(
                              flex: 5,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 396,
                                ),
                                child: SizedBox(
                                  height: 39,
                                  child: TextField(
                                    focusNode: searchFocus,
                                    textInputAction: TextInputAction.search,
                                    onSubmitted: (q) {
                                      searchFocus.unfocus();
                                      onSearch(q.trim());
                                    },
                                    onTapOutside: (_) => searchFocus.unfocus(),
                                    maxLines: 1,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: es
                                          ? 'Buscar anime, manga o novelas'
                                          : 'Search anime, manga or novels',
                                      hintStyle: const TextStyle(
                                        color: Color(0xffc5c6d5),
                                        fontSize: 13.5,
                                      ),
                                      prefixIcon: const Icon(
                                        Icons.search_rounded,
                                        color: Color(0xffc1c7df),
                                        size: 20,
                                      ),
                                      suffixIcon:
                                          box.maxWidth > 610 &&
                                              MediaQuery.textScalerOf(
                                                    context,
                                                  ).scale(14) <
                                                  16
                                          ? const Padding(
                                              padding: EdgeInsets.only(
                                                right: 11,
                                              ),
                                              child: Center(
                                                widthFactor: 1,
                                                child: Text(
                                                  'Ctrl K',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Color(0xffaeb6d2),
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : null,
                                      isDense: true,
                                      filled: true,
                                      fillColor: const Color(0x15ffffff),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            vertical: 10,
                                            horizontal: 10,
                                          ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(13),
                                        borderSide: const BorderSide(
                                          color: Color(0x38ffffff),
                                        ),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(13),
                                        borderSide: BorderSide(color: primary),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const Expanded(
                            child: DragToMoveArea(child: SizedBox.expand()),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                if (width > 1010 &&
                    MediaQuery.textScalerOf(context).scale(14) < 18)
                  Tooltip(
                    message: es ? 'Guía de Eri · F1' : 'Eri guide · F1',
                    child: TextButton.icon(
                      onPressed: onGuide,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xffdae0f6),
                      ),
                      icon: const Icon(Icons.help_outline_rounded, size: 19),
                      label: Text(es ? 'Ayuda' : 'Help'),
                    ),
                  )
                else
                  IconButton(
                    tooltip: es ? 'Guía de Eri · F1' : 'Eri guide · F1',
                    onPressed: onGuide,
                    icon: const Icon(Icons.help_outline_rounded, size: 20),
                  ),
                FlexibleToolbarGroup(
                  width: width,
                  actions: actions,
                  social: social,
                ),
                SizedBox(width: 138, height: 56, child: caption),
              ],
            ),
          ),
        );
      },
    );
  }
}

class FlexibleToolbarGroup extends StatelessWidget {
  const FlexibleToolbarGroup({
    super.key,
    required this.width,
    required this.actions,
    required this.social,
  });
  final double width;
  final Widget actions, social;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: (width - (width < 800 ? 280 : 465)).clamp(0.0, 560.0),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(mainAxisSize: MainAxisSize.min, children: [actions, social]),
    ),
  );
}
