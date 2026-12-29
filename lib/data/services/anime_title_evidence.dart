/// Conservative title variants. No edit distance, substring matches or
/// removal of season, part, movie or remake markers.
abstract final class AnimeTitleEvidence {
  static final _whitespace = RegExp(r'\s+');
  static final _apostrophes = RegExp('[‘’＇]');
  static final _dashes = RegExp('[‐‑‒–—−]');
  static final _romanContext = RegExp(r'\b(?:part|parte|cour|movie|ova|season|temporada)$',caseSensitive:false);
  static final _combiningMarks = RegExp(r'[\u0300-\u0304\u0308]');
  static final _punctuation = RegExp(r'[\s\p{P}]+', unicode:true);
  static final _seasonPrefix = RegExp(r'\b(?:season|temporada|s)\s*(\d{1,3})(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)');
  static final _seasonSuffix = RegExp(r'\b(\d{1,3})(?:st|nd|rd|th|ª|º|ra|da|ta|a)?\s+(?:season|temporada)(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)');
  static final _partSuffix = RegExp(r'\b(?:part|parte|cour)\s*(\d{1,2})$');

  // Keep punctuation and season/part numbers significant. No fuzzy matching.
  static String catalogKey(String value) =>
      value.trim().toLowerCase().replaceAll(_whitespace, ' ')
      .replaceAll(_apostrophes, "'")
      .replaceAll(_dashes, '-').replaceAll('：', ':');
  // Only entire bracketed labels. Never strip numbers, years or release markers.
  static final _noise = RegExp(
    r'[\[(]\s*(?:(?:audio\s+)?latino|(?:sub(?:titulado)?|dub(?:bed)?)'
    r'(?:\s+(?:espa[nñ]ol|es|eng|english|latino))?|espa[nñ]ol|audio\s+dual|dual\s+audio|'
    r'(?:full\s*)?hd|fhd|uhd|bd(?:rip)?|blu-?ray|(?:360|480|720|1080|1440|2160)p|4k|'
    r'uncensored|sin\s+censura|tv)\s*[\])]',caseSensitive:false);
  static String clean(String title) => title.replaceAll(_noise,' ').replaceAll(_whitespace,' ').trim();
  static const romans = ['','I','II','III','IV','V','VI','VII','VIII','IX','X',
    'XI','XII','XIII','XIV','XV','XVI','XVII','XVIII','XIX','XX'];
  static final roman = RegExp(r'\s+(XX|X(?:IX|IV|V?I{0,3})|IX|IV|VI{0,3}|II|III)(?=\s*(?:(?:[Pp]art[e]?|[Cc]our)\s*\d{1,2})?$)');
  static String normalizeRoman(String input) => input.replaceAllMapped(roman,(m){
    final n=romans.indexOf(m[1]!);
    if(n<2||_romanContext
       .hasMatch(input.substring(0,m.start)))return m[0]!;
    return ' Season $n';
  });
  static final _year = RegExp(r'\s*[\[(](19\d{2}|20\d{2})[\])]\s*$');
  static int? year(String title) => int.tryParse(_year.firstMatch(clean(title))?.group(1) ?? '');
  static String withoutYear(String title) => clean(title).replaceFirst(_year, '').trim();

  static final _folds = <RegExp, String>{
    RegExp('[áàâäãåā]'): 'a', RegExp('[éèêëē]'): 'e', RegExp('[íìîïī]'): 'i',
    RegExp('[óòôöõō]'): 'o', RegExp('[úùûüū]'): 'u', RegExp('[ýÿ]'): 'y', RegExp('ç'): 'c',
  };
  static final _symbols = RegExp(r'[+&]');
  static String variant(String title) {
    final cleaned=normalizeRoman(clean(title)).replaceAll('×',' x ');
    var value = String.fromCharCodes(cleaned.runes.map((c) =>
        c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c == 0x3000 ? 32 : c))
        .toLowerCase().trim();
    for (final entry in _folds.entries) {
      value = value.replaceAll(entry.key, entry.value);
    }
    value = value.replaceAll(_combiningMarks, '');
    value = value.replaceAll(_punctuation, ' ').trim();
    value = value.replaceAllMapped(
      _seasonPrefix, (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      _seasonSuffix, (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      _partSuffix,
      (m) => 'part ${int.parse(m[1]!)}',
    );
    return value.replaceAll(_whitespace, ' ').trim();
  }

  // Presentation only. Never use the folded key as an ID or playback binding.
  static final _kind = RegExp(
      r'(?:^|\s)(movie|pelicula|film|ova|oav|oad|special|especial|specials|especiales)(?:\s+\d+)?$');
  static final _emphasis = RegExp(r'[!！]+$');

  // Zero means the source supplied no marker, not that it is season one.
  static int emphasis(String title) {
    if (!title.contains('!') && !title.contains('！')) return 0;
    return _emphasis.firstMatch(withoutYear(title))?.group(0)?.length ?? 0;
  }

  static final _season = RegExp(r'\bseason (\d+)(?: part \d+)?$');

  static String displayKey(String title) {
    if (title.length > 240) return title;
    final folded = variant(title.replaceAll('×', ' x '));
    if (folded.isEmpty) return title;
    final symbols = _symbols.allMatches(title).map((m) => m[0]).join();
    return folded + symbols;
  }

  static String libraryKey(String title) {
    final folded = displayKey(title).trim();
    if (folded.isEmpty) return '';
    return '$folded|${emphasis(title)}';
  }

  static String? formatMarker(String folded) {
    final marker = _kind.firstMatch(folded)?.group(1);
    if (marker == null) return null;
    if (const {'movie', 'pelicula', 'film'}.contains(marker)) return 'MOVIE';
    if (const {'ova', 'oav', 'oad'}.contains(marker)) return 'OVA';
    return 'SPECIAL';
  }

  static bool compatibleAlias(String title, String? format, Iterable<String> aliases) {
    final folded = variant(withoutYear(title));
    final marks = emphasis(title);
    if (marks > 0) {
      final explicit = <int>{
        for (final alias in aliases)
          if (emphasis(alias) > 0 && variant(withoutYear(alias)) == folded)
            emphasis(alias),
      };
      if (explicit.isNotEmpty && !explicit.contains(marks)) return false;
    }
    final marker = formatMarker(folded);
    if (marker != null && format != null && format != marker) return false;
    final season = _season.firstMatch(folded)?.group(1);
    if (season == null) return true;
    final known = aliases.map((alias) => _season.firstMatch(variant(withoutYear(alias)))?.group(1))
        .whereType<String>().toSet();
    return known.isEmpty || known.contains(season);
  }

  static bool samePremiere(String? a,String? b) {
    if(a==null||b==null||a.length!=10||b.length!=10)return false;
    final first=DateTime.tryParse('${a}T00:00:00Z'), second=DateTime.tryParse('${b}T00:00:00Z');
    return first!=null&&second!=null&&first.toIso8601String().startsWith(a)&&
      second.toIso8601String().startsWith(b)&&first.difference(second).inDays.abs()<=2;
  }

  static bool datesAgree(String a,String b) =>
      a.length <= b.length ? b.startsWith(a) : a.startsWith(b);
}
