import 'package:jiruhub/models/extension.dart';

String languageCode(String title) =>
    title.trim().toLowerCase().replaceAll('_', '-');
const _languages = {
  'es': 'Español',
  'es-la': 'Español latino',
  'es-419': 'Español latino',
  'es-mx': 'Español (México)',
  'es-es': 'Español (España)',
  'en': 'Inglés',
  'ja': 'Japonés',
  'ko': 'Coreano',
  'zh': 'Chino',
  'zh-hk': 'Chino tradicional',
  'zh-tw': 'Chino tradicional',
  'pt': 'Portugués',
  'pt-br': 'Portugués (Brasil)',
  'fr': 'Francés',
  'de': 'Alemán',
  'it': 'Italiano',
  'ru': 'Ruso',
  'pl': 'Polaco',
  'tr': 'Turco',
  'id': 'Indonesio',
  'vi': 'Vietnamita',
  'ar': 'Árabe',
  'th': 'Tailandés',
  'uk': 'Ucraniano',
  'hu': 'Húngaro',
  'nl': 'Neerlandés',
  'hi': 'Hindi',
  'fa': 'Persa',
  'ro': 'Rumano',
  'cs': 'Checo',
  'ms': 'Malayo',
  'tl': 'Filipino',
  'fil': 'Filipino',
  'ca': 'Catalán',
  'eu': 'Euskera',
  'gl': 'Gallego',
  'bn': 'Bengalí',
  'sv': 'Sueco',
  'da': 'Danés',
  'fi': 'Finés',
  'he': 'Hebreo',
  'el': 'Griego',
  'bg': 'Búlgaro',
  'sr': 'Serbio',
  'no': 'Noruego',
  'mn': 'Mongol',
  'my': 'Birmano',
  'ta': 'Tamil',
  'ur': 'Urdu',
  'ka': 'Georgiano',
};
String readerLabel(String title) => _languages[languageCode(title)] ?? title;
bool languageGroup(ExtensionEpisodeGroup g) =>
    g.edition == 'reader-language' ||
    _languages.containsKey(languageCode(g.title));
int readerGroup(
  List<ExtensionEpisodeGroup> groups,
  String? saved, {
  String locale = 'es',
}) {
  if (groups.isEmpty) return 0;
  final ready = groups.indexWhere((g) => g.urls.isNotEmpty);
  final preferred = groups.indexWhere((g) => languageCode(g.title) == saved);
  if (preferred >= 0) return preferred;
  if (groups.any((g) => g.edition == 'reader-language') && ready >= 0) {
    return ready;
  }
  for (final lang in [if (locale == 'es') 'es-la', locale, 'en']) {
    final i = groups.indexWhere(
      (g) => languageCode(g.title) == lang && g.urls.isNotEmpty,
    );
    if (i >= 0) return i;
  }
  return ready < 0 ? 0 : ready;
}
