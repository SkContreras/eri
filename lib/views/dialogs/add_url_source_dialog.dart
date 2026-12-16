import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

typedef UrlSourcePreparer =
    Future<UrlSourceImport> Function(
      String url, {
      String name,
      DiscoverCancellation? cancellation,
    });

typedef UrlSourceInstaller =
    Future<void> Function(
      UrlSourceImport source, {
      DiscoverCancellation? cancellation,
    });

String urlSourceErrorMessage(String? code) {
  if (code == 'invalid_code') return 'extension.create-source.invalid-code'.i18n;
  if (code == 'duplicate') return 'extension.create-source.duplicate'.i18n;
  final key = switch (code) {
    'invalid_url' => 'invalid-url',
    'unsupported' => 'unsupported',
    'empty_catalog' => 'empty-catalog',
    'no_episodes' => 'no-episodes',
    'timeout' => 'timeout',
    'network' => 'network',
    'blocked' => 'blocked',
    'cancelled' => 'cancelled',
    _ => 'install-failed',
  };
  return 'extension.add-source.$key'.i18n;
}

Future<bool?> showAddUrlSourceDialog({
  required BuildContext context,
  DiscoverCancellation? cancellation,
  UrlSourcePreparer prepareSource = prepareUrlSource,
  UrlSourceInstaller installSource = installUrlSource,
}) {
  Widget builder(BuildContext context) => AddUrlSourceDialog(
    cancellation: cancellation,
    prepareSource: prepareSource,
    installSource: installSource,
  );

  if (Platform.isAndroid) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: builder,
    );
  }
  return fluent.showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: builder,
  );
}

/// Keeps detection, catalog checks and installation in one cancellable dialog.
class AddUrlSourceDialog extends StatefulWidget {
  const AddUrlSourceDialog({
    super.key,
    this.cancellation,
    this.prepareSource = prepareUrlSource,
    this.installSource = installUrlSource,
  });

  final DiscoverCancellation? cancellation;
  final UrlSourcePreparer prepareSource;
  final UrlSourceInstaller installSource;

  @override
  State<AddUrlSourceDialog> createState() => _AddUrlSourceDialogState();
}

class _AddUrlSourceDialogState extends State<AddUrlSourceDialog> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  DiscoverCancellation? _operation;
  ModalRoute<dynamic>? _route;
  String? _errorCode;
  bool _installing = false;
  bool _dismissed = false;

  bool get _busy => _operation != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_route?.isCurrent == false && _operation != null) {
      // A later return to this route must not revive an abandoned import.
      _operation!.cancel();
      _operation = null;
      _installing = false;
      _errorCode = 'cancelled';
    }
  }

  @override
  void dispose() {
    _dismissed = true;
    _operation?.cancel();
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  bool _isActive(DiscoverCancellation operation) =>
      mounted &&
      !_dismissed &&
      identical(_operation, operation) &&
      !operation.cancelled;

  void _clearError(String _) {
    if (_errorCode != null) setState(() => _errorCode = null);
  }

  void _cancel() {
    _dismissed = true;
    _operation?.cancel();
    Navigator.of(context).pop(false);
  }

  Future<void> _submit() async {
    // Guard synchronously as well as disabling the button after the next frame.
    if (_busy || _dismissed) return;
    if (widget.cancellation?.cancelled == true) {
      setState(() => _errorCode = 'cancelled');
      return;
    }

    late final DiscoverCancellation operation;
    operation = DiscoverCancellation(
      isCurrent: () =>
          mounted &&
          !_dismissed &&
          identical(_operation, operation) &&
          (_route?.isCurrent ?? true) &&
          widget.cancellation?.cancelled != true,
    );
    setState(() {
      _operation = operation;
      _installing = false;
      _errorCode = null;
    });
    final detach = widget.cancellation?.onCancel(operation.cancel);

    try {
      final source = await widget.prepareSource(
        _url.text.trim(),
        name: _name.text.trim(),
        cancellation: operation,
      );
      if (!_isActive(operation)) return;
      setState(() => _installing = true);
      await widget.installSource(source, cancellation: operation);
      if (!mounted || !_isActive(operation)) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!_isActive(operation)) return;
      setState(() {
        _errorCode = switch (error) {
          UrlSourceImportException(:final code) => code,
          DiscoverCancelled() => 'cancelled',
          _ => _installing ? 'install_failed' : 'network',
        };
      });
    } finally {
      detach?.call();
      if (identical(_operation, operation)) {
        if (mounted && !_dismissed) {
          final cancelled = operation.cancelled;
          setState(() {
            if (cancelled && _errorCode == null) _errorCode = 'cancelled';
            _operation = null;
            _installing = false;
          });
        } else {
          _operation = null;
        }
      }
    }
  }

  Widget _buildContent() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('extension.add-source.help'.i18n),
      const SizedBox(height: 16),
      PlatformWidget(
        androidWidget: TextField(
          key: const Key('add-url-source-url'),
          controller: _url,
          autofocus: true,
          enabled: !_busy,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'extension.add-source.url'.i18n,
            hintText: 'https://…',
          ),
          onChanged: _clearError,
        ),
        desktopWidget: fluent.TextBox(
          key: const Key('add-url-source-url'),
          controller: _url,
          autofocus: true,
          enabled: !_busy,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          placeholder: 'extension.add-source.url'.i18n,
          onChanged: _clearError,
        ),
      ),
      const SizedBox(height: 12),
      PlatformWidget(
        androidWidget: TextField(
          key: const Key('add-url-source-name'),
          controller: _name,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: 'extension.add-source.name'.i18n,
          ),
          onChanged: _clearError,
          onSubmitted: (_) => _submit(),
        ),
        desktopWidget: fluent.TextBox(
          key: const Key('add-url-source-name'),
          controller: _name,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          placeholder: 'extension.add-source.name'.i18n,
          onChanged: _clearError,
          onSubmitted: (_) => _submit(),
        ),
      ),
      if (_busy) ...[
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(
                key: Key('add-url-source-progress'),
                width: 20,
                height: 20,
                child: PlatformWidget(
                  androidWidget: CircularProgressIndicator(strokeWidth: 2),
                  desktopWidget: fluent.ProgressRing(strokeWidth: 2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  (_installing
                          ? 'extension.add-source.installing'
                          : 'extension.add-source.checking')
                      .i18n,
                ),
              ),
            ],
          ),
        ),
      ],
      if (_errorCode != null) ...[
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Row(
            key: const Key('add-url-source-error'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.error_outline, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(urlSourceErrorMessage(_errorCode))),
            ],
          ),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final actions = [
      PlatformButton(
        key: const Key('add-url-source-cancel'),
        onPressed: _cancel,
        child: Text('common.cancel'.i18n),
      ),
      PlatformFilledButton(
        key: const Key('add-url-source-submit'),
        onPressed: _busy ? null : _submit,
        child: Text('extension.add-source.title'.i18n),
      ),
    ];
    return PopScope<bool>(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _dismissed = true;
        _operation?.cancel();
      },
      child: PlatformWidget(
        androidWidget: AlertDialog(
          scrollable: true,
          title: Text('extension.add-source.title'.i18n),
          content: _buildContent(),
          actions: actions,
        ),
        desktopWidget: fluent.ContentDialog(
          constraints: const BoxConstraints(maxWidth: 500),
          title: Text('extension.add-source.title'.i18n),
          content: SingleChildScrollView(child: _buildContent()),
          actions: actions,
        ),
      ),
    );
  }
}
