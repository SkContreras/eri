import 'package:flutter/material.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:highlight/languages/javascript.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart';

class CreateSourceDialog extends StatefulWidget {
  const CreateSourceDialog({
    super.key,
    this.cancellation,
    this.importer = const UrlSourceImporter(),
    this.installSource = installUrlSource,
  });

  final DiscoverCancellation? cancellation;
  final UrlSourceImporter importer;
  final UrlSourceInstaller installSource;

  @override
  State<CreateSourceDialog> createState() => _CreateSourceDialogState();
}

typedef _Draft = ({String url, String name, String code});

class _CreateSourceDialogState extends State<CreateSourceDialog> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  final _editorFocus = FocusNode();
  final _code = CodeController(
    language: javascript,
    text: customSourceTemplate,
  );
  DiscoverCancellation? _operation;
  UrlSourceImport? _checked;
  _Draft? _submitted;
  UrlSourceImportException? _error;

  bool get _busy => _operation != null;
  _Draft get _draft => (url: _url.text, name: _name.text, code: _code.fullText);

  @override
  void initState() {
    super.initState();
    for (final controller in [_url, _name, _code]) {
      controller.addListener(_invalidate);
    }
  }

  void _invalidate() {
    // Code folding, cursor movement and selection also notify the listener.
    if (_submitted == null || _submitted == _draft) return;
    setState(() {
      _submitted = null;
      _checked = null;
      _error = null;
    });
  }

  @override
  void dispose() {
    _operation?.cancel();
    _url.dispose();
    _name.dispose();
    _editorFocus.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final route = ModalRoute.of(context);
    final operation = DiscoverCancellation(
      isCurrent: () =>
          mounted &&
          route?.isCurrent == true &&
          widget.cancellation?.cancelled != true,
    );
    final detach = widget.cancellation?.onCancel(operation.cancel);
    final draft = _draft;
    final source = _submitted == draft ? _checked : null;
    setState(() {
      _operation = operation;
      _submitted = draft;
      _error = null;
    });
    try {
      operation.throwIfCancelled();
      if (source == null) {
        final checked = await widget.importer.prepare(
          draft.url,
          name: draft.name,
          customCode: draft.code,
          cancellation: operation,
        );
        if (!operation.cancelled && _submitted == draft) {
          setState(() => _checked = checked);
        }
      } else {
        await widget.installSource(source, cancellation: operation);
        if (!operation.cancelled && mounted) Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted || operation.cancelled || _submitted != draft) return;
      setState(() {
        _error = error is UrlSourceImportException
            ? error
            : UrlSourceImportException(
                source == null ? 'invalid_code' : 'install_failed',
              );
        if (_error?.code == 'duplicate') _checked = null;
      });
    } finally {
      detach?.call();
      if (mounted) setState(() => _operation = null);
    }
  }

  Widget _fields(bool compact) {
    final name = TextField(
      key: const Key('create-source-name'),
      controller: _name,
      enabled: !_busy,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: 'extension.add-source.name'.i18n,
        border: const OutlineInputBorder(),
      ),
    );
    final url = TextField(
      key: const Key('create-source-url'),
      controller: _url,
      enabled: !_busy,
      autocorrect: false,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: 'extension.add-source.url'.i18n,
        hintText: 'https://…',
        border: const OutlineInputBorder(),
      ),
    );
    if (compact) {
      return Column(children: [name, const SizedBox(height: 12), url]);
    }
    return Row(
      children: [
        Expanded(flex: 2, child: name),
        const SizedBox(width: 12),
        Expanded(flex: 3, child: url),
      ],
    );
  }

  Widget _status(ColorScheme colors) {
    final error = _error;
    final checked = _checked;
    final String message;
    if (_busy) {
      message =
          (checked == null
                  ? 'extension.create-source.checking'
                  : 'extension.add-source.installing')
              .i18n;
    } else if (error != null) {
      final hint = urlSourceErrorMessage(error.code);
      message = error.diagnostic == null ? hint : '$hint\n${error.diagnostic}';
    } else {
      message = 'extension.create-source.verified'.i18n.replaceAll(
        '{count}',
        '${checked!.itemCount}',
      );
    }
    final color = error != null ? colors.error : colors.secondary;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            if (_busy)
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                error == null
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 18,
                color: color,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message, style: TextStyle(color: color)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(bool compact, bool keyboard) => ListenableBuilder(
    listenable: _editorFocus,
    builder: (context, _) {
      if (keyboard && _editorFocus.hasFocus) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!keyboard) ...[
            Row(
              children: [
                Icon(Icons.code, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'extension.create-source.title'.i18n,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'extension.create-source.help'.i18n,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
          ] else
            const SizedBox(height: 8),
          _fields(compact),
          const SizedBox(height: 14),
        ],
      );
    },
  );

  static final _syntaxStyles = {
    ...monokaiSublimeTheme,
    'root': const TextStyle(
      backgroundColor: Color(0xFF111425),
      color: Color(0xFFF6F5FC),
    ),
    'keyword': const TextStyle(color: Color(0xFFFF9ECB)),
    'title': const TextStyle(color: Color(0xFF77E4DA)),
    'comment': const TextStyle(color: Color(0xFFADB3CB)),
  };
  static final _syntaxTheme = CodeThemeData(styles: _syntaxStyles);

  Widget _editor(bool compact) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: CodeTheme(
      data: _syntaxTheme,
      child: CodeField(
        key: const Key('create-source-code'),
        controller: _code,
        focusNode: _editorFocus,
        readOnly: _busy,
        expands: true,
        gutterStyle: compact
            ? const GutterStyle(
                width: 64,
                margin: 5,
                showFoldingHandles: false,
                showErrors: false,
              )
            : const GutterStyle(width: 64),
        textStyle: TextStyle(
          fontFamily: 'monospace',
          fontSize: compact ? 12 : 14,
          height: 1.5,
        ),
      ),
    ),
  );

  Widget _actions(bool ready) => Align(
    alignment: Alignment.centerRight,
    child: Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      children: [
        TextButton(
          key: const Key('create-source-cancel'),
          onPressed: () {
            _operation?.cancel();
            Navigator.of(context).pop(false);
          },
          child: Text('common.cancel'.i18n),
        ),
        FilledButton.icon(
          key: const Key('create-source-submit'),
          onPressed: _busy ? null : _submit,
          icon: Icon(ready ? Icons.save_outlined : Icons.play_arrow, size: 18),
          label: Text(
            (ready
                    ? 'extension.create-source.save'
                    : 'extension.create-source.test')
                .i18n,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final ready = _checked != null;
    return Dialog(
      insetPadding: EdgeInsets.all(narrow ? 6 : 24),
      constraints: const BoxConstraints(maxWidth: 920, maxHeight: 760),
      child: Padding(
        padding: EdgeInsets.all(narrow ? 14 : 22),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth < 520;
            return Column(
              children: [
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: _header(compact, keyboard)),
                      SliverFillRemaining(child: _editor(compact)),
                    ],
                  ),
                ),
                if (_busy || ready || _error != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .28),
                    child: SingleChildScrollView(
                      child: _status(theme.colorScheme),
                    ),
                  ),
                const SizedBox(height: 12),
                _actions(ready),
              ],
            );
          },
        ),
      ),
    );
  }
}
