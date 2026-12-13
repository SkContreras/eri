import 'dart:async';
import 'dart:convert';

import 'package:csslib/parser.dart' show Message, parseSelectorGroup;
import 'package:csslib/visitor.dart' show SelectorGroup;
import 'package:html/dom.dart';
import 'package:html/parser.dart' show parse;
// html 0.15.6 exposes only String selectors publicly. Its own evaluator
// preserves combinators, escaping and pseudo-class behavior for compiled CSS.
// ignore: implementation_imports
import 'package:html/src/query_selector.dart' show SelectorEvaluator;
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/models/extension.dart';

enum DomAction { first, all, attribute, remove, xpath }

/// An operation owns its parser data. Closing it revokes queued work, and
/// drops any cached DOM even if its VM stays alive for the next operation.
class ExtensionParser {
  ExtensionParser({
    ExtensionParsePool? pool,
    DiscoverCancellation? cancellation,
  }) : _pool = pool ?? ExtensionParsePool.shared,
       _scope = DiscoverCancellation(
         background: cancellation?.background ?? false,
       ) {
    _detach = cancellation?.onCancel(_scope.cancel);
  }

  static const htmlThreshold = 8192, jsonThreshold = 65536;
  static int _next = 0;
  final int _id = ++_next;
  final DiscoverCancellation _scope;
  final ExtensionParsePool _pool;
  void Function()? _detach;
  ExtensionDocuments? _small;
  bool _sent = false;
  String? _lastSource;

  // The synchronous bridge dispatches reads in order even when their results
  // are asynchronous. The fourth field opts into a single per-operation slot.
  FutureOr<String?> read(DomAction action, List<dynamic> args) {
    _scope.throwIfCancelled();
    String? source = args[0] as String?;
    if (args.length == 4 && args[3] == true) {
      if (source == null) {
        source = _lastSource;
      } else {
        _lastSource = source.length <= ExtensionDocuments.maxCharacters
            ? source
            : null;
      }
    }
    if (source == null) {
      throw const FormatException('Missing extension document');
    }
    return query(action, source, args[1] as String, args[2] as String?);
  }

  FutureOr<String?> query(
    DomAction action,
    String html,
    String selector, [
    String? value,
  ]) {
    _scope.throwIfCancelled();
    if (html.length < htmlThreshold) {
      return (_small ??= ExtensionDocuments()).query(
        action,
        html,
        selector,
        value,
      );
    }
    _sent = true;
    return _pool.run(
      this,
      _query(_id, action, html, selector, value),
      cancellation: _scope,
    );
  }

  // Isolate closures are constructed outside an instance method so that
  // they cannot capture the service, its cancellation zone or a native VM.
  static String? Function() _query(
    int id,
    DomAction action,
    String content,
    String selector,
    String? value,
  ) =>
      () => sessionData(
        id,
        ExtensionDocuments.new,
      ).query(action, content, selector, value);

  Future<T> decode<T>(String raw, T Function(String) parse) async {
    _scope.throwIfCancelled();
    if (raw.length < jsonThreshold) return parse(raw);
    return _pool.run(this, _decode(raw, parse), cancellation: _scope);
  }

  static T Function() _decode<T>(String raw, T Function(String) parse) =>
      () => parse(raw);

  static List<ExtensionListItem> catalog(String raw) =>
      (jsonDecode(raw) as List<dynamic>)
          .map((e) => ExtensionListItem.fromJson(e as Map<String, dynamic>))
          .toList();

  static ExtensionDetail detail(String raw) =>
      ExtensionDetail.fromJson(jsonDecode(raw) as Map<String, dynamic>);

  void close() {
    _detach?.call();
    _detach = null;
    _scope.cancel();
    _small = null;
    _lastSource = null;
    if (_sent) _pool.release(_id);
  }
}

class ExtensionDocuments {
  static const maxSelectors = 64, maxDocuments = 3, maxCharacters = 512 * 1024;
  final _documents = <String, Document>{};
  final _selectors = <String, SelectorGroup>{};
  int _characters = 0;
  int parses = 0, compilations = 0;
  int get characters => _characters;
  int get selectorCount => _selectors.length;
  int get documentCount => _documents.length;

  Document _document(String html) {
    final warm = _documents.remove(html);
    if (warm != null) {
      _documents[html] = warm;
      return warm;
    }
    parses++;
    final doc = parse(html);
    if (html.length <= maxCharacters) {
      while (_documents.length >= maxDocuments ||
          _characters + html.length > maxCharacters) {
        final first = _documents.keys.first;
        _characters -= first.length;
        _documents.remove(first);
      }
      _documents[html] = doc;
      _characters += html.length;
    }
    return doc;
  }

  SelectorGroup _selector(String css) {
    final cached = _selectors.remove(css);
    if (cached != null) return _selectors[css] = cached;
    final errors = <Message>[];
    final selector = parseSelectorGroup(css, errors: errors);
    if (selector == null || errors.isNotEmpty) {
      throw FormatException('Invalid selector: $errors');
    }
    compilations++;
    if (css.length <= 1024) {
      if (_selectors.length >= maxSelectors) {
        _selectors.remove(_selectors.keys.first);
      }
      _selectors[css] = selector;
    }
    return selector;
  }

  String? query(DomAction action, String html, String selector, String? value) {
    final doc = _document(html);
    if (action == DomAction.xpath) {
      final result = HtmlXPath.node(doc.documentElement!).queryXPath(selector);
      switch (value) {
        case 'attr':
          return result.attr ?? '';
        case 'attrs':
          return jsonEncode(result.attrs);
        case 'allHTML':
          return result.nodes
              .map((e) => (e.node as Element).outerHtml)
              .toList()
              .toString();
        case 'outerHTML':
          return (result.node?.node as Element?)?.outerHtml ?? '';
        default:
          return result.node?.text ?? '';
      }
    }
    final evaluator = SelectorEvaluator();
    final css = _selector(selector);
    if (action == DomAction.all || action == DomAction.remove) {
      // Never mutate a cached source, even on overlapping requests.
      final target = action == DomAction.remove ? doc.clone(true) : doc;
      final nodes = <Element>[];
      evaluator.querySelectorAll(target, css, nodes);
      if (action == DomAction.all) {
        return jsonEncode([for (final node in nodes) node.outerHtml]);
      }
      for (final node in nodes) {
        node.remove();
      }
      return target.outerHtml;
    }
    final node = evaluator.querySelector(doc, css);
    if (action == DomAction.attribute) return node?.attributes[value];
    return switch (value) {
      'text' => node?.text ?? '',
      'innerHTML' => node?.innerHtml ?? '',
      _ => node?.outerHtml ?? '',
    };
  }
}
