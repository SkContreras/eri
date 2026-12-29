part of 'watch_party_dialog.dart';

class _PartyPanel extends StatelessWidget {
  const _PartyPanel({
    required this.es,
    required this.body,
    required this.actions,
  });
  final bool es;
  final List<Widget> body, actions;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 460 || size.height < 500;
    final pad = compact ? 14.0 : 24.0;
    const edge = BorderRadius.all(Radius.circular(24));
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    final text = theme.textTheme;
    final accent = palette.primary;
    final surface = palette.surface;
    final appearance = theme.copyWith(
      chipTheme: theme.chipTheme.copyWith(
        backgroundColor: palette.surfaceContainer,
        side: BorderSide(color: accent.withValues(alpha: .24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(68, 42),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.onSurface,
          minimumSize: const Size(68, 42),
          backgroundColor: accent.withValues(alpha: .045),
          side: BorderSide(color: accent.withValues(alpha: .34)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Color.lerp(surface, Colors.black, .23),
        hintStyle: TextStyle(color: palette.onSurfaceVariant, fontSize: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent.withValues(alpha: .36)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
    );
    return Theme(
      data: appearance,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        elevation: 0,
        backgroundColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: edge),
        child: Container(
          width: 538,
          padding: const EdgeInsets.all(1.25),
          decoration: BoxDecoration(
            borderRadius: edge,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                accent.withValues(alpha: .85),
                palette.surfaceContainerHighest,
                palette.secondary.withValues(alpha: .4),
                accent.withValues(alpha: .8),
              ],
            ),
            boxShadow: const [
              BoxShadow(
                blurRadius: 48,
                offset: Offset(0, 17),
                color: Color(0x66000000),
              ),
            ],
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(23),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(surface, accent, .095)!,
                  surface,
                  Color.lerp(surface, Colors.black, .25)!,
                ],
                stops: const [0, .47, 1],
              ),
            ),
            child: DefaultTextStyle(
              style: text.bodyMedium!.copyWith(
                height: 1.4,
                color: palette.onSurfaceVariant,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      compact ? 12 : 20,
                      pad,
                      compact ? 8 : 14,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.groups_rounded, size: 30, color: accent),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            'Watch Party',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleLarge!.copyWith(
                              fontSize: compact ? 21 : 25,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (!compact &&
                            MediaQuery.textScalerOf(context).scale(14) < 19)
                          _PartyBox(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5,
                            ),
                            child: Text(
                              es ? 'Ver con amigos' : 'Watch together',
                              style: text.labelMedium!.copyWith(
                                color: palette.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.symmetric(
                        horizontal: pad,
                        vertical: 2,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: body,
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      compact ? 10 : 18,
                      pad,
                      compact ? 12 : 20,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 6,
                      children: actions,
                    ),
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

class _PartyBox extends StatelessWidget {
  const _PartyBox({
    required this.child,
    this.padding = const EdgeInsets.all(13),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: .06),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: .2),
      ),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class _PartyNote extends StatelessWidget {
  const _PartyNote(this.text, {this.icon = Icons.info_outline_rounded});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) => _PartyBox(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              height: 1.38,
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ],
    ),
  );
}

class _PartyChoice extends StatelessWidget {
  const _PartyChoice(
    this.label,
    this.icon, {
    required this.active,
    required this.select,
  });
  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback select;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final color = active
        ? palette.onPrimaryContainer
        : palette.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        selected: active,
        button: true,
        child: Material(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(
              color: active
                  ? palette.primary.withValues(alpha: .55)
                  : Colors.transparent,
            ),
          ),
          color: active ? palette.primaryContainer : Colors.transparent,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: select,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: LayoutBuilder(
                builder: (context, box) {
                  final symbol = Icon(icon, size: 18, color: color);
                  final text = Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  );
                  if (box.maxWidth <
                      MediaQuery.textScalerOf(context).scale(118)) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [symbol, const SizedBox(height: 4), text],
                    );
                  }
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      symbol,
                      const SizedBox(width: 6),
                      Flexible(child: text),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PartyAction extends StatelessWidget {
  const _PartyAction(this.label, this.icon, this.action);
  final String label;
  final IconData icon;
  final VoidCallback? action;
  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        boxShadow: action == null
            ? null
            : [
                BoxShadow(
                  color: palette.primary.withValues(alpha: .16),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: FilledButton.icon(
        onPressed: action,
        style: FilledButton.styleFrom(
          backgroundColor: palette.primary,
          foregroundColor: palette.onPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 15),
        ),
        icon: Icon(icon, size: 19),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}
