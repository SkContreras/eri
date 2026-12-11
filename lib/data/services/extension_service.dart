import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:quickjs_engine/extensions/fetch.dart';
import 'package:get/get.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:jiruhub/data/services/extension_jscore_plugin.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';

class ExtensionService {
  ExtensionService();

  /// Register metadata without constructing a QuickJS VM. The script snapshot
  /// matches the installed version even if a watcher update is still pending.
  ExtensionService.deferred(Extension ext, {required String script})
      : _deferredScript = script, _deferred = true {
    _configure(ext);
  }

  String? _deferredScript;
  bool _deferred = false;
  bool _runtimeCreated = false;

  bool get isAvailable => !_retired && (isinit || _deferred);

  static const bool _useLegacyJscBridge = false;
  late ExtensionJavascriptRuntime runtime;
  late Extension extension;
  String _cuurentRequestUrl = '';
  String evalString = '';
  late JsBridge jsBridge;
  static Map<dynamic, dynamic> evalMap = {};
  String className = '';
  bool isinit = false;
  final _operations = ExtensionOperationQueue();
  bool _retired = false;
  DiscoverCancellation? _activeDiscovery;
  void _configure(Extension ext) {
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
    final content = script ?? await File(
      '${ExtensionUtils.extensionsDir}/${extension.package}.js',
    ).readAsString();
    await _startRuntime(content);
    return this;
  }

  Future<void> _startRuntime(String content) async {
    _checkActive();
    // 初始化runtime
    // Experimental branch: use the same QuickJS-NG engine and direct bridge.
    runtime = ExtensionJavascriptRuntime();
    _runtimeCreated = true;
    final initialization = DiscoverCancellation();
    _activeDiscovery = initialization;
    try {
      await runtime.run(() => _initializeRuntime(content));
    } catch (_) {
      // No caller owns this runtime until initialization succeeds. Cancel any
      // load() requests before releasing the partially initialized native VM.
      initialization.cancel('Extension initialization failed');
      if (!_deferred) _retired = true;
      isinit = false;
      try { await runtime.close(); } catch (_) {}
      _runtimeCreated = false;
      rethrow;
    } finally {
      _activeDiscovery = null;
    }
  }

  Future<void> _initializeRuntime(String content) async {
    await runtime.enableFetch();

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
      final scope = _activeDiscovery;
      scope?.throwIfCancelled();
      final url = args[0] as String;
      final options = Map<String, dynamic>.from(args[1] as Map);
      _cuurentRequestUrl = url;
      final headers = Map<String, dynamic>.from(options['headers'] as Map? ?? {});
      if (headers['User-Agent'] == null) {
        headers['User-Agent'] = JiruHubStorage.getUASetting();
      }

      final method = options['method'] as String? ?? 'get';
      final requestBody = options['data'];

      if (options['publicSource'] == true) {
        if (method.toLowerCase() != 'get' || requestBody != null) {
          throw const SourcePageException('unsupported');
        }
        return PublicSourcePage.read(url, referer: headers['Referer'] as String?,
            cancellation: scope);
      }

      final log = ExtensionNetworkLog(
        extension: extension,
        url: url,
        method: method,
        requestHeaders: headers,
      );
      final key = UniqueKey().toString();
      ExtensionUtils.addNetworkLog(
        key,
        log,
      );

      final requested = options['timeoutMs'];
      final requestedMs = requested is int && requested > 0 ? requested : null;
      final timeoutMs = scope == null ? requestedMs :
          (requestedMs == null || requestedMs > 12000 ? 12000 : requestedMs);
      final cancel = timeoutMs != null || scope != null ? CancelToken() : null;
      final detach = scope?.onCancel((reason) => cancel?.cancel(reason));
      final timer = timeoutMs == null ? null : Timer(
          Duration(milliseconds: timeoutMs), () => cancel?.cancel('Request timed out'));
      try {
        final res = await dio.request<String>(
          url,
          data: requestBody,
          cancelToken: cancel,
          queryParameters: Map<String, dynamic>.from(options['queryParameters'] as Map? ?? {}),
          options: Options(
            headers: headers,
            method: method,
          ),
        );
        log.requestHeaders = res.requestOptions.headers;
        log.responseBody = res.data;
        log.responseHeaders = res.headers.map.map(
          (key, value) => MapEntry(
            key,
            value.join(';'),
          ),
        );
        log.statusCode = res.statusCode;

        ExtensionUtils.addNetworkLog(
          key,
          log,
        );
        return res.data;
      } on DioException catch (e) {
        log.url = e.requestOptions.uri.toString();
        log.requestHeaders = e.requestOptions.headers;
        log.responseBody = e.response?.data?.toString();
        log.responseHeaders = e.response?.headers.map.map(
          (key, value) => MapEntry(
            key,
            value.join(';'),
          ),
        );
        log.statusCode = e.response?.statusCode;
        ExtensionUtils.addNetworkLog(
          key,
          log,
        );
        rethrow;
      } finally {
        timer?.cancel();
        detach?.call();
      }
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

    jsQuerySelector(dynamic args) {
      final content = args[0];
      final selector = args[1];
      final fun = args[2];

      final doc = parse(content as String).querySelector(selector as String);
      String result = '';
      switch (fun) {
        case 'text':
          result = doc?.text ?? '';
        case 'outerHTML':
          result = doc?.outerHtml ?? '';
        case 'innerHTML':
          result = doc?.innerHtml ?? '';
        default:
          result = doc?.outerHtml ?? '';
      }
      return result;
    }

    jsQueryXPath(args) {
      final content = args[0];
      final selector = args[1];
      final fun = args[2];

      final xpath = HtmlXPath.html(content as String);
      final result = xpath.queryXPath(selector as String);
      String returnVal = '';
      switch (fun) {
        case 'attr':
          returnVal = result.attr ?? '';
        case 'attrs':
          returnVal = jsonEncode(result.attrs);
        case 'text':
          returnVal = result.node?.text ?? '';
        case 'allHTML':
          returnVal = result.nodes
              .map((e) => (e.node as Element).outerHtml)
              .toList()
              .toString();
        case 'outerHTML':
          returnVal = (result.node?.node as Element).outerHtml;
        default:
          returnVal = result.node?.text ?? "";
      }
      return returnVal;
    }

    jsRemoveSelector(dynamic args) {
      final content = args[0];
      final selector = args[1];
      final doc = parse(content as String);
      doc.querySelectorAll(selector as String).forEach((element) {
        element.remove();
      });
      return doc.outerHtml;
    }

    jsGetAttributeText(args) {
      final content = args[0];
      final selector = args[1];
      final attr = args[2];
      final doc = parse(content as String).querySelector(selector as String);
      return doc?.attributes[attr];
    }

    jsQuerySelectorAll(dynamic args) async {
      final content = args["content"];
      final selector = args["selector"];
      final doc = parse(content as String).querySelectorAll(selector as String);
      final elements = jsonEncode(doc.map((e) {
        return e.outerHtml;
      }).toList());
      return elements;
    }

    if (extension.package.startsWith('urlsource.')) {
      runtime.onMessage('savedEpisodePage', (dynamic args) async {
        _checkActive();
        final url = args[0] as String;
        if (url.length > 4096) return '';
        return await DatabaseService.savedEpisodePage(extension.package, url) ?? '';
      });
    }
    runtime.onMessage('getSetting', (dynamic args) => jsGetMessage(args));
    // 日志
    runtime.onMessage('log', (args) => jsLog(args));
    // 请求
    runtime.onMessage('request', (args) => jsRequest(args));
    // 设置
    runtime.onMessage('registerSetting', (args) => jsRegisterSetting(args));
    // 清理扩展设置
    runtime.onMessage('cleanSettings', (dynamic args) => jsCleanSettings(args));
    // xpath 选择器
    runtime.onMessage('queryXPath', (arg) => jsQueryXPath(arg));
    runtime.onMessage('removeSelector', (args) => jsRemoveSelector(args));
    // 获取标签属性
    runtime.onMessage('getAttributeText', (args) => jsGetAttributeText(args));
    runtime.onMessage(
        'querySelectorAll', (dynamic args) => jsQuerySelectorAll(args));
    // css 选择器
    runtime.onMessage('querySelector', (arg) => jsQuerySelector(arg));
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

  // Previously imported generic sources embed the adapter in their script.
  // Substitute only the exact shipped implementation, preserving custom edits.
  static Future<String> _currentUrlAdapter(String script) async {
    final header = RegExp(r'^const sourceUrl = (".*");\r?\nconst sourceName = (".*");',
        multiLine: true).firstMatch(script);
    if (header == null) return script;
    final body = script.substring(header.end).replaceAll('\r\n', '\n');
    const declarations = 'const sourceUrl = __ERI_SOURCE_URL__;\nconst sourceName = __ERI_SOURCE_NAME__;';
    if (sha256.convert(utf8.encode(declarations + body)).toString() !=
        'af0dd73a084e50e19856990b50060f004cb9691be8d6b0ea3bfb2247173a1c6f') return script;
    final current = await rootBundle.loadString('assets/js/url_source_adapter.js');
    return script.substring(0, header.start) + current.replaceAllMapped(
      RegExp(r'__ERI_SOURCE_(URL|NAME)__'), (match) => header[match[1] == 'URL' ? 1 : 2]!);
  }

  Future<void> _initRunExtension(String extScript) async {
    if (extension.package.startsWith('urlsource.')) extScript = await _currentUrlAdapter(extScript);
    final cryptoJs = await rootBundle.loadString('assets/js/CryptoJS.min.js');
    final jsencrypt = await rootBundle.loadString('assets/js/jsencrypt.min.js');
    final md5 = await rootBundle.loadString('assets/js/md5.min.js');
    final bootstrap = runtime.evaluate(_useLegacyJscBridge
        ? '''
$cryptoJs
$jsencrypt
$md5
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
  return typeof data === "object" ? JSON.stringify(data,0,2) : data;
}



            '''
        : '''
          // 重写 console.log
          var window = (global = globalThis);
          $cryptoJs
          $jsencrypt
          $md5
          class Element {
            constructor(content, selector) {
              this.content = content;
              this.selector = selector || "";
            }

            async querySelector(selector) {
              return new Element(await this.excute(), selector);
            }

            async excute(fun) {
              return await sendMessage(
                "querySelector",
                JSON.stringify([this.content, this.selector, fun])
              );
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
              return await sendMessage(
                "queryXPath",
                JSON.stringify([this.content, this.selector, fun])
              );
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
            package = ${jsonEncode(extension.package)};
            name = ${jsonEncode(extension.name)};
            // 在 load 中注册的 keys
            settingKeys = [];
            pendingSettings = [];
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
              return await sendMessage(
                "getAttributeText",
                JSON.stringify([content, selector, attr])
              );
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
            const data = await callback();
            return typeof data === "object" ? JSON.stringify(data,0,2) : data;
          }
    ''');

    if (bootstrap.isError) throw StateError(bootstrap.stringResult);
    final ext = extScript.replaceAll(RegExp(r'export default class.*'),
        'class $className extends Extension {');

    final initialize = runtime.evaluate('''
      $ext
      var ${className}Instance = new $className();
      (async () => {
        await ${className}Instance.load();
        await Promise.all(${className}Instance.pendingSettings);
        await sendMessage("cleanSettings", JSON.stringify([${className}Instance.settingKeys]));
        return "initialized";
      })();
    ''');
    final completed = await runtime.handlePromise(initialize,
      timeout: const Duration(seconds: 10));
    if (completed.isError || completed.stringResult != 'initialized') {
      throw StateError('Extension initialization failed: ${completed.stringResult}');
    }
    isinit = true;
  }

  // 清理 cookie
  cleanCookie() async {
    await MiruRequest.cleanCookie(extension.webSite);
  }

  /// 添加 cookie
  /// key=value; key=value
  setCookie(String cookies) async {
    await MiruRequest.setCookie(cookies, extension.webSite);
  }

  // 列出所有的 cookie
  Future<String> listCookie() async {
    return await MiruRequest.getCookie(extension.webSite);
  }

  Future<T> runExtension<T>(Future<T> Function() fun) {
    final scope = DiscoverCancellation.current;
    return _operations.run(() async {
      _checkActive();
      scope?.throwIfCancelled();
      try {
        if (_deferred && !isinit) {
          // The same operation queue serializes initialization and all JS work.
          // A second caller never creates another VM for this service.
          await _startRuntime(_deferredScript!);
          _deferredScript = null;
          _deferred = false;
        }
        _checkActive();
        scope?.throwIfCancelled();
        _activeDiscovery = scope;
        final result = await fun();
        _checkActive();
        scope?.throwIfCancelled();
        return result;
      } catch (e) {
        if (!_retired && scope?.cancelled != true) {
          ExtensionUtils.addLog(extension, ExtensionLogLevel.error, e.toString());
        }
        rethrow;
      } finally {
        _activeDiscovery = null;
      }
    });
  }

  /// Settings must run load() before querying the registered fields.
  Future<void> ensureReady() => runExtension(() async {});

  Future<void> retire() async {
    if (_retired) return;
    _retired = true;
    _deferredScript = null;
    // A cold service owns no native resources. An in-flight initialization
    // or operation is allowed to settle before its VM is closed.
    await _operations.run(() async {
      if (_runtimeCreated) {
        await runtime.close();
        _runtimeCreated = false;
      }
      isinit = false;
    });
  }

  void _checkActive() {
    if (_retired) throw StateError('The extension is inactive.');
  }

  // Keep the runtime occupied until handlePromise settles; the outer
  // scheduler can time out the UI without starting a second JS operation.
  Duration get _promiseTimeout => _activeDiscovery == null
      ? const Duration(seconds: 60) : const Duration(seconds: 20);

  Future<Map<String, String>> get _defaultHeaders async {
    return {
      "Referer": _cuurentRequestUrl,
      "User-Agent": JiruHubStorage.getUASetting().toString(),
      "Cookie": await listCookie(),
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

  Future<List<ExtensionListItem>> latest(int page) async {
    return runExtension(() async {
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(_useLegacyJscBridge
            ? '${className}Instance.latest($page)'
            : 'stringify(()=>${className}Instance.latest($page))'),
        timeout: _promiseTimeout,
      );

      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = (jsonDecode(jsResult.stringResult) as List)
          .map((e) => ExtensionListItem.fromJson(e as Map<String, dynamic>)).toList();
      _preparePublicCovers(result);
      return result;
    });
  }

  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    return runExtension(() async {
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(_useLegacyJscBridge
            ? '${className}Instance.search(${jsonEncode(kw)},$page,${filter == null ? null : jsonEncode(filter)})'
            : 'stringify(()=>${className}Instance.search(${jsonEncode(kw)},$page,${filter == null ? null : jsonEncode(filter)}))'),
        timeout: _promiseTimeout,
      );
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = (jsonDecode(jsResult.stringResult) as List)
          .map((e) => ExtensionListItem.fromJson(e as Map<String, dynamic>)).toList();
      _preparePublicCovers(result);
      return result;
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
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(eval),
        timeout: _promiseTimeout,
      );
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = jsonDecode(jsResult.stringResult) as Map<String, dynamic>;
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
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(_useLegacyJscBridge
            ? '${className}Instance.detail("$url")'
            : 'stringify(()=>${className}Instance.detail(${jsonEncode(url)}))'),
        timeout: _promiseTimeout,
      );
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final result = ExtensionDetail.fromJson(jsonDecode(jsResult.stringResult) as Map<String, dynamic>);
      result.headers ??= await _defaultHeaders;
      return result;
    });
  }

  Future<Object?> watch(String url) => _watch(url);

  /// Prefer a provider's download endpoint when supplied. Its null/false result
  /// means unavailable and never falls back to watch(). Older extensions can
  /// return direct media through watch(), retaining any explicit opt-out.
  /// Neither path invokes the browser-only playback extractor for downloads.
  Future<Object?> watchForDownload(String url) => _watch(url, forDownload: true);

  Future<Object?> _watch(String url, {bool forDownload = false}) async {
    return runExtension(() async {
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(_useLegacyJscBridge
            ? '${className}Instance.watch("$url")'
            : forDownload && extension.type == ExtensionType.bangumi
              ? 'stringify(()=>typeof ${className}Instance.downloadEpisode === "function"'
                '? ${className}Instance.downloadEpisode(${jsonEncode(url)})'
                ': ${className}Instance.watch(${jsonEncode(url)}))'
              : 'stringify(()=>${className}Instance.watch(${jsonEncode(url)}))'),
        timeout: _promiseTimeout,
      );
      if (jsResult.isError) throw StateError(jsResult.stringResult);
      final decoded = jsonDecode(jsResult.stringResult);
      if (forDownload && (decoded == null || decoded == false)) return null;
      final data = decoded as Map<String, dynamic>;

      switch (extension.type) {
        case ExtensionType.bangumi:
          final result = ExtensionBangumiWatch.fromJson(data);
          if (!forDownload && result.type == ExtensionWatchBangumiType.browser) {
            final resolved = await PublicVideoResolver.resolve(
              result.url,
              isActive: () => !_retired && _activeDiscovery?.cancelled != true,
            );
            if (resolved != null && resolved.type != ExtensionWatchBangumiType.browser) {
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

  Future<String> checkUpdate(url) async {
    return runExtension(() async {
      final jsResult = await runtime.handlePromise(
        await runtime.evaluateAsync(
            'stringify(()=>${className}Instance.checkUpdate(${jsonEncode(url)}))'),
        timeout: _promiseTimeout,
      );
      return jsResult.stringResult;
    });
  }
}
