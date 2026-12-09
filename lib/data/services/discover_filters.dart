import 'package:jiruhub/models/extension.dart';

typedef DiscoverFilterSelection = ({String? tag, int? year});

class DiscoverFilters {
  static const DiscoverFilterSelection empty = (tag: null, year: null);
  static const neutral = 'any';
  static bool active(DiscoverFilterSelection selection) =>
      selection.tag != null || selection.year != null;

  // Exact normalized labels only; never infer an opaque provider tag ID.
  static String tagKey(String label) =>
      label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static bool validField(ExtensionFilter? field) => field != null &&
      field.min == 0 && field.max == 1 &&
      field.defaultOption == neutral && field.options.containsKey(neutral);

  /// Native providers explicitly implement genre/year with neutral defaults.
  /// An older/unknown schema must not silently add unrelated restrictions.
  static Map<String, ExtensionFilter> compatible(Map<String, ExtensionFilter> schema) {
    if (schema.keys.any((key) => key != 'genre' && key != 'year')) return {};
    if (schema.values.any((field) => !validField(field))) return {};
    return Map.unmodifiable(schema);
  }

  static Map<String, String> tags(Map<String, ExtensionFilter> schema) => {
    for (final entry in schema['genre']?.options.entries ?? const <MapEntry<String, String>>[])
      if (entry.key != neutral && tagKey(entry.value).isNotEmpty)
        tagKey(entry.value): entry.value,
  };

  static List<int> years(Map<String, ExtensionFilter> schema) => [
    for (final entry in schema['year']?.options.entries ?? const <MapEntry<String, String>>[])
      if (entry.key != neutral && int.tryParse(entry.value) != null &&
          int.parse(entry.value) >= 1900 && int.parse(entry.value) <= 2100)
        int.parse(entry.value),
  ];

  static String? _uniqueOption(ExtensionFilter? field, bool Function(String) matches) {
    if (!validField(field)) return null;
    final keys = field!.options.entries.where((entry) =>
      entry.key != neutral && matches(entry.value)).map((entry) => entry.key).toList();
    return keys.length == 1 ? keys.single : null;
  }

  static Map<String, List<String>> native(Map<String, ExtensionFilter> schema,
      DiscoverFilterSelection selection) {
    final genre = selection.tag == null ? null : _uniqueOption(
      schema['genre'], (label) => tagKey(label) == tagKey(selection.tag!));
    final year = selection.year == null ? null : _uniqueOption(
      schema['year'], (label) => int.tryParse(label) == selection.year);
    return {
      if (genre != null) 'genre': [genre],
      if (year != null) 'year': [year],
    };
  }

  static Map<String, List<String>> copy(Map<String, List<String>> filters) => {
    for (final entry in filters.entries) entry.key: List<String>.of(entry.value),
  };
}
