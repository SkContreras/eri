import 'package:html/parser.dart' as html;

/// Present provider text as plain paragraphs. Some catalogues return markup
/// despite asHtml:false, others escape it one more time before storing it.
abstract final class AnimeSynopsis {
  static final _breaks = RegExp(
    r'<\s*/?\s*(?:br|p|div|li|ul|ol|blockquote|h[1-6])\b[^>]*>',
    caseSensitive: false,
  );
  static final _markup = RegExp(r'<[!/?a-zA-Z][^>]*>|&(?:#\w+|[a-zA-Z]+);');
  static final _spanish = RegExp(
    r'\b(?:el|la|los|las|del|de|en|con|un|una|es|que|por|para|al|su|sus|pero|una|como|sin|tras|cuando|donde|se|muy|tiene|hace|le|vida|historia|mundo)\b|[ñ¿¡áéíóú]',
    caseSensitive: false,
  );
  static final _english = RegExp(
    r'\b(?:the|and|or|his|her|a|an|is|are|have|when|of|in|to|during|with|he|who|she|has|for|but|they|through|from|on|into|their|out|that|after|this|story|life|world)\b',
    caseSensitive: false,
  );

  static String clean(Object? raw, {bool singleLine = false}) {
    if (raw is! String || raw.trim().isEmpty) return '';
    var value = raw.substring(0, raw.length.clamp(0, 32768));
    for (var i = 0; i < 3 && _markup.hasMatch(value); i++) {
      final root = html.parseFragment(value.replaceAll(_breaks, '\n'));
      for (final element in root.querySelectorAll('style,script,template')) {
        element.remove();
      }
      final result = root.nodes.map((node) => node.text ?? '').join();
      if (value == result) break;
      value = result;
    }
    value = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    return singleLine
        ? value.replaceAll(RegExp(r'\s+'), ' ')
        : value
              .replaceAll(RegExp(r'[^\S\n]+'), ' ')
              .replaceAll(RegExp(r' *\n *'), '\n')
              .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }

  /// Prefer localized text, without sending any descriptions to a translator.
  /// Preserve the release/episode order chosen by the caller within a language.
  static String select(
    Iterable<Object?> descriptions, {
    required bool spanish,
  }) {
    final options = descriptions.map(clean).where((s) => s.isNotEmpty).toList();
    if (spanish && options.length > 1) {
      for (final value in options) {
        final es = _spanish.allMatches(value).length;
        if (es > 0 && es > _english.allMatches(value).length) return value;
      }
    }
    return options.firstOrNull ?? '';
  }
}
