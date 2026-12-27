import 'package:flutter/material.dart';
import 'package:jiruhub/services/windows_vanguard.dart';

/// An existing accelerated surface cannot be safely converted in place.
/// Unmount it through the player's existing save-and-release path. Never
/// pop a route automatically or start another decoder during disposal.
class CompatibleVideo extends StatefulWidget {
  const CompatibleVideo({super.key, required this.child, this.guard});

  final Widget child;
  final VanguardGuard? guard;

  @override
  State<CompatibleVideo> createState() => _CompatibleVideoState();
}

class _CompatibleVideoState extends State<CompatibleVideo> {
  late final _guard = widget.guard ?? VanguardGuard.shared;
  bool _retired = false;
  late bool _protected;

  @override
  void initState() {
    super.initState();
    _protected = _guard.protected;
    _guard.addListener(_changed);
  }

  void _changed() {
    final wasProtected = _protected;
    _protected = _guard.protected;
    if (!_retired && !wasProtected && _protected) {
      setState(() => _retired = true);
    }
  }

  @override
  void dispose() {
    _guard.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_retired) return widget.child;
    final es = Localizations.localeOf(context).languageCode == 'es';
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                es
                    ? 'Se activó el modo de compatibilidad con Vanguard. Vuelve a abrir el episodio para reproducirlo por software.'
                    : 'Vanguard compatibility mode started. Reopen the episode for software playback.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(es ? 'Volver' : 'Back'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
