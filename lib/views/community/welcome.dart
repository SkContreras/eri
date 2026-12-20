import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'package:jiruhub/views/widgets/shell/eri_wordmark.dart';
import 'text_limit.dart';

Future<bool> welcome(
  BuildContext context, {
  required bool es,
  bool first = false,
}) async {
  final community = Community.shared;
  if (community.linked) return true;
  final result = await showGeneralDialog<bool>(
    context: context,
    barrierColor: const Color(0xec0b0e1d),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 380),
    transitionBuilder: (context, a, _, page) => FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, .028),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutQuart)),
        child: page,
      ),
    ),
    pageBuilder: (_, a, b) =>
        EriWelcome(es: es, first: first, community: community),
  );
  if (community.signingIn) community.cancel();
  return result == true;
}

/// An invitation must survive a Google handoff. Return the outcome to the
/// caller instead of navigating home and losing the user's intended action.
class EriWelcome extends StatefulWidget {
  const EriWelcome({
    super.key,
    required this.es,
    required this.community,
    this.first = false,
  });
  final bool es, first;
  final Community community;
  @override
  State<EriWelcome> createState() => _EriWelcomeState();
}

class _EriWelcomeState extends State<EriWelcome> {
  final _name = TextEditingController(
    text: JiruHubDirectory.profiles?.active.name ?? 'Eri',
  );
  Community get c => widget.community;
  String t(String es, String en) => widget.es ? es : en;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    await c.login('google');
    if (mounted && c.linked) Navigator.pop(context, true);
  }

  Future<void> _activate() async {
    if (!LocalProfile.validName(_name.text)) return;
    if (await c.enable(displayName: _name.text.trim()) && mounted && c.linked) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120, maxHeight: 690),
            child: Material(
              color: const Color(0xff101529),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: const BorderSide(color: Color(0x2affffff)),
              ),
              child: LayoutBuilder(
                builder: (context, size) {
                  final wide = size.maxWidth >= 790;
                  final artHeight = wide
                      ? size.maxHeight
                      : (size.maxHeight * .36).clamp(90.0, 268.0);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: artHeight,
                        child: Image.asset(
                          'assets/community/welcome.webp',
                          fit: BoxFit.cover,
                          alignment: const Alignment(.78, -.28),
                          excludeFromSemantics: true,
                        ),
                      ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: artHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: wide
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xfe0e1224),
                                      Color(0xe9141932),
                                      Color(0x22121730),
                                      Color(0x00121730),
                                    ],
                                    stops: [0, .32, .61, 1],
                                  )
                                : const LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Color(0xff101529),
                                    ],
                                    stops: [.48, 1],
                                  ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: wide
                            ? Alignment.centerLeft
                            : Alignment.center,
                        child: SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            wide ? 56 : 24,
                            wide ? 36 : artHeight * .77,
                            wide ? 36 : 24,
                            24,
                          ),
                          child: SizedBox(
                            width: wide ? 364 : 440,
                            child: ListenableBuilder(
                              listenable: c,
                              builder: (context, _) => _content(wide),
                            ),
                          ),
                        ),
                      ),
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

  Widget _content(bool wide) {
    final connected = c.available && !c.signingIn;
    final primary = Theme.of(context).colorScheme.primary;
    final bodyStyle = TextStyle(
      color: const Color(0xffcdd2e6),
      height: 1.45,
      fontSize: wide ? 16 : 14,
    );
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const EriWordmark(),
        SizedBox(height: wide ? 36 : 18),
        AnimatedSwitcher(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 260),
          child: Column(
            key: ValueKey(connected),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text.rich(
                TextSpan(
                  children: connected
                      ? [
                          TextSpan(text: t('Tu nombre en ', 'Your name in ')),
                          TextSpan(
                            text: 'Eri',
                            style: TextStyle(color: primary),
                          ),
                        ]
                      : [
                          TextSpan(text: t('Tu anime,\n', 'Your anime,\n')),
                          TextSpan(
                            text: t('en compañía.', 'together.'),
                            style: TextStyle(color: primary),
                          ),
                        ],
                ),
                style: TextStyle(
                  fontSize: wide ? 46 : 34,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                  letterSpacing: -1.4,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                connected
                    ? t(
                        'Así te verán tus amigos. Tu biblioteca y tu historial son privados.',
                        'Friends will see this name. Your library and history are private.',
                      )
                    : t(
                        'Encuentra tu próxima serie, invita a tus amigos y vean cada episodio al mismo tiempo.',
                        'Find your next show, invite friends and watch every episode in sync.',
                      ),
                style: bodyStyle,
              ),
              const SizedBox(height: 24),
              if (connected &&
                  !c.linked &&
                  const {'offline', 'slow', 'local'}.contains(c.problem))
                FilledButton(
                  onPressed: c.busy ? null : c.refresh,
                  child: Text(
                    t('Volver a consultar el perfil', 'Retry profile lookup'),
                  ),
                )
              else if (connected) ...[
                if (!c.linked)
                  TextField(
                    controller: _name,
                    maxLength: 32,
                    inputFormatters: const [CodePointLimit(32)],
                    buildCounter: codePointCounter(_name),
                    enabled: !c.busy,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _activate(),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: t('Nombre visible', 'Display name'),
                      filled: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                FilledButton(
                  onPressed: c.busy || !LocalProfile.validName(_name.text)
                      ? null
                      : c.linked
                      ? () => Navigator.pop(context, true)
                      : _activate,
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: Text(
                    c.linked
                        ? t('Continuar', 'Continue')
                        : t('Crear perfil social', 'Create social profile'),
                  ),
                ),
                if (!c.linked && c.provider == null)
                  TextButton.icon(
                    onPressed: c.busy ? null : _login,
                    icon: Image.asset(
                      'assets/community/google.png',
                      width: 20,
                      height: 20,
                    ),
                    label: Text(
                      t('Continuar con Google', 'Continue with Google'),
                    ),
                  ),
              ] else if (c.signingIn) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Text(
                  c.waitingForBrowser
                      ? t(
                          'Continúa en tu navegador para entrar.',
                          'Continue in your browser to sign in.',
                        )
                      : t('Preparando tu sesión…', 'Preparing your session…'),
                  style: bodyStyle,
                ),
                TextButton(
                  onPressed: c.cancel,
                  child: Text(t('Cancelar', 'Cancel')),
                ),
              ] else ...[
                FilledButton.icon(
                  onPressed: c.busy ? null : _login,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xff1f1f1f),
                    minimumSize: const Size(0, 50),
                  ),
                  icon: Image.asset(
                    'assets/community/google.png',
                    width: 20,
                    height: 20,
                    excludeFromSemantics: true,
                  ),
                  label: Text(
                    t('Continuar con Google', 'Continue with Google'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  t(
                    'Al entrar se guardan tu biblioteca, ajustes y servicios vinculados. Las descargas se quedan en este equipo.',
                    'Signing in saves your library, preferences and linked services. Downloads stay on this device.',
                  ),
                  style: bodyStyle.copyWith(fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ],
              if (!c.busy && c.problem != null && c.problem != 'inactive')
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    contactProblem(c.problem, widget.es),
                    style: const TextStyle(color: Color(0xffffb6b3)),
                  ),
                ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () {
                  c.cancel();
                  Navigator.pop(context, false);
                },
                child: Text(
                  widget.first
                      ? t('Explorar sin cuenta', 'Explore without an account')
                      : t('Ahora no', 'Not now'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
