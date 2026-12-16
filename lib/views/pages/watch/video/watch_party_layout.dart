part of 'watch_party_dialog.dart';

const _partyPink = Color(0xffff93bc);
const _partyQuiet = Color(0xffc4cadd);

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
    final palette =
        ColorScheme.fromSeed(
          seedColor: _partyPink,
          brightness: Brightness.dark,
        ).copyWith(
          primary: _partyPink,
          onPrimary: const Color(0xff321329),
          surface: const Color(0xff191d31),
          onSurface: const Color(0xfff7f7fc),
          onSurfaceVariant: _partyQuiet,
          outline: const Color(0xff5a6076),
        );
    final text = ThemeData.dark().textTheme.apply(
      fontFamily: theme.textTheme.bodyLarge?.fontFamily,
      bodyColor: palette.onSurface,
      displayColor: palette.onSurface,
    );
    final appearance = ThemeData(
      colorScheme: palette,
      useMaterial3: true,
      textTheme: text,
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
          backgroundColor: Colors.white.withValues(alpha: .04),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xff141929),
        hintStyle: TextStyle(color: palette.onSurfaceVariant, fontSize: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xff545d79)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: _partyPink, width: 1.5),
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
          decoration: const BoxDecoration(
            borderRadius: edge,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xffe393b7),
                Color(0xff566890),
                Color(0xff548094),
                Color(0xffda8bad),
              ],
            ),
            boxShadow: [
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
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xff29203a),
                  Color(0xff1c2338),
                  Color(0xff131a2b),
                ],
                stops: [0, .47, 1],
              ),
            ),
            child: DefaultTextStyle(
              style: text.bodyMedium!.copyWith(height: 1.4, color: _partyQuiet),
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
                        const Icon(
                          Icons.groups_rounded,
                          size: 30,
                          color: _partyPink,
                        ),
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
                                color: _partyQuiet,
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
      color: const Color(0x12c5d6ff),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0x35c5d6ff)),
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
        Icon(icon, color: const Color(0xff97cfff), size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              height: 1.38,
              fontSize: 13,
              color: Color(0xffe1e6f5),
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
    final color = active ? const Color(0xffffc7db) : _partyQuiet;
    return Expanded(
      child: Semantics(
        selected: active,
        button: true,
        child: Material(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(
              color: active ? const Color(0x88efb5d6) : Colors.transparent,
            ),
          ),
          color: active ? const Color(0x29ff96bf) : Colors.transparent,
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
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      gradient: action == null
          ? null
          : const LinearGradient(
              colors: [Color(0xffff9ecb), Color(0xffff908e)],
            ),
      boxShadow: action == null
          ? null
          : const [
              BoxShadow(
                color: Color(0x26ff80ad),
                blurRadius: 14,
                offset: Offset(0, 4),
              ),
            ],
    ),
    child: FilledButton.icon(
      onPressed: action,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: const Color(0xff30141f),
        padding: const EdgeInsets.symmetric(horizontal: 15),
      ),
      icon: Icon(icon, size: 19),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ),
  );
}
