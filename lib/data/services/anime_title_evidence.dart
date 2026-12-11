/// Conservative title variants. No edit distance, substring matches or
/// removal of season, part, movie or remake markers.
abstract final class AnimeTitleEvidence {
  static final _year = RegExp(r'\s*[\[(](19\d{2}|20\d{2})[\])]\s*$');
  static int? year(String title) => int.tryParse(_year.firstMatch(title)?.group(1) ?? '');
  static String withoutYear(String title) => title.replaceFirst(_year, '').trim();

  static String variant(String title) {
    var value = String.fromCharCodes(title.runes.map((c) =>
        c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c == 0x3000 ? 32 : c))
        .toLowerCase().trim();
    const folds = {
      'áàâäãåā':'a', 'éèêëē':'e', 'íìîïī':'i', 'óòôöõō':'o',
      'úùûüū':'u', 'ýÿ':'y', 'ç':'c',
    };
    for (final entry in folds.entries) {
      value = value.replaceAll(RegExp('[' + entry.key + ']'), entry.value);
    }
    value = value.replaceAll(RegExp(r'[\u0300-\u0304\u0308]'), '');
    value = value.replaceAll(RegExp(r'[\s\p{P}]+', unicode:true), ' ').trim();
    value = value.replaceAllMapped(
      RegExp(r'\b(?:season|temporada|s)\s*(\d{1,3})(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)'), (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      RegExp(r'\b(\d{1,3})(?:st|nd|rd|th|ª|º|ra|da|ta|a)?\s+(?:season|temporada)(?=\s*(?:(?:part|parte|cour)\s*\d{1,2})?$)'), (m) => 'season ' + int.parse(m[1]!).toString());
    value = value.replaceAllMapped(
      RegExp(r'\b(?:part|parte|cour)\s*(\d{1,2}), (m) => 'part ' + int.parse(m[1]!).toString());
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool datesAgree(String a,String b) =>
      a.length <= b.length ? b.startsWith(a) : a.startsWith(b);
}
), (m) => 'part ' + int.parse(m[1]!).toString());
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool datesAgree(String a,String b) =>
      a.length <= b.length ? b.startsWith(a) : a.startsWith(b);
}
