import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/utils/i18n.dart';

class AnimeThemesLoginDialog extends StatefulWidget {
  const AnimeThemesLoginDialog({super.key, required this.sync});

  final AnimeThemesSync sync;

  @override
  State<AnimeThemesLoginDialog> createState() => _AnimeThemesLoginDialogState();
}

class _AnimeThemesLoginDialogState extends State<AnimeThemesLoginDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _connecting = false;
  bool _failed = false;

  Future<void> _connect() async {
    if (_connecting || _email.text.trim().isEmpty || _password.text.isEmpty) {
      return;
    }
    setState(() {
      _connecting = true;
      _failed = false;
    });
    try {
      await widget.sync.connect(_email.text, _password.text);
      if (mounted && widget.sync.account != null) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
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
  Widget build(BuildContext context) => PopScope(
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
              const SizedBox(height: 16),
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
              if (_connecting) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
              if (_failed) ...[
                const SizedBox(height: 16),
                Text(
                  'music.connection-failed'.i18n,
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
          child: Text('music.connect'.i18n),
        ),
      ],
    ),
  );
}
