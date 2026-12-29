import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/tv_link.dart';
import 'package:jiruhub/views/widgets/tv_link_problem.dart';

class LinkTvDialog extends StatefulWidget {
  const LinkTvDialog({super.key, required this.es});
  final bool es;

  @override
  State<LinkTvDialog> createState() => _LinkTvDialogState();
}

class _LinkTvDialogState extends State<LinkTvDialog> {
  final _input = TextEditingController();
  final _account = Community.shared;
  TvLink? _link;
  String _choice = 'google';
  String? _error;

  String t(String es, String en) => widget.es ? es : en;
  void _refresh() {
    if (mounted) setState(() {});
  }

  void _connect() {
    if (_link != null) return;
    if (!TvLink.valid(_input.text)) {
      setState(() => _error = tvLinkProblem('invalid', es: widget.es));
      return;
    }
    final link = TvLink.pc(
      _input.text,
      _account.provider ?? _choice,
      () => _account.accountId,
    );
    _input.clear();
    link.addListener(_refresh);
    setState(() => _link = link);
    unawaited(link.start());
  }

  void _reset() {
    _link?.removeListener(_refresh);
    _link?.dispose();
    _link = null;
    _error = null;
  }

  @override
  void dispose() {
    _reset();
    _input.dispose();
    super.dispose();
  }

  Widget _entry() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        t(
          'En Eri para TV, abre Ajustes → Iniciar sesión. Escribe el código que aparece en tu televisor.',
          'In Eri for TV, open Settings → Sign in. Enter the code shown on your television.',
        ),
      ),
      const SizedBox(height: 20),
      TextField(
        controller: _input,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [LengthLimitingTextInputFormatter(20)],
        style: const TextStyle(
          letterSpacing: 3,
          fontSize: 21,
          fontWeight: FontWeight.w600,
        ),
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          labelText: t('Código de la TV', 'TV code'),
          hintText: 'XXXX-XXXX-XXXX',
          errorText: _error,
          errorMaxLines: 2,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _connect(),
      ),
      const SizedBox(height: 16),
      if (_account.provider == null) ...[
        Text(
          t(
            'Elige cómo iniciar sesión en la TV.',
            'Choose how to sign in on TV.',
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'google', label: Text('Google')),
            ButtonSegment(value: 'discord', label: Text('Discord')),
          ],
          selected: {_choice},
          onSelectionChanged: (v) => setState(() => _choice = v.single),
        ),
      ] else
        Text(
          t(
            'Cuando se abra el navegador, elige la misma cuenta que usas en esta PC.',
            'When the browser opens, choose the account you use on this PC.',
          ),
        ),
      const SizedBox(height: 12),
      Text(
        t(
          'Usa solo un código que veas en tu propia TV. La sesión de esta PC se conservará.',
          'Only use a code on your own TV. Your PC session will stay the same.',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Widget _status(TvLink link) {
    final phase = link.phase;
    final comparing = phase == LinkPhase.confirm || phase == LinkPhase.ready;
    final done = phase == LinkPhase.linked;
    final failed = phase == LinkPhase.failed;
    final text = switch (phase) {
      LinkPhase.confirm => t(
        'Si ves el mismo número en tu TV, selecciona Permitir en la TV.',
        'If this number matches, select Allow on the TV.',
      ),
      LinkPhase.ready => t(
        'La TV aceptó la solicitud. Comprueba el número y autoriza el acceso en el navegador de esta PC.',
        'Your TV accepted. Check the number and authorize access in the browser on this PC.',
      ),
      LinkPhase.authorizing => t(
        'Completa el inicio de sesión con ${link.provider} en el navegador de esta PC.',
        'Finish signing in with ${link.provider} in the browser on this PC.',
      ),
      LinkPhase.redeeming => t(
        'Esperando a que la TV confirme la sesión…',
        'Waiting for the TV to confirm sign-in…',
      ),
      LinkPhase.linked => t(
        'Sesión iniciada en tu TV. Puedes activar la sincronización de la biblioteca desde los ajustes de la TV.',
        'Your TV is signed in. You can enable library sync in TV settings.',
      ),
      LinkPhase.failed => tvLinkProblem(link.problem, es: widget.es),
      _ => t('Buscando la TV con ese código…', 'Finding your TV…'),
    };
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (comparing)
          Text(
            link.comparison,
            style: TextStyle(
              fontSize: 38,
              letterSpacing: 5,
              fontWeight: FontWeight.bold,
              color: colors.primary,
            ),
          )
        else if (done || failed)
          Icon(
            done ? Icons.check_circle_outline : Icons.error_outline,
            size: 42,
            color: done ? colors.primary : colors.error,
          )
        else
          const CircularProgressIndicator(),
        const SizedBox(height: 18),
        Text(text, textAlign: TextAlign.center),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final phase = link?.phase;
    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          const Icon(Icons.tv_rounded),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              phase == LinkPhase.linked
                  ? t('TV vinculada', 'TV linked')
                  : t('Vincular TV', 'Link TV'),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 418,
        child: link == null ? _entry() : _status(link),
      ),
      actions: [
        if (phase != LinkPhase.linked)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Cancelar', 'Cancel')),
          ),
        if (link == null)
          FilledButton(
            onPressed: _connect,
            child: Text(t('Continuar', 'Continue')),
          )
        else if (phase == LinkPhase.ready)
          FilledButton.icon(
            onPressed: link.authorize,
            icon: const Icon(Icons.open_in_browser_rounded),
            label: Text(
              t(
                'Autorizar con ${link.provider}',
                'Authorize with ${link.provider}',
              ),
            ),
          )
        else if (phase == LinkPhase.failed)
          FilledButton(
            onPressed: () => setState(_reset),
            child: Text(t('Reintentar', 'Try again')),
          )
        else if (phase == LinkPhase.linked)
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Listo', 'Done')),
          ),
      ],
    );
  }
}
