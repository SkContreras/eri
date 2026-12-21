import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/services/accounts/tv_account.dart';
import 'package:jiruhub/services/accounts/tv_library.dart';
import 'package:jiruhub/services/profiles/tv_link.dart';
import 'package:jiruhub/views/widgets/tv_link_problem.dart';

import 'tv_navigation.dart';

enum _Prompt { library, logout }

class TvAccountPage extends StatefulWidget {
  const TvAccountPage({super.key});

  @override
  State<TvAccountPage> createState() => _TvAccountPageState();
}

class _TvAccountPageState extends State<TvAccountPage>
    with WidgetsBindingObserver {
  final _account = TvAccount.shared;
  final _library = TvLibrarySync.shared;
  TvLink? _link;
  _Prompt? _prompt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _account.addListener(_refresh);
    _library.addListener(_refresh);
    unawaited(_open());
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _open({bool retry = false}) async {
    if (retry && _account.problem != null) {
      await _account.retry();
    } else {
      await _account.start();
    }
    if (!mounted ||
        _account.connected ||
        _account.busy ||
        _account.problem != null) {
      return;
    }
    _clearLink();
    final link = _account.link()..addListener(_refresh);
    setState(() => _link = link);
    await link.start();
  }

  void _clearLink() {
    _link?.removeListener(_refresh);
    _link?.dispose();
    _link = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _link?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _account.removeListener(_refresh);
    _library.removeListener(_refresh);
    _clearLink();
    super.dispose();
  }

  void _back() => Navigator.maybePop(context);

  Future<void> _signOut() async {
    _clearLink();
    setState(() => _prompt = null);
    await _account.logout();
    if (mounted && _account.problem == null) _back();
  }

  Widget _screen({
    required String title,
    required String detail,
    required List<(String, VoidCallback)> actions,
    IconData icon = Icons.devices_rounded,
    Widget? center,
    String? note,
  }) => TvPad(
    key: ValueKey(title),
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: tvAccent, size: 36),
              const SizedBox(height: 9),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  fontSize: 28,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  color: Color(0xffe2def2),
                  height: 1.32,
                ),
              ),
              if (center != null) ...[const SizedBox(height: 16), center],
              if (note != null) ...[
                const SizedBox(height: 10),
                Text(
                  note,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: Color(0xffd1c9e9),
                    height: 1.3,
                  ),
                ),
              ],
              const SizedBox(height: 13),
              for (var i = 0; i < actions.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: SizedBox(
                    width: 336,
                    child: TvButton(
                      row: i,
                      autofocus: i == 0,
                      onTap: actions[i].$2,
                      child: Text(actions[i].$1, textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _number(String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xff26233e),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: const Color(0xff716798)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 28),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 41,
            fontWeight: FontWeight.bold,
            letterSpacing: 3,
            color: Colors.white,
          ),
        ),
      ),
    ),
  );

  Widget _manage() {
    if (_prompt == _Prompt.logout) {
      return _screen(
        icon: Icons.logout_rounded,
        title: '¿Cerrar sesión en esta TV?',
        detail:
            'Se detendrá la sincronización. Los favoritos y el historial ya guardados seguirán visibles en la TV. La PC conservará su sesión.',
        actions: [
          ('Cancelar', () => setState(() => _prompt = null)),
          ('Cerrar sesión', _signOut),
        ],
      );
    }
    if (_prompt == _Prompt.library) {
      return _screen(
        icon: Icons.sync_rounded,
        title: '¿Combinar las bibliotecas?',
        detail:
            'Se combinarán el perfil, los favoritos, el historial y el progreso de esta TV con los de tu cuenta. Los cambios se compartirán entre dispositivos.',
        note:
            'Los datos locales seguirán en la TV al cerrar sesión. Este perfil de TV quedará asociado a esta cuenta.',
        actions: [
          ('Cancelar', () => setState(() => _prompt = null)),
          (
            'Combinar y sincronizar',
            () {
              setState(() => _prompt = null);
              unawaited(_account.setSync(true));
            },
          ),
        ],
      );
    }
    final syncing = _account.syncing;
    final info = switch ((_account.problem, _account.mismatch, syncing)) {
      (String _, _, _) => 'No se pudo guardar el cambio. Inténtalo de nuevo.',
      (_, true, _) =>
        'Esta biblioteca ya pertenece a otra cuenta. La sincronización está desactivada para proteger su historial.',
      (_, _, false) =>
        'La biblioteca de la TV sigue siendo local. Puedes sincronizarla con tu cuenta cuando quieras.',
      _ when _library.busy => 'Sincronizando la biblioteca…',
      _ when _library.problem != null =>
        'No se pudo sincronizar. La TV volverá a intentarlo.',
      _ when _library.pending => 'Hay cambios pendientes de sincronizar.',
      _ => 'Tu biblioteca está sincronizada.',
    };
    return _screen(
      icon: Icons.check_circle_outline_rounded,
      title: _link?.phase == LinkPhase.linked
          ? 'Sesión iniciada'
          : 'Cuenta de Eri',
      detail: _account.label == _account.provider
          ? _account.provider
          : '${_account.label}  ·  ${_account.provider}',
      note: info,
      actions: [
        if (!_account.mismatch && !syncing)
          (
            'Sincronizar biblioteca',
            () => setState(() => _prompt = _Prompt.library),
          ),
        if (syncing) ...[
          ('Sincronizar ahora', _library.refresh),
          (
            'Desactivar sincronización',
            () => unawaited(_account.setSync(false)),
          ),
        ],
        ('Volver', _back),
        ('Cerrar sesión', () => setState(() => _prompt = _Prompt.logout)),
      ],
    );
  }

  Widget _content() {
    final link = _link;
    if (_account.busy || !_account.loaded) {
      return _screen(
        title: 'Cuenta de Eri',
        detail: 'Actualizando la cuenta…',
        actions: [('Volver', _back)],
      );
    }
    if (_account.connected) return _manage();
    if (_account.problem != null || link?.phase == LinkPhase.failed) {
      return _screen(
        title: 'Vinculación interrumpida',
        icon: Icons.info_outline_rounded,
        detail: tvLinkProblem(_account.problem ?? link?.problem),
        actions: [
          ('Volver a intentar', () => unawaited(_open(retry: true))),
          ('Volver', _back),
        ],
      );
    }
    if (link == null || link.phase == LinkPhase.connecting) {
      return _screen(
        title: 'Inicia sesión con tu PC',
        detail: 'Preparando un código nuevo…',
        actions: [('Cancelar', _back)],
      );
    }
    if (link.phase == LinkPhase.code) {
      return _screen(
        title: 'Inicia sesión con tu PC',
        detail:
            'Abre Eri en tu PC y ve a Ajustes → Cuentas vinculadas → Vincular TV. Escribe este código en la PC.',
        center: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _number(link.code),
            const SizedBox(height: 9),
            _TimeLeft(link: link),
          ],
        ),
        actions: [
          ('Cancelar', _back),
          ('Generar otro código', () => unawaited(_open())),
        ],
      );
    }
    if (link.phase == LinkPhase.confirm) {
      return _screen(
        title: '¿Reconoces esta solicitud?',
        detail:
            'Una PC quiere iniciar sesión con ${link.provider}. Pulsa Permitir solo si ves el mismo número en tu PC.',
        center: _number(link.comparison),
        actions: [('Permitir', link.allow), ('Cancelar', _back)],
      );
    }
    return _screen(
      title: link.phase == LinkPhase.redeeming
          ? 'Guardando la sesión'
          : 'Continúa en tu PC',
      detail: link.phase == LinkPhase.redeeming
          ? 'Espera mientras la TV confirma tu cuenta.'
          : 'En la PC, pulsa Autorizar con ${link.provider} y completa el inicio en el navegador. Deja esta pantalla abierta.',
      center: link.phase == LinkPhase.authorizing
          ? _number(link.comparison)
          : null,
      actions: [('Cancelar', _back)],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: tvCanvas,
    body: SafeArea(child: _content()),
  );
}

/// Only the small countdown label rebuilds every second.
class _TimeLeft extends StatefulWidget {
  const _TimeLeft({required this.link});
  final TvLink link;
  @override
  State<_TimeLeft> createState() => _TimeLeftState();
}

class _TimeLeftState extends State<_TimeLeft> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.link.secondsLeft;
    final clock =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Text(
      'Caduca en $clock  ·  No compartas este código',
      style: const TextStyle(fontSize: 15, color: tvAccent),
    );
  }
}
