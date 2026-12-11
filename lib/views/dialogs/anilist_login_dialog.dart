import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';

class AniListLoginDialog extends StatefulWidget {
  const AniListLoginDialog({super.key, required this.tracking});

  final TrackingPageController tracking;

  @override
  State<AniListLoginDialog> createState() => _AniListLoginDialogState();
}

class _AniListLoginDialogState extends State<AniListLoginDialog> {
  final _input = TextEditingController();
  bool _connecting = false;
  String? _error;

  Future<void> _openBrowser() async {
    final opened = await ExternalBrowserService.open(
      TrackingPageController.authorizationUri,
    );
    if (mounted && !opened) setState(() => _error = 'anilist.browser-error');
  }

  Future<void> _connect() async {
    if (_connecting) return;
    if (TrackingPageController.accessTokenFrom(_input.text) == null) {
      setState(() => _error = 'anilist.invalid-link');
      return;
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      await widget.tracking.connectAniList(_input.text);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        setState(() {
          _connecting = false;
          _error = 'anilist.connection-error';
        });
    }
  }

  @override
  void initState() {
    super.initState();
    _openBrowser();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_connecting,
    child: AlertDialog(
      title: Text('anilist.connect'.i18n),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('anilist.browser-instructions'.i18n),
              const SizedBox(height: 16),
              TextField(
                controller: _input,
                autofocus: true,
                enabled: !_connecting,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'anilist.authorization-link'.i18n,
                  errorText: _error?.i18n,
                ),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 12),
              if (_connecting) const LinearProgressIndicator(),
              TextButton.icon(
                onPressed: _connecting ? null : _openBrowser,
                icon: const Icon(Icons.open_in_new),
                label: Text('anilist.open-browser'.i18n),
              ),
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
          child: Text('anilist.connect'.i18n),
        ),
      ],
    ),
  );
}
