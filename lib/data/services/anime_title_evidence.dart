/// Conservative title variants. No edit distance, substring matches or
/// removal of season, part, movie or remake markers.
abstract final class AnimeTitleEvidence {
  static final _year = RegExp(r'\s*[\[(](19\d{2}|20\d{2})[\])]\s*$');
  static int? year(String title) => int.tryParse(_year.firstMatch(title)?.group(1) ?? '');
  static String withoutYear(String title) => title.replaceFirst(_year, '').trim();

  static final _folds = <RegExp, String>{
    RegExp('[áàâäãåā]'): 'a', RegExp('[éèêëē]'): 'e', RegExp('[íìîïī]'): 'i',
    RegExp('[óòôöõō]'): 'o', RegExp('[úùûüū]'): 'u', RegExp('[ýÿ]'): 'y', RegExp('ç'): 'c',
  };
  static final _symbols = RegExp(r'[+&]');
  static String variant(String title) {
    var value = String.fromCharCodes(title.runes.map((c) =>
        c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c == 0x3000 ? 32 : c))
        .toLowerCase().trim();
    for (final entry in _folds.entries) {
      value = value.replaceAll(entry.key, entry.value);
    }
    value = value.replaceAll(RegExp(r'[\u0300-\u0304\u0308]'), '');
    value = value.replaceAll(RegExp(r'[\s\p{P}]+', unicode:true), ' ').trim();
    value = value.replaceAllMapped(
      RegExp(r'\b(?:season|temporada|s)\s*(\d{1,3})(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)'), (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      RegExp(r'\b(\d{1,3})(?:st|nd|rd|th|ª|º|ra|da|ta|a)?\s+(?:season|temporada)(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)'), (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      RegExp(r'\b(?:part|parte|cour)\s*(\d{1,2})$'),
      (m) => 'part ${int.parse(m[1]!)}',
    );
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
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

  static bool datesAgree(String a,String b) =>
      a.length <= b.length ? b.startsWith(a) : a.startsWith(b);
}
