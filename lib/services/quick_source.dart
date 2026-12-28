import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/extension.dart';

enum QuickSourceState { available, disabled, active, manage }

/// Only the pinned assets shipped in this build get a one-click action.
/// Custom repositories and modified copies keep their normal review flow.
class QuickSource {
  const QuickSource._(this._entry, this.type);
  final Map<String, Object?> _entry;
  final ExtensionType type;
  String get package => _entry['package'] as String;
  String get name => _entry['name'] as String;
  String get language => _entry['lang'] as String;
  String get _digest => (_entry['sha256'] as String).toLowerCase();
  String get host =>
      Uri.tryParse(_entry['webSite']?.toString() ?? '')?.host ?? '';

  static Future<List<QuickSource>> load() async {
    if (isStoreEdition) return const [];
    final index = await ExtensionRepository.fromAssets();
    if (!index.bundled || !index.officialIndex) return const [];
    final result = <QuickSource>[];
    for (final row in index.entries) {
      final package = row['package'] as String;
      final type = ExtensionType.values
          .where((t) => t.name == row['type'])
          .firstOrNull;
      if (type == null ||
          row['name'] is! String ||
          row['lang'] is! String ||
          row['nsfw'] != null && row['nsfw'].toString() != 'false' ||
          !ExtensionUtils.validPackage(package) ||
          ExtensionUtils.internalPackage(package)) {
        continue;
      }
      result.add(QuickSource._(Map.unmodifiable(row), type));
    }
    return result;
  }

  QuickSourceState get state {
    if (!ExtensionUtils.alreadyInstalled(package)) {
      return QuickSourceState.available;
    }
    if (!ExtensionUtils.matchesInstalledScript(package, _digest) ||
        ExtensionUtils.needsReview(package)) {
      return QuickSourceState.manage;
    }
    if (SearchSourceAccess.canOpen(package)) return QuickSourceState.active;
    return ExtensionUtils.isEnabled(package)
        ? QuickSourceState.manage
        : QuickSourceState.disabled;
  }

  /// Never turn an Add into an update or reactivation if the list changed.
  Future<void> addOrEnable(
    QuickSourceState expected,
    DiscoverCancellation cancellation,
  ) async {
    cancellation.throwIfCancelled();
    if (isStoreEdition || state != expected) throw StateError('Source changed');
    switch (expected) {
      case QuickSourceState.available:
        final script = await ExtensionRepository.readScript(_entry);
        final extension = ExtensionUtils.parseExtension(script);
        if (extension.type != type || extension.nsfw) {
          throw const FormatException('Unexpected source metadata');
        }
        await ExtensionUtils.installValidatedScript(
          script,
          onlyIfAbsent: true,
          expectedDigest: null,
          cancellation: cancellation,
        );
      case QuickSourceState.disabled:
        // The existing activation path rechecks the file and approval.
        await ExtensionUtils.setEnabled(package, true);
      case QuickSourceState.active:
      case QuickSourceState.manage:
        throw StateError('Source already installed');
    }
    if (state != QuickSourceState.active) {
      throw StateError('Source unavailable');
    }
  }
}
