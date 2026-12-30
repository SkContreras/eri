import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anime_themes_browser.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/sameeri_overlay_theme.dart';

class AnimeThemesLoginDialog extends StatefulWidget {
  const AnimeThemesLoginDialog({
    super.key,
    required this.sync,
    this.artwork,
    this.browser,
  });

  final AnimeThemesSync sync;
  final SameeriPalette? artwork;
  final bool? browser;

  @override
  State<AnimeThemesLoginDialog> createState() => _AnimeThemesLoginDialogState();
}

class _AnimeThemesLoginDialogState extends State<AnimeThemesLoginDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _connecting = false;
  String? _failure;
  bool get _browser => widget.browser ?? Platform.isWindows;

  Future<void> _connect() async {
    if (_connecting ||
        (!_browser && (_email.text.trim().isEmpty || _password.text.isEmpty))) {
      return;
    }
    setState(() {
      _connecting = true;
      _failure = null;
    });
    try {
      final connection = _browser
          ? widget.sync.connectBrowser()
          : widget.sync.connect(_email.text, _password.text);
      _password.clear();
      await connection;
      if (mounted && widget.sync.account != null) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(
          () => _failure = switch (error) {
            ThemesFailure.cancelled => null,
            ThemesFailure.rateLimit => 'music.browser-limit',
            ThemesFailure.service => 'music.service-unavailable',
            ThemesFailure.timeout => 'music.browser-timeout',
            ThemesFailure.session => 'music.browser-session',
            ThemesFailure.storage => 'music.browser-storage',
            _ => _browser ? 'music.browser-failed' : 'music.connection-failed',
          },
        );
      }
    } finally {
      if (mounted) {
        _password.clear();
        setState(() => _connecting = false);
      }
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SameeriOverlayTheme(
    artwork: widget.artwork,
    child: Builder(builder: _form),
  );

  Widget _form(BuildContext context) => PopScope(
    canPop: !_connecting,
    child: AlertDialog(
      title: Text('music.connect'.i18n),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('music.connect-description'.i18n),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .07),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          (_browser
                                  ? 'music.browser-privacy'
                                  : 'music.connect-privacy')
                              .i18n,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_browser)
                Text(
                  (_connecting
                          ? 'music.browser-wait'
                          : 'music.browser-instructions')
                      .i18n,
                )
              else ...[
                TextField(
                  controller: _email,
                  autofocus: true,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enabled: !_connecting,
                  decoration: InputDecoration(labelText: 'music.email'.i18n),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  enabled: !_connecting,
                  onSubmitted: (_) => _connect(),
                  decoration: InputDecoration(labelText: 'music.password'.i18n),
                ),
              ],
              if (_connecting) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
              if (_failure != null) ...[
                const SizedBox(height: 16),
                Text(
                  _failure!.i18n,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _connecting ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _connecting ? null : _connect,
          child: Text((_browser ? 'music.browser-open' : 'music.connect').i18n),
        ),
      ],
    ),
  );
}
