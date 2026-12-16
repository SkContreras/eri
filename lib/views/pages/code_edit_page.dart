import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:highlight/languages/javascript.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';

class CodeEditPage extends StatefulWidget {
  const CodeEditPage({required this.extension, super.key});
  final Extension extension;
  @override
  State<CodeEditPage> createState() => _CodeEditPageState();
}

class _CodeEditPageState extends State<CodeEditPage> {
  late Extension _current = widget.extension;
  final CodeController controller = CodeController(language: javascript);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final dir = ExtensionUtils.extensionsDir;
    final file = File('$dir/${widget.extension.package}.js');
    if (await file.exists()) {
      final content = await ExtensionUtils.readInstalledScript(file);
      if (mounted) controller.text = content;
    }
  }

  Future<void> _save() async {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final ok = await ExtensionUtils.saveEdited(
      _current,
      controller.text,
      context,
    );
    if (!mounted || !ok) return;
    _current = ExtensionUtils.installedExtensions[_current.package] ?? _current;
    showPlatformSnackbar(
      context: context,
      title: es ? 'Extensión' : 'Extension',
      content: es ? 'Código guardado' : 'Code saved',
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.extension.name),
        actions: [
          IconButton(
            onPressed: ExtensionUtils.needsReview(_current.package)
                ? null
                : _save,
            icon: const Icon(Icons.save),
          ),
        ],
      ),
      body: CodeTheme(
        data: CodeThemeData(styles: monokaiSublimeTheme),
        child: SingleChildScrollView(child: CodeField(controller: controller)),
      ),
    );
  }
}
