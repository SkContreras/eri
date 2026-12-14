import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_highlight/themes/monokai-sublime.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/widgets/debug/extension_log_tile.dart';
import 'package:highlight/languages/json.dart';

import 'package:jiruhub/services/extension_diagnostics.dart';

class ExtensionDebugWindow extends StatefulWidget {
  const ExtensionDebugWindow({
    super.key,
    required this.windowController,
  });
  final WindowController windowController;

  @override
  State<ExtensionDebugWindow> createState() => _ExtensionDebugWindowState();
}

class _ExtensionDebugWindowState extends State<ExtensionDebugWindow> {
  final _calls = InspectorCalls();
  final _history = ExtensionDiagnostics();

  // tab 列表
  final List<String> _tabs = [
    "Log",
    "Network",
    "Debug",
  ];
  // 当前选中的 tab
  String _currentTab = "Log";

  // 扩展列表
  final List<Extension> _extensions = [];

  // 选择的扩展
  Extension? _selectedExtension;

  @override
  void initState() {
    super.initState();
    DesktopMultiWindow.setMethodHandler((call, fromWindowId) async {
      if (!mounted) return null;
      final Object? payload = call.arguments;
      switch (call.method) {
        case 'addLog':
        case 'addNetworkLog':
          if (payload is! String) return null;
          try {
            final data = jsonDecode(payload);
            if (data is! Map<String, dynamic>) return null;
            final package = _selectedExtension?.package;
            if (call.method == 'addLog') {
              final log = ExtensionLog.fromJson(data);
              if (package == null || package == log.extension.package) {
                setState(() => _history.add(log));
              }
            } else {
              final key = data['key'];
              final row = data['log'];
              if (key is! String || row is! Map<String, dynamic>) return null;
              final log = ExtensionNetworkLog.fromJson(row);
              if (package == null || package == log.extension.package) {
                setState(() => _history.update(key, log));
              }
            }
          } on FormatException {
            return null;
          } on TypeError {
            return null;
          }
          return null;
        case 'getMethods':
          return _calls.take();
        case 'result':
          if (payload is Map) _calls.resolve(payload['key'], payload['result']);
          return null;
        case 'state':
          return 'yes';
      }
      return null;
    });
    _getInstalledExtensions();
  }

  @override
  void dispose() {
    _calls.close();
    DesktopMultiWindow.setMethodHandler(null);
    super.dispose();
  }

  // 获取已安装扩展列表
  Future<void> _getInstalledExtensions() async {
    final Object? extensions = await _calls.call("getInstalledExtensions");
    if (!mounted || extensions is! List<Object?>) return;
    final extList = extensions.whereType<Map<Object?, Object?>>()
        .map((row) => Extension.fromJson(Map<String, dynamic>.from(row)));
    setState(() {
      _extensions.clear();
      _extensions.addAll(extList);
      final package = _selectedExtension?.package;
      _selectedExtension = _extensions.where((e) => e.package == package).firstOrNull;
    });
  }

  @override
  Widget build(BuildContext context) {
    final views = [
      ConsoleView(
        logs: _history.logs,
        onClear: () {
          setState(() {
            _history.logs.clear();
          });
        },
      ),
      NetworkView(
        logs: {
          for (final entry in _history.requests.entries)
            if (_selectedExtension == null ||
                entry.value.extension.package == _selectedExtension?.package)
              entry.key: entry.value,
        },
        onClear: () {
          setState(() {
            _history.requests.clear();
          });
        },
      ),
      DebugView(
        calls: _calls,
        selectedExtension: _selectedExtension,
      ),
    ];

    return FluentApp(
      debugShowCheckedModeBanner: false,
      theme: FluentThemeData.dark(),
      home: Container(
        color: FluentThemeData.dark().acrylicBackgroundColor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (var tab in _tabs)
                          ToggleButton(
                            checked: _currentTab == tab,
                            onChanged: (value) {
                              if (!value) {
                                return;
                              }
                              setState(() {
                                _currentTab = tab;
                              });
                            },
                            child: Text(tab),
                          ),
                      ],
                    ),
                  ),
                  // 获取扩展列表
                  Button(
                    onPressed: _getInstalledExtensions,
                    child: const Text("Refresh"),
                  ),
                  const SizedBox(width: 8),
                  // 选择扩展
                  ComboBox<Extension>(
                    onChanged: (value) {
                      setState(() {
                        _selectedExtension = value;
                      });
                    },
                    items: [
                      for (var ext in _extensions)
                        ComboBoxItem<Extension>(
                          value: ext,
                          child: Row(
                            children: [
                              Text(ext.name),
                              const SizedBox(width: 8),
                              Text(
                                ext.package,
                                style: const TextStyle(
                                  fontSize: 10,
                                ),
                              )
                            ],
                          ),
                        ),
                    ],
                    value: _selectedExtension,
                  ),
                  const SizedBox(width: 8),
                  // 清空选择
                  IconButton(
                    onPressed: () {
                      setState(() {
                        _selectedExtension = null;
                      });
                    },
                    icon: const Icon(
                      FluentIcons.clear,
                      size: 10,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: IndexedStack(
                index: _tabs.indexOf(_currentTab),
                children: views,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConsoleView extends StatefulWidget {
  const ConsoleView({
    super.key,
    required this.logs,
    this.onClear,
  });
  final List<ExtensionLog> logs;
  final VoidCallback? onClear;

  @override
  State<ConsoleView> createState() => _ConsoleViewState();
}

class _ConsoleViewState extends State<ConsoleView> {
  final ScrollController _controller = ScrollController();

  List<ExtensionLog> get logs => widget.logs;
  // 是否滚动到底部
  bool _isScrollToBottom = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      scrollToBottom();
    });
  }

  @override
  void didUpdateWidget(covariant ConsoleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      if (!_isScrollToBottom) {
        return;
      }
      scrollToBottom();
    });
  }

  // 滚动到底部
  void scrollToBottom() {
    if (!_controller.hasClients) {
      return;
    }
    _controller.animateTo(
      _controller.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.ease,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return const Center(
        child: Text("No log"),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Button(
                onPressed: widget.onClear,
                child: const Text("Clear"),
              ),
              const SizedBox(width: 8),
              // 自动滚动到底部
              ToggleButton(
                checked: _isScrollToBottom,
                onChanged: (value) {
                  setState(() {
                    _isScrollToBottom = value;
                  });
                },
                child: const Text("Auto Scroll"),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView(
            controller: _controller,
            padding: const EdgeInsets.all(10),
            children: [
              for (var log in logs) ExtensionLogTile(log: log),
            ],
          ),
        )
      ],
    );
  }
}

class NetworkView extends StatefulWidget {
  const NetworkView({
    super.key,
    required this.logs,
    required this.onClear,
  });
  final Map<String, ExtensionNetworkLog> logs;
  final VoidCallback? onClear;

  @override
  State<NetworkView> createState() => _NetworkViewState();
}

class _NetworkViewState extends State<NetworkView> {
  String? _result;
  Future<void> _copyReport(bool es) async {
    try {
      final data = ExtensionDiagnostics.report(widget.logs.values);
      await Clipboard.setData(ClipboardData(text: data));
      if (mounted) setState(() => _result = es ? 'Informe copiado' : 'Report copied');
    } catch (_) {
      if (mounted) setState(() => _result = es ? 'Error al copiar' : 'Copy failed');
    }
  }

  String _selectLogKey = "";
  ExtensionNetworkLog? get _selectLog => widget.logs[_selectLogKey];

  @override
  Widget build(BuildContext context) {
    if (widget.logs.isEmpty) {
      return const Center(
        child: Text("No log"),
      );
    }
    final es = WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'es';
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (_result != null) Text(_result!),
              Tooltip(
                message: es ? 'Solo estados y tiempos, sin datos personales' : 'Status and timings only, no personal data',
                child: Button(
                  onPressed: () => _copyReport(es),
                  child: Text(es ? 'Copiar informe anónimo' : 'Copy anonymous report'),
                ),
              ),
              Button(
                onPressed: widget.onClear,
                child: Text(es ? 'Limpiar' : 'Clear'),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(10),
                  children: [
                    for (var log in widget.logs.entries)
                      ListTile.selectable(
                        leading: Text(
                          log.value.statusCode?.toString() ??
                              (log.value.failure == null ? '…' : 'Error'),
                          style: TextStyle(
                            color: log.value.statusCode != null
                                ? (log.value.statusCode! >= 200 &&
                                        log.value.statusCode! < 300
                                    ? Colors.green
                                    : Colors.red)
                                : null,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        selectionMode: ListTileSelectionMode.none,
                        subtitle: Text(
                          log.value.url,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: _selectLogKey == log.key,
                        title: Text(
                          [
                            if (Uri.tryParse(log.value.url)?.hasAuthority == true)
                              Uri.parse(log.value.url).host
                            else
                              log.value.url,
                            if (log.value.durationUs != null)
                              '${(log.value.durationUs! / 1000).toStringAsFixed(1)} ms',
                          ].join('  '),
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () {
                          setState(() {
                            if (_selectLogKey == log.key) {
                              _selectLogKey = "";
                              return;
                            }
                            _selectLogKey = log.key;
                          });
                        },
                      ),
                  ],
                ),
              ),
              if (_selectLogKey.isNotEmpty && _selectLog != null)
                Expanded(
                  flex: 2,
                  child: ListView(
                    children: [
                      ListTile(
                        title: const Text("URL"),
                        subtitle: SelectableText(
                          _selectLog!.url,
                        ),
                      ),
                      ListTile(
                        title: const Text("Method"),
                        subtitle: SelectableText(
                          _selectLog!.method,
                        ),
                      ),
                      ListTile(
                        title: const Text("Status Code"),
                        subtitle: SelectableText(
                          [_selectLog!.statusCode?.toString(), _selectLog!.failure]
                              .whereType<String>().join(' '),
                        ),
                      ),
                      if (_selectLog!.durationUs != null)
                        ListTile(
                          title: const Text('Tiempos'),
                          subtitle: SelectableText([
                            'Cola de la operación: ${_selectLog!.queueUs ?? 0} µs',
                            'Petición completa: ${_selectLog!.durationUs} µs',
                            if (_selectLog!.httpUs != null)
                              'HTTP hasta recibir el cuerpo: ${_selectLog!.httpUs} µs',
                            if (_selectLog!.decodeUs != null)
                              'Decodificación UTF-8 incluida: ${_selectLog!.decodeUs} µs',
                          ].join('\n')),
                        ),
                      if (_selectLog!.requestHeaders != null)
                        ListTile(
                          title: const Text("Request Headers"),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var header
                                  in _selectLog!.requestHeaders!.entries)
                                SelectableText(
                                  "${header.key}: ${header.value}",
                                ),
                            ],
                          ),
                        ),
                      ListTile(
                        title: const Text("Request Body"),
                        subtitle: SelectableText(
                          _selectLog!.requestBody.toString(),
                        ),
                      ),
                      if (_selectLog!.responseHeaders != null)
                        ListTile(
                          title: const Text("Response Headers"),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var header
                                  in _selectLog!.responseHeaders!.entries)
                                SelectableText(
                                  "${header.key}: ${header.value}",
                                ),
                            ],
                          ),
                        ),
                      ListTile(
                        title: const Text("Response Body"),
                        subtitle: SelectableText(_selectLog!.responseBody ?? ''),
                      ),
                    ],
                  ),
                )
            ],
          ),
        )
      ],
    );
  }
}

class DebugView extends StatefulWidget {
  const DebugView({
    super.key,
    required this.selectedExtension,
    required this.calls,
  });
  final Extension? selectedExtension;
  final InspectorCalls calls;

  @override
  State<DebugView> createState() => _DebugViewState();
}

class _DebugViewState extends State<DebugView> {
  // 方法列表
  final Map<String, String> _methods = {
    "latest(page: number)": "Get latest data form search page",
    "search(keyword: string, page: number, filter: map)":
        "Search data by keyword",
    "detail(url: string)": "Get detail data by url",
    "createFilter(filter: map)": "Create filter by url",
    "watch(url: string)": "Watch data by url",
  };

  final _controller = TextEditingController();

  final _resultController = CodeController(
    language: json,
  );

  // 是否等待接收数据
  bool _isLoading = false;

  // 执行方法
  Future<void> execute() async {
    final method = _controller.text.trim();
    final package = widget.selectedExtension?.package;
    if (_isLoading || method.isEmpty || package == null) return;
    setState(() => _isLoading = true);
    try {
      final result = await widget.calls.call('debugExecute', {
        'method': method,
        'package': package,
      });
      if (!mounted || widget.selectedExtension?.package != package) return;
      _resultController.text = result?.toString() ?? 'No response from the extension';
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void didUpdateWidget(DebugView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedExtension?.package != widget.selectedExtension?.package) {
      _resultController.clear();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _resultController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.selectedExtension == null) {
      return const Center(
        child: Text("No extension selected, please select an extension first"),
      );
    }

    return Row(
      children: [
        Expanded(
          child: ListView(
            children: [
              for (var method in _methods.entries)
                ListTile.selectable(
                  title: Text(
                    method.key,
                  ),
                  subtitle: Text(method.value),
                  onSelectionChange: (value) {
                    if (!value) {
                      return;
                    }
                    setState(() {
                      _controller.text = 'extension.${method.key}';
                    });
                  },
                )
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextBox(
                        placeholder: "call method",
                        controller: _controller,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Button(
                      onPressed: _isLoading
                          ? null
                          : () {
                              execute();
                            },
                      child: const Text("Execute"),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text("Result"),
                const SizedBox(height: 10),
                Expanded(
                  child: material.MaterialApp(
                    debugShowCheckedModeBanner: false,
                    home: material.Scaffold(
                      backgroundColor: Colors.transparent,
                      body: CodeTheme(
                        data: CodeThemeData(
                          styles: monokaiSublimeTheme,
                        ),
                        child: SingleChildScrollView(
                          child: CodeField(
                            controller: _resultController,
                            textStyle: const TextStyle(
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              ],
            ),
          ),
        ),
      ],
    );
  }
}
