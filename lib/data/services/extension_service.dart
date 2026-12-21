import 'package:jiruhub/services/media/tv_playback.dart';
import 'package:quickjs_engine/quickjs_engine.dart' show JsEvalResult;
import 'tv_extension_worker.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/server_choices.dart';
import 'dart:async';
import 'dart:convert';
import 'package:quickjs_engine/extensions/fetch.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/extension_parser.dart';
import 'package:jiruhub/data/services/extension_public_page.dart';
import 'package:jiruhub/data/services/extension_jscore_plugin.dart';
import 'package:jiruhub/data/services/extension_libraries.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/data/services/extension_http.dart';
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'dart:io';

import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/extension_updates.dart';

class ExtensionService {
  ExtensionService({this.publicOnly = false});

  final bool publicOnly;
  ImportedExtension? _imported;

  /// Register metadata without constructing a QuickJS VM. The script snapshot
  /// matches the installed version even if a watcher update is still pending.
  ExtensionService.deferred(Extension ext, {required String script, this.publicOnly = false})
      : _deferredScript = script, _deferred = true {
    _configure(ext);
  }

  String? _deferredScript;
  bool _deferred = false;
  bool _runtimeCreated = false;

  bool get isAvailable => !_retired && (isinit || _deferred);

  static const bool _useLegacyJscBridge = false;
  late ExtensionJavascriptRuntime runtime;
  TvExtensionWorker? _tv;
  Timer? _idle;

  void _cancel(Object reason) {
    final worker = _tv;
    if (worker != null) {
      worker.cancelPending(reason);
    } else {
      runtime.cancelPending(reason);
    }
  }

  Future<JsEvalResult> evaluateScript(String code, {Duration? timeout, bool bootstrap = false}) async {
    final limit = timeout ?? _promiseTimeout;
    final worker = _tv;
    if (worker != null) return worker.evaluate(code, limit, bootstrap: bootstrap);
    if (bootstrap) return runtime.evaluate(code);
    return runtime.handlePromise(await runtime.evaluateAsync(code), timeout: limit);
  }

  // The TV has little RAM. Release idle worker VMs, keeping the original
  // approved script for the next visit. Never retire one during playback work.
  void _releaseWhenIdle() {
    if (_tv == null || _retired || _deferredScript == null) return;
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 40), releaseIdleTvWorker);
  }

  // A search may have created a VM for each provider. A new operation
  // replaces the idle timer, so a queued trim cannot close a reused worker.
  void releaseIdleTvWorker() {
    final idle = _idle;
    if (!isTvEdition || idle == null || _tv == null || _retired) return;
    idle.cancel();
    // Cleanup must not inherit a cancelled search zone.
    unawaited(DiscoverCancellation().run(() => _operations.run(() async {
      if (!identical(idle, _idle) || _retired || _deferredScript == null) return;
      _deferred = true;
      await _closeRuntime();
    })));
  }
  late Extension extension;
  String _cuurentRequestUrl = '';
  String evalString = '';
  late JsBridge jsBridge;
  static Map<dynamic, dynamic> evalMap = {};
  String className = '';
  bool isinit = false;
  final _operations = ExtensionOperationQueue();
  Duration _queueWait = Duration.zero;
  bool _retired = false;
  DiscoverCancellation? _activeOperation;
  bool _discovery = false;
  Future<void>? _retirement;
  ExtensionParser? _parser;
  ExtensionParser get _documents => _parser ??= ExtensionParser(cancellation:_activeOperation);

  void _clearDocuments() {
    _parser?.close();
    _parser=null;
  }

  void _configure(Extension ext) {
    if (publicOnly) ImportedExtension.validateSource(ext);
    extension = ext;
    className = extension.package.replaceAll('.', '');
    // example: if the package name is com.example.extension the class name will be comexampleextension
    // but if  the package name is 9anime.to the class name will be animetoRenamed

    if (!className.isAlphabetOnly) {
      className = "${className.replaceAll(RegExp(r'[^a-zA-z]'), '')}Renamed";
    }
  }

  Future<ExtensionService> initRuntime(Extension ext, {String? script}) async {
    _configure(ext);
    final content = script ?? await ExtensionUtils.readInstalledScript(File(
      '${ExtensionUtils.extensionsDir}/${extension.package}.js',
    ));
    _deferredScript = content;
    await _startRuntime(content);
    return this;
  }

  Future<void> _startRuntime(String content) async {
    _checkActive();
    // 初始化runtime
    // Experimental branch: use the same QuickJS-NG engine and direct bridge.
    // Imported sources retain their existing restricted network bridge.
    if (isTvEdition && !publicOnly) {
      _tv = TvExtensionWorker();
    } else {
      runtime = publicOnly ? ExtensionJavascriptRuntime.imported() : ExtensionJavascriptRuntime();
    }
    _runtimeCreated = true;
    final initialization = DiscoverCancellation(
        background: DiscoverCancellation.current?.background ?? false);
    _activeOperation = initialization;
    _discovery = true;
    initialization.onCancel(_cancel);
    final detach = DiscoverCancellation.current?.onCancel(initialization.cancel);
    try {
      initialization.throwIfCancelled();
      if (_tv != null) {
        await _initializeRuntime(content);
      } else {
        await runtime.run(() => _initializeRuntime(content));
      }
      initialization.throwIfCancelled();
    } catch (_) {
      // No caller owns this runtime until initialization succeeds. Cancel any
      // load() requests before releasing the partially initialized native VM.
      initialization.cancel('Extension initialization failed');
      if (!_deferred) _retired = true;
      isinit = false;
      try { await _closeRuntime(); } catch (_) {}
      _runtimeCreated = false;
      rethrow;
    } finally {
      detach?.call();
      _clearDocuments();
      _activeOperation = null;
      _discovery = false;
    }
  }

  Future<void> _initializeRuntime(String content) async {
    if (publicOnly) {
      _imported = ImportedExtension();
      await _imported!.enableFetch(runtime);
    } else if (_tv == null) {
      await runtime.enableFetch();
    }

    void channel(String name, dynamic Function(dynamic) callback) {
      final worker = _tv;
      if (worker != null) {
        worker.onMessage(name, callback);
      } else {
        runtime.onMessage(name, callback);
      }
    }

    jsLog(dynamic args) {
      logger.info(args[0]);
      ExtensionUtils.addLog(
        extension,
        ExtensionLogLevel.info,
        args[0].toString(),
      );
    }

    jsRequest(dynamic args) async {
      _checkActive();
      final scope = _activeOperation;
      scope?.throwIfCancelled();
      final url = args[0] as String;
      final options = Map<String, dynamic>.from(args[1] as Map);
      _cuurentRequestUrl = url;
      final headers = Map<String, dynamic>.from(options['headers'] as Map? ?? {});
      if (headers['User-Agent'] == null) {
        headers['User-Agent'] = JiruHubStorage.getUASetting();
      }

      return requestExtension(
        client: publicOnly ? _imported!.client : dio,
        extension: extension,
        url: url,
        headers: headers,
        options: options,
        queueWait: _queueWait,
        scope: scope,
        discovery: _discovery,
        publish: ExtensionUtils.networkObserver(),
      );
    }

    jsRegisterSetting(dynamic args) async {
      args[0]['package'] = extension.package;

      return DatabaseService.registerExtensionSetting(
        ExtensionSetting()
          ..package = extension.package
          ..title = args[0]['title'] as String
          ..key = args[0]['key'] as String
          ..value = args[0]['value'] as String?
          ..type = ExtensionSetting.stringToType(args[0]['type'] as String)
          ..description = args[0]['description'] as String?
          ..defaultValue = args[0]['defaultValue'] as String
          ..options = jsonEncode(args[0]['options']),
      );
    }

    jsGetMessage(dynamic args) async {
      final setting =
          await DatabaseService.getExtensionSetting(extension.package, args[0] as String);
      return setting?.value ?? setting?.defaultValue;
    }

    jsCleanSettings(dynamic args) async {
      // debugPrint('cleanSettings: ${args[0]}');
      return DatabaseService.cleanExtensionSettings(
          extension.package, List<String>.from(args[0] as Iterable));
    }

    FutureOr<String?> jsQuerySelector(dynamic args) =>
      _documents.read(DomAction.first, args as List<dynamic>);
    FutureOr<String?> jsQueryXPath(dynamic args) =>
      _documents.read(DomAction.xpath, args as List<dynamic>);
    FutureOr<String?> jsRemoveSelector(dynamic args) =>
      _documents.query(DomAction.remove,args[0] as String,args[1] as String);
    FutureOr<String?> jsGetAttributeText(dynamic args) =>
      _documents.read(DomAction.attribute, args as List<dynamic>);
    Future<String?> jsQuerySelectorAll(dynamic args) async =>
      _documents.query(DomAction.all,args['content'] as String,args['selector'] as String);

    final urlSource = extension.package.startsWith('urlsource.');
    // AnimeD23 also ships the bounded public HTML adapter. Its parser gets
    // only a page projection, never access to saved pages or user data.
    if (urlSource || extension.package == 'animed23.com') {
      channel('parsePublicPage',(dynamic args) {
        _checkActive();
        return ExtensionPublicPage.parse(this,args[0] as String,args[1] as String,
            args[2] as String,_activeOperation);
      });
    }
    if (urlSource) {
      channel('savedEpisodePage', (dynamic args) async {
        _checkActive();
        final url = args[0] as String;
        if (url.length > 4096) return '';
        return await DatabaseService.savedEpisodePage(extension.package, url) ?? '';
      });
    }
    channel('getSetting', (dynamic args) => jsGetMessage(args));
    // 日志
    channel('log', (args) => jsLog(args));
    // 请求
    channel('request', (args) => jsRequest(args));
    // 设置
    channel('registerSetting', (args) => jsRegisterSetting(args));
    // 清理扩展设置
    channel('cleanSettings', (dynamic args) => jsCleanSettings(args));
    // xpath 选择器
    channel('queryXPath', (arg) => jsQueryXPath(arg));
    channel('removeSelector', (args) => jsRemoveSelector(args));
    // 获取标签属性
    channel('getAttributeText', (args) => jsGetAttributeText(args));
    channel(
        'querySelectorAll', (dynamic args) => jsQuerySelectorAll(args));
    // css 选择器
    channel('querySelector', (arg) => jsQuerySelector(arg));
    if (_useLegacyJscBridge) {
      handleDartBridge(String channelName, Function fn) {
        jsBridge.setHandler(channelName, (message) async {
          try {
            final args = jsonDecode(message as String);
            final result = await fn(args);
            await jsBridge.sendMessage(channelName, result);
          } catch (e) {
            // Send null so the JS promise resolves instead of hanging forever,
            // which would crash the JavascriptCore runtime on Linux.
            try {
              await jsBridge.sendMessage(channelName, null);
            } catch (_) {}
          }
        });
      }

      jsBridge = JsBridge(jsRuntime: runtime);
      handleDartBridge('cleanSettings$className', jsCleanSettings);
      handleDartBridge('request$className', jsRequest);
      handleDartBridge('log$className', jsLog);
      handleDartBridge('queryXPath$className', jsQueryXPath);
      handleDartBridge('removeSelector$className', jsRemoveSelector);
      handleDartBridge("getAttributeText$className", jsGetAttributeText);
      handleDartBridge('querySelectorAll$className', jsQuerySelectorAll);
      handleDartBridge('querySelector$className', jsQuerySelector);
      handleDartBridge('registerSetting$className', jsRegisterSetting);
      handleDartBridge('getSetting$className', jsGetMessage);
    }
    // 初始化运行扩展
    await _initRunExtension(content);
  }

  Future<void> _initRunExtension(String extScript) async {
    final worker = _tv;
    if (worker != null) {
      await worker.start();
    } else {
      await ExtensionLibraries.install(runtime);
    }
    final bootstrap = await evaluateScript(_useLegacyJscBridge
        ? '''
class Element {
  constructor(content, selector) {
    this.content = content;
    this.selector = selector || "";
  }
  async querySelector(selector) {
    return new Element(await this.execute(), selector);
  }

  async execute(fun) {
    return await handlePromise("querySelector$className",JSON.stringify([this.content, this.selector, fun]));
  }

  async removeSelector(selector) {
    this.content = await handlePromise("removeSelector$className",JSON.stringify([await this.outerHTML, selector]));
    return this;
  }

  async getAttributeText(attr) {
    return await handlePromise("getAttributeText$className",JSON.stringify([await this.outerHTML, this.selector, attr]));
  }

  get text() {
    return this.execute("text");
  }

  get outerHTML() {
    return this.execute("outerHTML");
  }

  get innerHTML() {
    return this.execute("innerHTML");
  }
}
class XPathNode {
  constructor(content, selector) {
    this.content = content;
    this.selector = selector;
  }

  async excute(fun) {
    return await handlePromise("queryXPath$className",JSON.stringify([this.content, this.selector, fun]));
  }

  get attr() {
    return this.excute("attr");
  }

  get attrs() {
    return this.excute("attrs");
  }

  get text() {
    return this.excute("text");
  }
  
  get allHTML() {
    return this.excute("allHTML");
  }

  get outerHTML() {
    return this.excute("outerHTML");
  }
}

// 重写 console.log
console.log = function (message) {
  if (typeof message === "object") {
    message = JSON.stringify(message);
  }
  DartBridge.sendMessage("log$className", JSON.stringify([message.toString()]));
};
class Extension {
  package = ${jsonEncode(extension.package)};
  name = ${jsonEncode(extension.name)};
  // 在 load 中注册的 keys
  settingKeys = [];
  
  querySelector(content, selector) {
    return new Element(content, selector);
  }
   async request(url, options) {
    options = options || {};
    options.headers = options.headers || {};
    const miruUrl = options.headers["Miru-Url"] || ${jsonEncode(extension.webSite)};
    options.method = options.method || "get";
    const message = await handlePromise("request$className",JSON.stringify([miruUrl + url, options,${jsonEncode(extension.package)}]));
    try {
      return JSON.parse(message);
    }catch(e){
      return message;
    }
  }
  queryXPath(content, selector) {
    return new XPathNode(content, selector);
  }
  async querySelectorAll(content, selector) {
    const arg = await handlePromise("querySelectorAll$className",JSON.stringify({content:content, selector:selector}));
    const message = JSON.parse(arg);
    const elements = [];
    for(const e of message){
      elements.push(new Element(e, selector));
    }
    return elements;
  }
  async getAttributeText(content, selector, attr) {
    const waitForChange  = new Promise(resolve=>{DartBridge.setHandler("getAttributeText$className", async (arg) => {
      resolve(arg);
    })});
    DartBridge.sendMessage("getAttributeText$className",  JSON.stringify([content, selector, attr]));
    const elements = await waitForChange;
    return elements;
  }
  latest(page) {
    throw new Error("not implement latest");
  }
  search(kw, page, filter) {
    throw new Error("not implement search");
  }
  createFilter(filter){
    throw new Error("not implement createFilter");
  }
  detail(url) {
    throw new Error("not implement detail");
  }
  watch(url) {
    throw new Error("not implement watch");
  }
  checkUpdate(url) {
    throw new Error("not implement checkUpdate");
  }
  async getSetting(key) {
    return await handlePromise("getSetting$className",JSON.stringify([key]));
  }
  async registerSetting(settings) {
    console.log(JSON.stringify([settings]));
    this.settingKeys.push(settings.key);
    return await handlePromise("registerSetting$className",JSON.stringify([settings]));
  }
  async load() {}
}
async function handlePromise(channelName,message){
  const waitForChange  = new Promise(resolve=>{DartBridge.setHandler(channelName, async (arg) => {
    resolve(arg);
  })});
  DartBridge.sendMessage(channelName,  message);
  return await waitForChange
}
async function stringify(callback) {
  const data = await callback();
  return typeof data === "object" ? JSON.stringify(data) : data;
}



            '''
        : '''
          // 重写 console.log
          var window = (global = globalThis);
          class Element {
            // Reuse only small immutable answers for the last large source.
            // Avoid serializing that same document across the bridge on every read.
            static async select(channel, content, selector, field) {
              const cache = Element.reads;
              if (!cache || typeof content !== "string" ||
                  content.length < 8192 || content.length > 524288 ||
                  typeof selector !== "string" || selector.length > 1024) {
                return sendMessage(channel, JSON.stringify([content, selector, field]));
              }
              const key = JSON.stringify([channel, selector, field]);
              const reuse = cache.source === content;
              if (!reuse) {
                cache.source = content;
                cache.values.clear();
              }
              if (cache.values.has(key)) return cache.values.get(key);
              const value = await sendMessage(channel,
                JSON.stringify([reuse ? null : content, selector, field, true]));
              if (cache.source === content && cache.values.size < 32 &&
                  typeof value === "string" && value.length <= 4096 && key.length <= 2048) {
                cache.values.set(key, value);
              }
              return value;
            }

            constructor(content, selector) {
              this.content = content;
              this.selector = selector || "";
            }

            async querySelector(selector) {
              return new Element(await this.excute(), selector);
            }

            async excute(fun) {
              return Element.select("querySelector", this.content, this.selector, fun);
            }

            async removeSelector(selector) {
              this.content = await sendMessage(
                "removeSelector",
                JSON.stringify([await this.outerHTML, selector])
              );
              return this;
            }

            async getAttributeText(attr) {
              return await sendMessage(
                "getAttributeText",
                JSON.stringify([await this.outerHTML, this.selector, attr])
              );
            }

            get text() {
              return this.excute("text");
            }

            get outerHTML() {
              return this.excute("outerHTML");
            }

            get innerHTML() {
              return this.excute("innerHTML");
            }
          }
          class XPathNode {
            constructor(content, selector) {
              this.content = content;
              this.selector = selector;
            }

            async excute(fun) {
              return Element.select("queryXPath", this.content, this.selector, fun);
            }

            get attr() {
              return this.excute("attr");
            }

            get attrs() {
              return this.excute("attrs");
            }

            get text() {
              return this.excute("text");
            }
            
            get allHTML() {
              return this.excute("allHTML");
            }

            get outerHTML() {
              return this.excute("outerHTML");
            }
          }

          
          console.log = function (message) {
            if (typeof message === "object") {
              message = JSON.stringify(message);
            }
            sendMessage("log", JSON.stringify([message.toString()]));
          };
          class Extension {
            get supportsGuardedMp4() { return true; }
            package = ${jsonEncode(extension.package)};
            name = ${jsonEncode(extension.name)};
            // 在 load 中注册的 keys
            settingKeys = [];
            pendingSettings = [];
            async parsePublicPage(html, url, origin) {
              return sendMessage("parsePublicPage", JSON.stringify([html, url, origin]));
            }
            async savedEpisodePage(url) {
              if (!this.package.startsWith('urlsource.')) return '';
              return sendMessage("savedEpisodePage", JSON.stringify([url]));
            }
            async request(url, options) {
              options = options || {};
              options.headers = options.headers || {};
              const miruUrl = options.headers["Miru-Url"] || ${jsonEncode(extension.webSite)};
              options.method = options.method || "get";
              const res = await sendMessage(
                "request",
                JSON.stringify([miruUrl + url, options])
              );
              try {
                return JSON.parse(res);
              } catch (e) {
                return res;
              }
            }
            querySelector(content, selector) {
              return new Element(content, selector);
            }
            queryXPath(content, selector) {
              return new XPathNode(content, selector);
            }
            async querySelectorAll(content, selector) {
              let elements = [];
              JSON.parse(
                await sendMessage("querySelectorAll", JSON.stringify({content:content,selector:selector}))
              ).forEach((e) => {
                elements.push(new Element(e, selector));
              });
              return elements;
            }
            async getAttributeText(content, selector, attr) {
              return Element.select("getAttributeText", content, selector, attr);
            }
            popular(page) {
              throw new Error("not implement popular");
            }
            latest(page) {
              throw new Error("not implement latest");
            }
            search(kw, page, filter) {
              throw new Error("not implement search");
            }
            createFilter(filter){
              throw new Error("not implement createFilter");
            }
            detail(url) {
              throw new Error("not implement detail");
            }
            watch(url) {
              throw new Error("not implement watch");
            }
            checkUpdate(url) {
              throw new Error("not implement checkUpdate");
            }
            async getSetting(key) {
              return sendMessage("getSetting", JSON.stringify([key]));
            }
            async registerSetting(settings) {
              console.log(JSON.stringify([settings]));
              this.settingKeys.push(settings.key);
              // Serialize writes: several extensions call registerSetting without await.
              const previous = this.pendingSettings[this.pendingSettings.length - 1];
              const pending = Promise.resolve(previous).then(() =>
                sendMessage("registerSetting", JSON.stringify([settings])));
              this.pendingSettings.push(pending);
              return pending;
            }
            async load() {}
          }

          async function stringify(callback) {
            Element.reads = {source: null, values: new Map()};
            try {
              const data = await callback();
              return typeof data === "object" ? JSON.stringify(data) : data;
            } finally {
              Element.reads = null;
            }
          }
    ''', bootstrap: true);

    if (bootstrap.isError) throw StateError(bootstrap.stringResult);
    final ext = extScript.replaceAll(RegExp(r'export default class.*'),
        'class $className extends Extension {');

    final fallback = isStoreEdition ? '' : await cuevanaDetailFallback(extension);
    final completed = await evaluateScript('''
      $ext
      var ${className}Instance = new $className();
      (async () => {
        await ${className}Instance.load();
        ${fallback.isEmpty ? '' : '((original) => { $fallback })(${className}Instance);'}
        await Promise.all(${className}Instance.pendingSettings);
        await sendMessage("cleanSettings", JSON.stringify([${className}Instance.settingKeys]));
        return "initialized";
      })();
    ''', timeout: const Duration(seconds: 10));
    if (completed.isError || completed.stringResult != 'initialized') {
      throw StateError('Extension initialization failed: ${completed.stringResult}');
    }
    isinit = true;
  }

  // 清理 cookie
  Future<void> cleanCookie() async {
    await MiruRequest.cleanCookie(extension.webSite);
  }

  /// 添加 cookie
  /// key=value; key=value
  Future<void> setCookie(String cookies) async {
    await MiruRequest.setCookie(cookies, extension.webSite);
  }

  // 列出所有的 cookie
  Future<String> listCookie() async {
    return await MiruRequest.getCookie(extension.webSite);
  }

  Future<T> runExtension<T>(Future<T> Function() fun) {
    final scope = DiscoverCancellation.current;
    final wait = Stopwatch()..start();
    return _operations.run(() async {
      _idle?.cancel();
      _idle = null;
      _queueWait = (scope?.queueWait ?? Duration.zero) + wait.elapsed;
      _checkActive();
      scope?.throwIfCancelled();
      final operation = DiscoverCancellation(background:scope?.background??false);
      void Function()? detach;
      try {
        if (_deferred && !isinit) {
          // The same operation queue serializes initialization and all JS work.
          // A second caller never creates another VM for this service.
          await _startRuntime(_deferredScript!);
          _deferred = false;
        }
        _checkActive();
        scope?.throwIfCancelled();
        _discovery = scope != null;
        _activeOperation = operation;
        if (_runtimeCreated) operation.onCancel(_cancel);
        detach = scope?.onCancel(operation.cancel);
        final result = await fun();
        _checkActive();
        scope?.throwIfCancelled();
        return result;
      } catch (e) {
        if (e is TimeoutException) operation.cancel(e);
        if (!_retired && scope?.cancelled != true) {
          ExtensionUtils.addLog(extension, ExtensionLogLevel.error, e.toString());
        }
        rethrow;
      } finally {
        _queueWait = Duration.zero;
        detach?.call();
        _clearDocuments();
        _activeOperation = null;
        _discovery = false;
        if (operation.cancelled && _runtimeCreated) {
          // Recreate lazily for the next caller, never replay this operation.
          _deferred = !_retired && _deferredScript != null;
          await _closeRuntime();
        } else {
          _releaseWhenIdle();
        }
      }
    });
  }

  /// Settings must run load() before querying the registered fields.
  Future<void> ensureReady() => runExtension(() async {});

  Future<void> retire() => _retirement ??= _retire();

  Future<void> _retire() async {
    _retired = true;
    _deferredScript = null;
    _activeOperation?.cancel(StateError('The extension is inactive.'));
    // Teardown must also run if the caller cancelled its Discover generation.
    await DiscoverCancellation().run(() => _operations.run(_closeRuntime));
  }

  Future<void> _closeRuntime() async {
    if (!_runtimeCreated) return;
    _runtimeCreated = false;
    isinit = false;
    _imported?.close();
    _imported = null;
    _idle?.cancel();
    _idle = null;
    final worker = _tv;
    _tv = null;
    if (worker != null) {
      await worker.close();
    } else {
      await runtime.close();
    }
  }

  void _checkActive() {
    if (_retired) throw StateError('The extension is inactive.');
  }

  // Keep the runtime occupied until handlePromise settles; the outer
  // scheduler can time out the UI without starting a second JS operation.
  Duration get _promiseTimeout => !_discovery
      ? const Duration(seconds: 60) : const Duration(seconds: 20);

  Future<Map<String, String>> get _defaultHeaders async {
    return {
      "Referer": _cuurentRequestUrl,
      "User-Agent": JiruHubStorage.getUASetting().toString(),
      if (!publicOnly) "Cookie": await listCookie(),
    };
  }

  void _preparePublicCovers(List<ExtensionListItem> items) {
    final defaults = <String, String>{
      'User-Agent': JiruHubStorage.getUASetting().toString(),
      'Referer': extension.webSite,
    };
    // Share immutable defaults per destination protocol for this page.
    // Never obtain authenticated cookies for browsing artwork.
    Map<String, String>? safe(String url) {
      final headers = PublicCoverRequest.headers(url, defaults);
      return headers == null ? null : Map.unmodifiable(headers);
    }
    final https = safe('https://cover.invalid');
    final http = safe('http://cover.invalid');
    for (final item in items) {
      final address = PublicCoverRequest.url(item.cover);
      if (address == null) {
        item.headers = null;
      } else if (item.headers != null) {
        item.headers = PublicCoverRequest.headers(address, item.headers);
      } else {
        item.headers = Uri.parse(address).scheme == 'https' ? https : http;
      }
    }
  }

  // A single catalog operation may issue several requests, so measure its
  // final parse once, without attributing it to an arbitrary host.
  Future<List<ExtensionListItem>> _parseCatalog(String payload) async {
    final clock = Stopwatch()..start();
    try {
      final items = await _documents.decode(payload, ExtensionParser.catalog);
      if (publicOnly) {
        // Missing or unusable artwork must not hide a valid catalogue.
        for (var i = 0; i < items.length; i++) {
          final item = items[i];
          if (item.cover != null && !ImportedExtension.web(item.cover!)) {
            items[i] = ExtensionListItem.fromJson(item.toJson()..remove('cover'));
          }
        }
      }
      _preparePublicCovers(items);
      return items;
    } finally {
      ExtensionUtils.addLog(extension, ExtensionLogLevel.info,
          'Procesamiento del catálogo (JSON y portadas): ${clock.elapsedMicroseconds} µs');
    }
  }

  Future<List<ExtensionListItem>> latest(int page) =>
      _catalogCall('${className}Instance.latest($page)');

  Future<List<ExtensionListItem>> probeUrlCatalog({bool custom = false}) {
    final instance = '${className}Instance';
    if (!custom) return _catalogCall('$instance.probeCatalog()');
    // Apply the same sample check to the author's latest/detail overrides.
    // Testing a fresh GenericReader here would silently ignore their edits.
    return _catalogCall('''(() => {
      const source = $instance;
      for (const key of ['latest', 'search', 'detail', 'watch']) {
        if (typeof source[key] !== 'function' || source[key] === Extension.prototype[key]) {
          throw Error('ERI_INVALID_METHODS');
        }
      }
      return GenericReader.prototype.probeCatalog.call(source);
    })()''');
  }

  Future<List<ExtensionListItem>> _catalogCall(String expression) {
    return runExtension(() async {
      final jsResult = await evaluateScript(_useLegacyJscBridge
            ? expression
            : 'stringify(()=>$expression)');

      if (jsResult.isError) throw StateError(jsResult.stringResult);
      return _parseCatalog(jsResult.stringResult);
    });
  }

  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    return runExtension(() async {
      final jsResult = await evaluateScript(_useLegacyJscBridge
            ? '${className}Instance.search(${jsonEncode(kw)},$page,${filter == null ? null : jsonEncode(filter)})'
            : 'stringify(()=>${className}Instance.search(${jsonEncode(kw)},$page,${filter == null ? null : jsonEncode(filter)}))');
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      return _parseCatalog(jsResult.stringResult);
    });
  }

  Future<Map<String, ExtensionFilter>> createFilter({
    Map<String, List<String>>? filter,
  }) async {
    late String eval;
    if (filter == null) {
      eval = _useLegacyJscBridge
          ? '${className}Instance.createFilter()'
          : 'stringify(()=>${className}Instance.createFilter())';
    } else {
      eval = _useLegacyJscBridge
          ? '${className}Instance.createFilter(${jsonEncode(filter)})'
          : 'stringify(()=>${className}Instance.createFilter(${jsonEncode(filter)}))';
    }
    return runExtension(() async {
      final jsResult = await evaluateScript(eval);
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = await _documents.decode<Object?>(jsResult.stringResult,jsonDecode) as Map<String, dynamic>;
      return result.map(
        (key, value) => MapEntry(
          key,
          ExtensionFilter.fromJson(value as Map<String, dynamic>),
        ),
      );
    });
  }

  Future<ExtensionDetail> detail(String url) async {
    return runExtension(() async {
      final jsResult = await evaluateScript(_useLegacyJscBridge
            ? '${className}Instance.detail("$url")'
            : 'stringify(()=>${className}Instance.detail(${jsonEncode(url)}))');
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = await _documents.decode(jsResult.stringResult,ExtensionParser.detail);
      result.headers ??= await _defaultHeaders;
      return result;
    });
  }

  Future<Object?> watch(String url) async {
    final result = await _watch(url);
    if (!isTvEdition) return result;
    if (result is! ExtensionBangumiWatch) throw const TvVideoUnavailable();
    return TvPlayback.select(result, _watch, episode: url, active: () => !_retired);
  }

  /// Resolve one advertised server without recursively probing nested lists.
  Future<ExtensionBangumiWatch> nativeMirror(String url) async {
    if (!isTvEdition) throw const TvVideoUnavailable();
    final result = await _watch(url);
    if (result is! ExtensionBangumiWatch) throw const TvVideoUnavailable();
    return TvPlayback.onlyNative(result);
  }

  /// Prefer a provider's download endpoint when supplied. Its null/false result
  /// means unavailable and never falls back to watch(). Older extensions can
  /// return direct media through watch(), retaining any explicit opt-out.
  /// Neither path invokes the browser-only playback extractor for downloads.
  Future<Object?> watchForDownload(String url) => isTvEdition ? Future.value() : _watch(url, forDownload: true);

  Future<Object?> _watch(String url, {bool forDownload = false}) async {
    return runExtension(() async {
      final jsResult = await evaluateScript(_useLegacyJscBridge
            ? '${className}Instance.watch(${jsonEncode(url)})'
            : forDownload && extension.type == ExtensionType.bangumi
              ? 'stringify(()=>typeof ${className}Instance.downloadEpisode === "function"'
                '? ${className}Instance.downloadEpisode(${jsonEncode(url)})'
                ': ${className}Instance.watch(${jsonEncode(url)}))'
              : 'stringify(()=>${className}Instance.watch(${jsonEncode(url)}))');
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final decoded = await _documents.decode<Object?>(jsResult.stringResult,jsonDecode);
      if (forDownload && (decoded == null || decoded == false)) return null;
      final data = decoded as Map<String, dynamic>;

      switch (extension.type) {
        case ExtensionType.bangumi:
          final result = ExtensionBangumiWatch.fromJson(data);
          if (forDownload && EpisodePlaybackOptions.alternateMp4(result.url)) {
            return null;
          }
          if (publicOnly) ImportedExtension.validatePlayback(result);
          if (!isTvEdition && !forDownload && result.type == ExtensionWatchBangumiType.browser) {
            final resolved = await PublicVideoResolver.resolve(
              result.url,
              isActive: () => !_retired,
              cancellation: _activeOperation,
            );
            if (resolved != null && resolved.type != ExtensionWatchBangumiType.browser) {
              if (publicOnly) {
                ImportedExtension.validatePlayback(resolved);
                resolved.publicStreams = resolved.publicStreams.where(ImportedExtension.playable).toList();
              }
              return resolved;
            }
          }
          if (forDownload) {
            // Default cookies belong to the provider origin, not the media CDN.
            final defaults = <String, String>{
              'User-Agent': JiruHubStorage.getUASetting().toString(),
            };
            result.headers ??= Map.of(defaults);
            for (final alternative in result.downloadAlternatives) {
              alternative.headers ??= Map.of(defaults);
            }
          } else {
            // A runtime may only fall back to the episode the user opened.
            if (!isTvEdition && result.type == ExtensionWatchBangumiType.mp4 &&
                data['browserFallbackUrl'] == url && ImportedExtension.web(url) &&
                ImportedExtension.web(extension.webSite) &&
                Uri.parse(url).origin == Uri.parse(extension.webSite).origin) {
              result.browserFallbackUrl = url;
            }
            result.serverChoices = ServerChoices.read(data['serverChoices']);
            EpisodePlaybackOptions.attachAlternatives(
              result, data['playbackAlternatives'], metadata: data,
            );
            if (publicOnly) {
              result.publicStreams = result.publicStreams.where(ImportedExtension.playable).toList();
            }
            result.headers ??= await _defaultHeaders;
          }
          return result;
        case ExtensionType.manga:
          final result = ExtensionMangaWatch.fromJson(data);
          result.headers ??= await _defaultHeaders;
          return result;
        default:
          return ExtensionFikushonWatch.fromJson(data);
      }
    });
  }

  Future<String> checkUpdate(Object? url) async {
    return runExtension(() async {
      final jsResult = await evaluateScript(
            'stringify(()=>${className}Instance.checkUpdate(${jsonEncode(url)}))');
      return jsResult.stringResult;
    });
  }
}
