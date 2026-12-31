import 'dart:convert';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/repository_link.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

typedef RepositoryReader = Future<String> Function(String url);

/// User-supplied repositories do not confer trust, even on a matching hash.
class UserRepository {
  // Only fetched when the user opens the catalog. This is not a saved
  // repository and grants no script the privileges of a bundled reader.
  static const suggested = 'https://github.com/SkContreras/eri';

  const UserRepository._(this.index, this.entries);
  final Uri index;
  final List<RepositoryEntry> entries;
  static const _key = 'store.userRepositories.v1';
  static const maxSelection = 20;
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]',
  );
  static final _version = RegExp(r'^v?[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$');

  static List<String> get saved {
    final value = JiruHubStorage.settings.get(_key);
    return value is List ? value.whereType<String>().toList() : [];
  }

  Future<void> save() =>
      JiruHubStorage.settings.put(_key, {index.toString(), ...saved}.toList());

  static Future<void> forget(String url) =>
      JiruHubStorage.settings.put(_key, saved..remove(url));

  static Uri address(String input) {
    final raw = input.trim();
    const invalid = FormatException('Invalid public repository URL');
    if (raw.length > 512 ||
        !RegExp(
          r'^https://[a-zA-Z0-9.-]+(?::443)?(?:/[a-zA-Z0-9._~/-]*)?$',
        ).hasMatch(raw) ||
        raw.contains('..') ||
        raw.contains('/./')) {
      throw invalid;
    }
    final uri = Uri.parse(raw);
    if (!PublicSourcePage.validUri(uri) ||
        !uri.host.contains('.') ||
        uri.host.endsWith('.') ||
        uri.host.endsWith('.lan') ||
        uri.host.endsWith('.home')) {
      throw invalid;
    }
    if (uri.host == 'github.com') {
      final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
      if (parts.length != 2) throw invalid;
      final link = RepositoryLink.parse(
        'sameeri://extensiones/${parts.join('/')}',
      );
      if (link == null) throw invalid;
      return link.index;
    }
    if (uri.path.endsWith('/index.json')) return uri;
    if (uri.path.endsWith('.js') || uri.path.endsWith('.json')) throw invalid;
    return uri.replace(
      path: uri.path.replaceFirst(RegExp('/?\$'), '/index.json'),
    );
  }

  static Future<UserRepository> load(
    String url, {
    RepositoryReader read = PublicSourcePage.readIndex,
  }) async {
    final index = address(url);
    final data = jsonDecode(await read(index.toString()));
    const invalid = FormatException('Invalid extension index');
    if (data is! List || data.length > 300) throw invalid;
    final items = <RepositoryEntry>[];
    final seen = <String>{};
    for (final row in data) {
      if (row is! Map<String, dynamic>) throw invalid;
      if (row.containsKey('nsfw') &&
          row['nsfw'] != false &&
          row['nsfw'] != 'false') {
        continue;
      }
      String field(String key, [int limit = 90]) {
        final value = row[key];
        if (value is! String ||
            value.trim().isEmpty ||
            value != value.trim() ||
            value.length > limit ||
            _unsafe.hasMatch(value)) {
          throw invalid;
        }
        return value;
      }

      final id = field('package', 128);
      if (!ExtensionUtils.validPackage(id) || !seen.add(id.toLowerCase())) {
        throw invalid;
      }
      if (ExtensionUtils.internalPackage(id) ||
          id.toLowerCase().startsWith('urlsource.')) {
        continue;
      }
      final version = field('version');
      final hash = field('sha256').toLowerCase();
      final type = ExtensionType.values
          .where((t) => t.name == row['type'])
          .firstOrNull;
      final path = 'extensions/$id.js';
      final source = index.resolve(path);
      // Never follow a catalog entry to a different project or host.
      if (type == null ||
          !_version.hasMatch(version) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
          (row['url'] != source.toString() && row['url'] != path)) {
        throw invalid;
      }
      items.add(
        RepositoryEntry._(
          id,
          field('name'),
          field('author'),
          version,
          type,
          source,
          hash,
        ),
      );
    }
    if (items.isEmpty) throw invalid;
    return UserRepository._(index, List.unmodifiable(items));
  }

  RepositoryEntry pinned(RepositoryLink link) {
    final row = entries.where((e) => e.package == link.package).firstOrNull;
    if (index != link.index || row == null || row.digest != link.digest) {
      throw const FormatException('The web selection has changed');
    }
    return row;
  }
}

enum RepositoryStatus { available, update, current, conflict }

class RepositoryEntry {
  const RepositoryEntry._(
    this.package,
    this.name,
    this.author,
    this.version,
    this.type,
    this.source,
    this.digest,
  );
  final String package, name, author, version, digest;
  final ExtensionType type;
  final Uri source;

  RepositoryStatus get status {
    final current = ExtensionUtils.installedExtensions[package];
    if (current == null) {
      return ExtensionUtils.alreadyInstalled(package)
          ? RepositoryStatus.conflict
          : RepositoryStatus.available;
    }
    if (ExtensionUtils.matchesInstalledScript(package, digest)) {
      return RepositoryStatus.current;
    }
    if (!UserRepository._version.hasMatch(current.version)) {
      return RepositoryStatus.conflict;
    }
    List<int> parts(String v) =>
        v.replaceFirst('v', '').split('.').map(int.parse).toList();
    final local = parts(current.version), remote = parts(version);
    for (var i = 0; i < 3; i++) {
      if (remote[i] != local[i]) {
        return remote[i] > local[i]
            ? RepositoryStatus.update
            : RepositoryStatus.conflict;
      }
    }
    return RepositoryStatus.conflict;
  }

  bool get selectable =>
      status == RepositoryStatus.available || status == RepositoryStatus.update;

  Future<RepositoryReview> prepare({
    RepositoryReader read = PublicSourcePage.readScript,
  }) async {
    if (!isStoreEdition || !selectable) throw StateError('Unavailable package');
    final content = await read(source.toString());
    if (content.startsWith('\ufeff') ||
        RegExp(r'[\x00\u202a-\u202e\u2066-\u2069]').hasMatch(content)) {
      throw const FormatException('Invalid code');
    }
    final script = ExtensionRepository.verifiedScript(
      package: package,
      version: version,
      digest: digest,
      bytes: utf8.encode(content),
      adult: false,
    );
    final ext = ExtensionUtils.parseExtension(script);
    if (ext.name != name || ext.author != author || ext.type != type) {
      throw const FormatException('Inconsistent extension header');
    }
    ImportedExtension.validateSource(ext);
    final previous = await ExtensionUtils.installedDigest(package);
    final valid = previous == null
        ? status == RepositoryStatus.available
        : status == RepositoryStatus.update &&
              ExtensionUtils.matchesInstalledScript(package, previous);
    if (!valid) throw StateError('The installed file changed');
    return RepositoryReview._(this, script, previous);
  }
}

/// The dialog reviews these exact bytes. Do not download again after consent.
class RepositoryReview {
  const RepositoryReview._(this.entry, this.script, this.previous);
  final RepositoryEntry entry;
  final String script;
  final String? previous;
  Future<void> install({DiscoverCancellation? cancellation}) =>
      ExtensionUtils.installValidatedScript(
        script,
        cancellation: cancellation,
        onlyIfAbsent: previous == null,
        preserveEnabled: true,
        expectedDigest: previous,
        publicOnly: true,
      );
}
