import 'dart:io';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jiruhub/services/accounts/anilist_oauth.dart';
import 'package:jiruhub/views/pages/tracking/anilist_webview.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';

Future<void> linkAniList(BuildContext context, TrackingPageController c) async {
  if (Platform.isAndroid) {
    final result = await Get.to<String>(
      () => AnilistWebViewPage(
        url: TrackingPageController.authorizationUri.toString(),
      ),
    );
    if (result == null || !context.mounted) return;
    try {
      await c.connectAniList(result);
      return;
    } catch (_) {
      if (!context.mounted) return;
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AniListLoginDialog(tracking: c),
  );
}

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

  AniListLoopback? _flow;
  bool _automatic = AniListLoopback.available;
  bool get _waiting => _flow != null;

  Future<void> _authorize() async {
    if (!AniListLoopback.available) return _openBrowser();
    if (_waiting || _connecting) return;
    final flow = AniListLoopback();
    setState(() {
      _automatic = true;
      _flow = flow;
      _input.clear();
      _error = null;
    });
    final token = await flow.authorize(ExternalBrowserService.open);
    if (!mounted || _flow != flow) return;
    setState(() {
      _flow = null;
      if (token == null) _error = 'anilist.return-error';
    });
    if (token != null) await _connect(token);
  }

  void _manual() {
    _flow?.cancel();
    _flow = null;
    _automatic = false;
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || _connecting || _waiting) return;
      _input.text = data?.text ?? '';
      await _connect();
    } catch (_) {
      if (mounted) setState(() => _error = 'anilist.invalid-link');
    }
  }

  Future<void> _openBrowser() async {
    setState(() {
      _manual();
      _error = null;
    });
    final opened = await ExternalBrowserService.open(
      TrackingPageController.authorizationUri,
    );
    if (mounted && !opened) setState(() => _error = 'anilist.browser-error');
  }

  Future<void> _connect([String? returnedToken]) async {
    if (_connecting || _waiting) return;
    final authorization = returnedToken ?? _input.text;
    if (TrackingPageController.accessTokenFrom(authorization) == null) {
      setState(
        () => _error = _automatic
            ? 'anilist.return-error'
            : 'anilist.invalid-link',
      );
      return;
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      await widget.tracking.connectAniList(authorization);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = 'anilist.connection-error';
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _authorize();
  }

  @override
  void dispose() {
    _manual();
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
              if (_automatic) ...[
                if (_error != null)
                  Text(
                    _error!.i18n,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  )
                else ...[
                  Text(
                    (_connecting ? 'anilist.verifying' : 'anilist.browser-wait')
                        .i18n,
                  ),
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                ],
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: _connecting ? null : _openBrowser,
                  icon: const Icon(Icons.link),
                  label: Text('anilist.link-manually'.i18n),
                ),
              ] else ...[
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
                  onPressed: _connecting ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded),
                  label: Text(
                    Localizations.localeOf(context).languageCode == 'es'
                        ? 'Pegar y vincular'
                        : 'Paste and link',
                  ),
                ),
                TextButton.icon(
                  onPressed: _connecting ? null : _openBrowser,
                  icon: const Icon(Icons.open_in_new),
                  label: Text('anilist.open-browser'.i18n),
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
        if (_automatic && !_waiting && !_connecting)
          FilledButton(
            onPressed: _authorize,
            child: Text('anilist.retry-browser'.i18n),
          ),
        if (!_automatic)
          FilledButton(
            onPressed: _connecting ? null : _connect,
            child: Text('anilist.connect'.i18n),
          ),
      ],
    ),
  );
}
