part of 'showcase.dart';

class _ConnectedShowcase extends StatefulWidget {
  const _ConnectedShowcase({required this.es, required this.pickCover});
  final bool es, pickCover;
  @override
  State<_ConnectedShowcase> createState() => _ConnectedShowcaseState();
}

class _ConnectedShowcaseState extends State<_ConnectedShowcase> {
  MedalSync get sync => MedalAccount.shared.sync;
  bool local = false;
  Timer? poll;
  String t(String es, String en) => widget.es ? es : en;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(sync.refreshIfStale());
    });
    poll = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.isCurrentOf(context) == true) {
        unawaited(sync.refreshIfStale());
      }
    });
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  Future<void> consent(bool enable) async {
    final owner = sync.owner;
    if (owner == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(t('Logros en tu cuenta', 'Account achievements')),
        content: Text(
          enable
              ? t(
                  'Activa esta opción en cada equipo con la misma cuenta. Eri enviará al servidor huellas de episodio y serie, duración, posición, modo de reproducción y, si corresponde, huellas de la sala y del participante.\n\nSolo cuenta lo que se valide con conexión desde ahora. Conservarás tus logros locales. Tú decides si compartes tus piezas o tu nivel con amigos. La XP y el historial son privados.',
                  'Enable on each device with the same account. Eri sends episode and series fingerprints, duration, position, playback mode and, where applicable, room and participant fingerprints.\n\nOnly future online activity can be verified. Your local achievements stay on this device. You choose whether to share your pins or level with friends. XP and history stay private.',
                )
              : t(
                  'Se detendrá el envío desde este dispositivo. Se conservarán los logros de tu cuenta y tu selección de privacidad.',
                  'This device will stop sending activity. Your account achievements and sharing preference will be kept.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t('Cancelar', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              enable ? t('Activar', 'Enable') : t('Desactivar', 'Disable'),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || sync.owner != owner) return;
    try {
      await MedalAccount.shared.setEnabled(owner, enable);
      if (mounted) setState(() => local = false);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              t(
                'No se pudo guardar la preferencia.',
                'Could not save your preference.',
              ),
            ),
          ),
        );
      }
    }
  }

  Widget controls(bool cloud) {
    if (sync.owner == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          t(
            'En este dispositivo · Inicia sesión con la cuenta vinculada para sincronizar y verificar tus logros.',
            'On this device · Sign in with your linked account to sync and verify achievements.',
          ),
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (sync.enabled) ...[
                ChoiceChip(
                  label: Text(t('Verificados', 'Verified')),
                  selected: cloud,
                  onSelected: sync.ready
                      ? (_) => setState(() => local = false)
                      : null,
                ),
                ChoiceChip(
                  label: Text(t('En este equipo', 'This device')),
                  selected: !cloud,
                  onSelected: (_) => setState(() => local = true),
                ),
                IconButton(
                  tooltip: t('Sincronizar ahora', 'Sync now'),
                  icon: Icon(sync.refreshing ? Icons.sync : Icons.refresh),
                  onPressed: sync.refreshing ? null : sync.refresh,
                ),
                if (cloud && sync.linked)
                  FilterChip(
                    label: Text(
                      t('Mostrar selección a amigos', 'Show pins to friends'),
                    ),
                    selected: sync.sharing,
                    onSelected: sync.editing
                        ? null
                        : (v) => sync.style(
                            sync.verified.pins,
                            sync.verified.backdrop,
                            v,
                          ),
                  ),
                if (cloud && sync.linked && sync.verified.experience != null)
                  FilterChip(
                    key: const Key('share-verified-level'),
                    label: Text(
                      t('Mostrar nivel a amigos', 'Show level to friends'),
                    ),
                    selected: sync.sharingLevel,
                    onSelected: sync.editing
                        ? null
                        : (value) => sync.style(
                            sync.verified.pins,
                            sync.verified.backdrop,
                            sync.sharing,
                            shareLevel: value,
                          ),
                  ),
                IconButton(
                  tooltip: t(
                    'Desactivar sincronización aquí',
                    'Disable sync here',
                  ),
                  onPressed: () => consent(false),
                  icon: const Icon(Icons.cloud_off_outlined),
                ),
              ] else
                OutlinedButton.icon(
                  icon: const Icon(Icons.cloud_sync_outlined),
                  onPressed: () => consent(true),
                  label: Text(
                    t(
                      'Sincronizar y verificar logros',
                      'Sync and verify achievements',
                    ),
                  ),
                ),
            ],
          ),
          if (sync.enabled &&
              (sync.problem != null || !sync.ready || sync.editing))
            Text(switch (sync.problem) {
              'conflict' => t(
                'La portada cambió en otro equipo. Revisa la selección y vuelve a intentarlo.',
                'Another device changed your cover. Check the selection and retry.',
              ),
              'interrupted' => t(
                'Se interrumpió la verificación. Pausa y reanuda aquí si ya no estás viendo en otro equipo.',
                'Verification interrupted. Pause and resume here if another device has stopped.',
              ),
              'offline' => t(
                'Sin conexión con el servidor. Los avances nuevos se guardan solo en este equipo.',
                'Server unavailable. New progress is local only.',
              ),
              _ => t('Sincronizando…', 'Syncing…'),
            }, style: const TextStyle(color: _gold, fontSize: 13)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final cloud = sync.enabled && sync.ready && !local;
      final book = cloud ? sync.verified : sync.local;
      return MedalShowcase(
        key: ObjectKey(book),
        book: book,
        es: widget.es,
        pickCover: widget.pickCover,
        controls: controls(cloud),
      );
    },
  );
}

/// The badge is drawn from a permission-checked lookup, never from cover bytes
/// or a profile's editable fields. Failure or a private profile yields no row.
class VerifiedProfilePins extends StatefulWidget {
  const VerifiedProfilePins({
    super.key,
    required this.code,
    required this.es,
    this.source,
    this.builder,
  });
  final String code;
  final bool es;
  final MedalSync? source;
  final Widget Function(FriendMedals data)? builder;
  @override
  State<VerifiedProfilePins> createState() => _VerifiedProfilePinsState();
}

class _VerifiedProfilePinsState extends State<VerifiedProfilePins> {
  MedalSync get sync => widget.source ?? MedalAccount.shared.sync;
  late Future<FriendMedals?> display;
  String? owner;
  bool linked = false;
  void load() {
    owner = sync.owner;
    linked = sync.linked;
    display = sync.friends(widget.code);
  }

  void changed() {
    if (mounted && (owner != sync.owner || linked != sync.linked)) {
      setState(load);
    }
  }

  @override
  void initState() {
    super.initState();
    sync.addListener(changed);
    load();
  }

  @override
  void dispose() {
    sync.removeListener(changed);
    super.dispose();
  }

  @override
  void didUpdateWidget(VerifiedProfilePins old) {
    super.didUpdateWidget(old);
    if (widget.source != old.source) {
      (old.source ?? MedalAccount.shared.sync).removeListener(changed);
      sync.addListener(changed);
    }
    if (widget.code != old.code || widget.source != old.source) load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FriendMedals?>(
    key: ValueKey((widget.code, sync, owner, linked)),
    future: display,
    builder: (_, snapshot) {
      final data = snapshot.data;
      if (data == null || (data.pins.isEmpty && data.level == null)) {
        return const SizedBox.shrink();
      }
      if (widget.builder case final build?) return build(data);
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          const Icon(
            Icons.verified_rounded,
            color: Color(0xff60d7bf),
            size: 18,
          ),
          if (data.level case final n?)
            Text(widget.es ? 'Nivel $n' : 'Level $n'),
          if (data.pins.isNotEmpty)
            Text(widget.es ? 'Logros verificados' : 'Verified achievements'),
          for (final p in data.pins)
            Tooltip(
              message: p.label(widget.es),
              child: CustomPaint(
                size: const Size.square(62),
                painter: PrizeFace(p),
              ),
            ),
        ],
      );
    },
  );
}
