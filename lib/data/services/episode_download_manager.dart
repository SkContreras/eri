import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'episode_download_transport.dart';

enum DownloadState {
  queued, resolving, downloading, verifying, paused, completed, failed,
  cancelled, unavailable
}

class DownloadCandidate {
  const DownloadCandidate(this.package, this.version, this.episodeUrl,
    {this.stableLocator = false});
  final String package, version, episodeUrl;
  /// Provider explicitly declares this episode locator public and stable.
  final bool stableLocator;

  static bool safeLocator(String value) {
    if (value.isEmpty || value.length > 2048 ||
        value.contains(RegExp(r'[\s\\\x00-\x1f]'))) return false;
    final uri = Uri.tryParse(value);
    if (uri == null || uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty ||
        value.startsWith('//')) return false;
    if (uri.hasScheme && (!const {'http','https'}.contains(uri.scheme) || uri.host.isEmpty)) {
      return false;
    }
    // This is a source episode reference, never a playable media URL.
    return !RegExp(r'\.(mp4|m4a|m3u8|mpd|ts|m4s|webm|mkv|torrent)$',
      caseSensitive: false).hasMatch(uri.path);
  }

  Map<String, String>? toRetryJson() => stableLocator && safeLocator(episodeUrl)
    ? {'package': package, 'version': version, 'locator': episodeUrl} : null;

  static DownloadCandidate? fromRetryJson(Object? raw) {
    if (raw is! Map) return null;
    final package = raw['package'], version = raw['version'], locator = raw['locator'];
    if (package is! String || version is! String || locator is! String ||
        package.isEmpty || package.length > 256 || version.isEmpty ||
        version.length > 128 || !safeLocator(locator)) return null;
    return DownloadCandidate(package, version, locator, stableLocator: true);
  }
}

class EpisodeDownloadRequest {
  EpisodeDownloadRequest({required List<Object?> identity, required this.title,
    required this.group, required this.episode, required List<DownloadCandidate> candidates,
    List<Object?>? seriesIdentity, Iterable<List<Object?>> aliasIdentities = const [],
    this.canonical = false, this.lowData = false})
    : id = hashIdentity(identity),
      seriesKey = hashIdentity(seriesIdentity ?? identity),
      aliases = Set.unmodifiable(aliasIdentities.take(64).map(hashIdentity)),
      candidates = List.unmodifiable(candidates);
  EpisodeDownloadRequest.restore({required this.id, required this.title,
    required this.group, required this.episode, required List<DownloadCandidate> candidates,
    required this.seriesKey, Set<String> aliases = const {}, this.canonical = false,
    this.lowData = false}) : candidates = List.unmodifiable(candidates),
    aliases = Set.unmodifiable(aliases);
  final String id, title, group, episode, seriesKey;
  final Set<String> aliases;
  final List<DownloadCandidate> candidates;
  final bool canonical, lowData;
  static String hashIdentity(List<Object?> identity) =>
    sha256.convert(utf8.encode(jsonEncode(identity))).toString();
  static bool validHash(Object? value) => value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);
}

class DownloadEntry {
  DownloadEntry({required this.id, required this.title, required this.group,
    required this.episode, String? seriesKey, this.canonicalId,
    Iterable<String> aliases = const []})
    : seriesKey = seriesKey ?? id, aliases = aliases.toSet();
  final String id;
  String title, group, episode, seriesKey;
  String? canonicalId;
  final Set<String> aliases;
  DownloadState state = DownloadState.queued;
  int received = 0;
  int? total;
  String? error, entry, audio;
  Map<String, ({int size, String digest})> files = {};
  Map<String, String> subtitles = {};
  int position = 0;
  DateTime created = DateTime.now();

  bool get running => const {DownloadState.queued, DownloadState.resolving,
    DownloadState.downloading, DownloadState.verifying}.contains(state);
  double? get fraction => total == null || total! <= 0 ? null :
    (received / total!).clamp(0.0, 1.0).toDouble();

  Map<String, Object?> toJson() => {
    'version': 1, 'id': id, 'title': title, 'group': group, 'episode': episode,
    'seriesKey': seriesKey, 'canonicalId': canonicalId, 'aliases': aliases.toList(),
    'state': state.name, 'received': received, 'total': total, 'error': error,
    'entry': entry, 'audio': audio, 'position': position, 'created': created.toIso8601String(),
    'files': {for (final f in files.entries) f.key:
      {'size': f.value.size, 'digest': f.value.digest}},
    'subtitles': subtitles,
  };

  static DownloadEntry fromJson(Map<String, dynamic> json, String id) {
    if (json['version'] != 1 || json['id'] != id) throw const FormatException();
    final key = json['seriesKey'], canonical = json['canonicalId'], aliases = json['aliases'];
    final value = DownloadEntry(id: id, title: json['title'] as String,
      group: json['group'] as String, episode: json['episode'] as String,
      seriesKey: EpisodeDownloadRequest.validHash(key) ? key as String : id,
      canonicalId: EpisodeDownloadRequest.validHash(canonical) ? canonical as String : null,
      aliases: aliases is List ? aliases.take(64).where(EpisodeDownloadRequest.validHash).cast<String>() : const []);
    value.state = DownloadState.values.byName(json['state'] as String);
    value.received = json['received'] as int;
    value.total = json['total'] as int?;
    value.error = json['error'] as String?;
    value.entry = json['entry'] as String?;
    value.audio = json['audio'] as String?;
    value.position = (json['position'] as int? ?? 0).clamp(0, 1 << 31).toInt();
    value.created = DateTime.parse(json['created'] as String);
    final data = json['files'] as Map<String, dynamic>;
    if (data.length > 12020) throw const FormatException();
    for (final f in data.entries) {
      if (!safeFileName(f.key) || f.value is! Map) throw const FormatException();
      final size = f.value['size'], digest = f.value['digest'];
      if (size is! int || size <= 0 || digest is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        throw const FormatException();
      }
      value.files[f.key] = (size: size, digest: digest);
    }
    if (value.audio != null && (value.audio != 'audio.m4a' || !value.files.containsKey(value.audio))) {
      throw const FormatException();
    }
    value.subtitles = Map<String, String>.from(json['subtitles'] as Map);
    if (value.subtitles.keys.any((k) => !k.endsWith('.vtt') || !value.files.containsKey(k))) {
      throw const FormatException();
    }
    return value;
  }

  static bool safeFileName(String name) =>
    RegExp(r'^(episode\.(mp4|m3u8)|init\.mp4|audio\.m4a|seg-[0-9]{5}\.(ts|m4s)|sub-[0-9]{1,2}\.vtt)$').hasMatch(name);
}

typedef DownloadResolver = Stream<DownloadMedia> Function(
  EpisodeDownloadRequest request, DownloadToken token);

class LocalDownload {
  const LocalDownload(this.file, this.subtitles, {this.audio});
  final File file;
  final File? audio;
  final Map<File, String> subtitles;
}

/// Long-lived queue; only generated names and local metadata are persisted.
/// No signed URL, cookie, referer, or authorization header is written to disk.
class EpisodeDownloadManager extends ChangeNotifier {
  EpisodeDownloadManager({required Directory Function() directory,
    required DownloadResolver resolver, EpisodeDownloadTransport? transport,
    this.concurrency = 2, this.quotaBytes = 64 * 1024 * 1024 * 1024,
    this.spaceProbe, this.diskReserveBytes = 256 * 1024 * 1024})
    : _directory = directory, _resolve = resolver,
      _transport = transport ?? EpisodeDownloadTransport(),
      assert(concurrency > 0 && concurrency <= 4), assert(quotaBytes > 0);
  final Directory Function() _directory;
  final DownloadResolver _resolve;
  final EpisodeDownloadTransport _transport;
  final int concurrency, quotaBytes, diskReserveBytes;
  final Future<int?> Function(Directory)? spaceProbe;
  final _reservations = <String,int>{};
  final _reservationQueue = Queue<String>();
  Completer<void> _reservationChanged = Completer<void>();
  final _entries = <String, DownloadEntry>{};
  final _aliases = <String, Set<String>>{};
  final _requests = <String, EpisodeDownloadRequest>{};
  final _resume = <String, Mp4Resume>{};
  final _queue = Queue<String>();
  final _active = <String, DownloadToken>{};
  final _stopStates = <String, DownloadState>{};
  final _deleting = <String>{};
  final _playing = <String>{};
  Future<void>? _initialization;
  late Directory _root;
  bool ready = false;
  bool _switching = false, _shuttingDown = false;
  bool get canChangeFolder => ready && !_switching && _entries.isEmpty && _active.isEmpty;
  String? storageError;
  final _changed = Stopwatch()..start();

  List<DownloadEntry> get entries => List.unmodifiable(
    _entries.values.toList()..sort((a,b) => b.created.compareTo(a.created)));
  DownloadEntry? entryFor(String id) => _entries[id];

  void _indexEntry(DownloadEntry entry) {
    for (final alias in [entry.id, if (entry.canonicalId != null) entry.canonicalId!, ...entry.aliases]) {
      _aliases.putIfAbsent(alias, () => <String>{}).add(entry.id);
    }
  }

  void _unindexEntry(DownloadEntry entry) {
    for (final alias in [entry.id, if (entry.canonicalId != null) entry.canonicalId!, ...entry.aliases]) {
      final ids = _aliases[alias];
      ids?.remove(entry.id);
      if (ids?.isEmpty == true) _aliases.remove(alias);
    }
  }

  /// Only exact source aliases from an unambiguous catalog projection are
  /// allowed. A changed canonical mapping must not claim a different episode.
  DownloadEntry? lookupRequest(EpisodeDownloadRequest request) {
    final exact = _entries[request.id];
    if (exact != null && (!request.canonical || exact.canonicalId == null ||
        exact.canonicalId == request.id)) return exact;
    final ids = <String>{};
    for (final alias in [request.id, ...request.aliases]) {
      ids.addAll(_aliases[alias] ?? const <String>{});
    }
    final matches = ids.map((id) => _entries[id]).whereType<DownloadEntry>()
      .where((e) => !request.canonical || e.canonicalId == null ||
        e.canonicalId == request.id).toList();
    if (matches.isEmpty) return null;
    if (matches.length == 1) return matches.single;
    // For a verified canonical request, distinct historical copies may already
    // exist. Reuse a ready copy but never silently delete another file.
    if (!request.canonical) return null;
    matches.sort((a,b) {
      int priority(DownloadEntry e) => e.state == DownloadState.completed ? 0 : e.running ? 1 : 2;
      final d = priority(a).compareTo(priority(b));
      return d != 0 ? d : a.created.compareTo(b.created);
    });
    return matches.first;
  }

  bool _adopt(DownloadEntry entry, EpisodeDownloadRequest request) {
    var changed = false;
    if (request.canonical && entry.canonicalId == null) {
      entry.canonicalId = request.id;
      entry.seriesKey = request.seriesKey;
      entry.title = request.title; entry.group = request.group; entry.episode = request.episode;
      changed = true;
    }
    for (final alias in [request.id, ...request.aliases]) {
      if (entry.aliases.length >= 64) break;
      changed = entry.aliases.add(alias) || changed;
    }
    if (changed) _indexEntry(entry);
    return changed;
  }

  void reconcile(EpisodeDownloadRequest request) {
    final entry = lookupRequest(request);
    if (entry == null || _deleting.contains(entry.id) || !_adopt(entry, request)) return;
    try { _persist(entry); } catch (_) { entry.error = 'storageError'; }
    notifyListeners();
  }
  bool canRetry(String id) => !_active.containsKey(id) && _requests.containsKey(id);
  bool isPlaying(String id) => _playing.contains(id);
  String? get folder => ready ? _root.path : null;
  int get totalBytes => _entries.values.fold(0, (int sum, e) => sum + (e.received > 0 ? e.received : 0));

  Future<void> initialize() => _initialization ??= _load();
  static bool _safeId(String id) => RegExp(r'^[a-f0-9]{64}$').hasMatch(id);
  static FileSystemEntityType _type(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);

  Directory _job(String id) {
    if (!_safeId(id)) throw const DownloadFailure('storageError');
    final dir = Directory(p.join(_root.path, id));
    final type = _type(dir.path);
    if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.directory) {
      throw const DownloadFailure('storageError');
    }
    return dir;
  }

  Directory _child(Directory parent, String name) {
    final dir = Directory(p.join(parent.path, name));
    final type = _type(dir.path);
    if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.directory) {
      throw const DownloadFailure('storageError');
    }
    return dir;
  }

  void _persist(DownloadEntry e) {
    final dir = _job(e.id)..createSync(recursive: true);
    final target = File(p.join(dir.path, 'record.json'));
    final temp = File(p.join(dir.path, 'record.tmp'));
    for (final f in [target, temp]) {
      final type = _type(f.path);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
        throw const DownloadFailure('storageError');
      }
    }
    final request = _requests[e.id];
    final candidates = request == null ? const <Map<String, String>>[] :
      request.candidates.take(12).map((c) => c.toRetryJson()).whereType<Map<String,String>>().toList();
    final data = e.toJson();
    if (e.state != DownloadState.completed) {
      if (candidates.isNotEmpty) {
        data['retry'] = candidates;
        data['lowData'] = request?.lowData == true;
      }
      final checkpoint = _resume[e.id]?.toCheckpoint();
      if (checkpoint != null) data['resume'] = checkpoint;
    }
    temp.writeAsStringSync(jsonEncode(data), flush: true);
    temp.renameSync(target.path);
  }

  void _removeChild(Directory dir, String name) {
    final child = _child(dir, name);
    if (child.existsSync()) child.deleteSync(recursive: true);
  }

  bool _checkFiles(DownloadEntry e) {
    if (e.entry != 'episode.mp4' && e.entry != 'episode.m3u8') return false;
    if (!e.files.containsKey(e.entry)) return false;
    final dir = _child(_job(e.id), 'media');
    if (!dir.existsSync()) return false;
    // Unexpected files are not accepted, including links or remote playlists.
    final children = dir.listSync(followLinks: false);
    if (children.length != e.files.length) return false;
    for (final child in children) {
      final expected = e.files[p.basename(child.path)];
      if (child is! File || expected == null || child.lengthSync() != expected.size) {
        return false;
      }
    }
    return true;
  }

  Future<void> _load() async {
    try {
      _root = _directory();
      final type = _type(_root.path);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.directory) {
        throw const DownloadFailure('storageError');
      }
      await _root.create(recursive: true);
      await for (final child in _root.list(followLinks: false)) {
        final id = p.basename(child.path);
        if (child is! Directory || !_safeId(id)) continue;
        try {
          var file = File(p.join(child.path, 'record.json'));
          // A crash during the first metadata rename may leave only the
          // fully written temporary record. Never overwrite a valid record.
          if (_type(file.path) == FileSystemEntityType.notFound) {
            file = File(p.join(child.path, 'record.tmp'));
          }
          if (_type(file.path) != FileSystemEntityType.file || file.lengthSync() > 4 * 1024 * 1024) {
            continue;
          }
          final data = jsonDecode(await file.readAsString()) as Map<String,dynamic>;
          final value = DownloadEntry.fromJson(data, id);
          final rows = data['retry'];
          if (value.state != DownloadState.completed && rows is List) {
            final candidates = rows.take(12).map(DownloadCandidate.fromRetryJson)
              .whereType<DownloadCandidate>().toList();
            if (candidates.isNotEmpty) {
              _requests[id] = EpisodeDownloadRequest.restore(id: id, title: value.title,
                group: value.group, episode: value.episode, candidates: candidates,
                seriesKey: value.seriesKey, aliases: value.aliases,
                canonical: value.canonicalId == id, lowData: data['lowData'] == true);
            }
          }
          final checkpoint = Mp4Resume.fromCheckpoint(data['resume']);
          final staging = _child(child, 'staging');
          final partial = File(p.join(staging.path, 'episode.mp4'));
          if (checkpoint != null && value.state != DownloadState.completed &&
              _type(partial.path) == FileSystemEntityType.file &&
              partial.lengthSync() == checkpoint.bytes &&
              staging.listSync(followLinks: false).length == 1) {
            _resume[id] = checkpoint;
          } else {
            _removeChild(child, 'staging');
          }
          if (value.running) {
            // Metadata was committed before publishing the verified directory.
            if (value.state == DownloadState.verifying && _checkFiles(value)) {
              value.state = DownloadState.completed;
              value.error = null;
            } else {
              value.state = DownloadState.paused;
              value.error = _requests.containsKey(id) ? null : 'reopenEpisode';
            }
          }
          if (value.state == DownloadState.completed) {
            if (!_checkFiles(value)) {
              value.state = DownloadState.failed;
              value.error = 'missingFile';
            } else {
              value.received = value.files.values.fold(0, (int n, f) => n + f.size);
              value.total = value.received;
            }
          }
          if (value.state != DownloadState.completed) {
            final partial = _resume[id];
            value.received = partial?.bytes ?? 0; value.total = partial?.total;
            if (value.state == DownloadState.paused && !_requests.containsKey(id)) {
              value.error = 'reopenEpisode';
            }
            _removeChild(child, 'media');
            value.files = {};
            value.subtitles = {};
            value.entry = null;
            value.audio = null;
          }
          if (value.state == DownloadState.completed) {
            _requests.remove(id); _resume.remove(id);
          }
          _entries[id] = value;
          _indexEntry(value);
          _persist(value);
        } catch (_) { /* A corrupt record must not block the library. */ }
      }
      ready = true;
    } catch (_) { storageError = 'storageError'; }
    notifyListeners();
  }

  Future<void> chooseFolder(Directory folder, Future<void> Function(String) persist) async {
    if (!canChangeFolder) throw const DownloadFailure('storageError');
    _switching = true;
    notifyListeners();
    try {
      final type = _type(folder.path);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.directory) {
        throw const DownloadFailure('storageError');
      }
      await folder.create(recursive: true);
      if (!await folder.list(followLinks: false).isEmpty) {
        throw const DownloadFailure('storageError');
      }
      await persist(folder.path);
      _root = folder;
    } finally { _switching = false; notifyListeners(); }
  }

  Future<void> enqueue(EpisodeDownloadRequest request) async {
    await initialize();
    if (_switching || _shuttingDown) throw const DownloadFailure('storageError');
    if (!ready) throw const DownloadFailure('storageError');
    final prior = lookupRequest(request);
    final actualId = prior?.id ?? request.id;
    if (_deleting.contains(actualId)) return;
    if (prior != null && (_active.containsKey(actualId) || _playing.contains(actualId) ||
        prior.running || prior.state == DownloadState.completed)) {
      reconcile(request);
      return;
    }
    final e = prior ?? DownloadEntry(id: request.id, title: request.title,
      group: request.group, episode: request.episode, seriesKey: request.seriesKey,
      canonicalId: request.canonical ? request.id : null, aliases: request.aliases);
    _adopt(e, request);
    _entries[e.id] = e;
    _indexEntry(e);
    _requests[e.id] = request;
    e.state = DownloadState.queued;
    e.error = null;
    if (!_resume.containsKey(e.id)) { e.received = 0; e.total = null; }
    try { _persist(e); }
    catch (_) {
      e.state = DownloadState.failed; e.error = 'storageError';
      notifyListeners(); return;
    }
    _queue.add(e.id);
    notifyListeners();
    _pump();
  }

  Future<void> retry(String id) async {
    final request = _requests[id];
    if (request != null) await enqueue(request);
  }

  void _pump() {
    while (!_shuttingDown && _active.length < concurrency && _queue.isNotEmpty) {
      final id = _queue.removeFirst();
      final request = _requests[id], e = _entries[id];
      if (request == null || e == null || e.state != DownloadState.queued) continue;
      final token = DownloadToken();
      _active[id] = token;
      unawaited(_run(e, request, token));
    }
  }

  Future<int> _reserve(DownloadEntry entry, DownloadToken token) async {
    _reservationQueue.add(entry.id);
    try {
      while (true) {
        token.check();
        // Preserve arrival order even if a newly started job can probe disk
        // space before an older capacity waiter resumes.
        if (_reservationQueue.first != entry.id) {
          await _waitForReservationChange(token);
          continue;
        }
        int? free;
        try { free = await spaceProbe?.call(_root); } catch (_) { /* Quota still applies. */ }
        token.check();
        final reserved = _reservations.values.fold<int>(0,(sum,n)=>sum+n);
        final stored = _entries.values.where((e)=>e.id!=entry.id && !_reservations.containsKey(e.id))
          .fold<int>(0,(sum,e)=>sum+(e.received>0?e.received:0));
        final quotaRemaining = quotaBytes - stored - reserved;
        var limit = _transport.maxBytes < quotaRemaining ? _transport.maxBytes : quotaRemaining;
        if (free != null) {
          // Free space already excludes this job's existing partial. Other
          // outstanding reservations are conservatively subtracted in full.
          final available = free - diskReserveBytes - reserved + (entry.received>0?entry.received:0);
          if (available < limit) limit = available;
        }
        // Another transfer reserves its maximum, not its final size. Wait for
        // that reservation to settle instead of rejecting work that may fit,
        // or imposing a smaller limit that would cause a false sizeLimit error.
        if (reserved > 0 && limit < _transport.maxBytes) {
          await _waitForReservationChange(token);
          continue;
        }
        if (limit <= 0) throw const DownloadFailure('insufficientSpace');
        _reservations[entry.id] = limit;
        return limit;
      }
    } finally {
      _reservationQueue.remove(entry.id);
      _notifyReservationChange();
    }
  }

  Future<void> _waitForReservationChange(DownloadToken token) async {
    final cancelled = Completer<void>();
    final detach = token.onCancel(() => cancelled.complete());
    try {
      await Future.any([_reservationChanged.future, cancelled.future]);
      token.check();
    } finally { detach(); }
  }

  void _notifyReservationChange() {
    final changed = _reservationChanged;
    _reservationChanged = Completer<void>();
    changed.complete();
  }

  void _releaseReservation(String id) {
    if (_reservations.remove(id) == null) return;
    _notifyReservationChange();
  }

  void _state(DownloadEntry e, DownloadState state, {String? error}) {
    e.state = state; e.error = error;
    _persist(e);
    notifyListeners();
  }

  Future<void> _run(DownloadEntry e, EpisodeDownloadRequest request,
      DownloadToken token) async {
    Directory? job;
    try {
      job = _job(e.id);
      _removeChild(job, 'media');
      if (!_resume.containsKey(e.id)) _removeChild(job, 'staging');
      final limit = await _reserve(e,token);
      token.check();
      _state(e, DownloadState.resolving);
      String? failure;
      var supported = false;
      await for (final media in _resolve(request, token)) {
        token.check();
        if (media.hls) {
          _resume.remove(e.id);
          _removeChild(job, 'staging');
          e.received = 0; e.total = null;
        }
        final staging = _child(job, 'staging');
        await staging.create();
        try {
          if (!_resume.containsKey(e.id)) { e.received = 0; e.total = null; }
          _state(e, DownloadState.downloading);
          final result = await _transport.transfer(media, staging, token, (n,total) {
            e.received = n; e.total = total;
            if (_changed.elapsedMilliseconds >= 250) {
              _changed.reset(); notifyListeners();
            }
          }, verifying: () => _state(e, DownloadState.verifying),
            resume: _resume[e.id], byteLimit: limit, onResume: (value) {
              if (value == null) { _resume.remove(e.id); }
              else { _resume[e.id] = value; }
            });
          token.check();
          if (media.allowed?.call() == false) {
            throw const DownloadFailure('sourceUnavailable');
          }
          // Journal the verified file list before publishing. If the app
          // stops between rename and completion, startup can recover it.
          e.entry = result.entry; e.audio = result.audio; e.files = result.files; e.subtitles = result.subtitles;
          e.received = result.bytes; e.total = result.bytes;
          _resume.remove(e.id);
          _state(e, DownloadState.verifying);
          token.check();
          staging.renameSync(_child(job, 'media').path);
          // A failed final metadata rename must not destroy verified media;
          // the previously persisted verification journal can recover it.
          try { _state(e, DownloadState.completed); }
          catch (_) { e.state = DownloadState.completed; e.error = 'storageError'; notifyListeners(); }
          _requests.remove(e.id);
          _resume.remove(e.id);
          return;
        } on DownloadFailure catch (err) {
          token.check();
          failure = err.code;
          supported |= !err.unsupported;
        } on FileSystemException {
          rethrow;
        } catch (_) {
          token.check(); failure = 'transferError'; supported = true;
        }
        _resume.remove(e.id);
        _removeChild(job, 'staging');
        _removeChild(job, 'media');
        _state(e, DownloadState.resolving);
      }
      token.check();
      _resume.remove(e.id);
      _removeChild(job, 'staging');
      _state(e, supported ? DownloadState.failed : DownloadState.unavailable,
        error: failure ?? 'noDownloadSource');
    } catch (err) {
      e.entry = null; e.audio = null; e.files = {}; e.subtitles = {};
      try {
        if (job != null) {
          final partial = _resume[e.id];
          final staging = _child(job, 'staging');
          final file = File(p.join(staging.path, 'episode.mp4'));
          var keep = false;
          if ((_stopStates[e.id] == DownloadState.paused ||
              (err is DownloadFailure && err.code == 'insufficientSpace')) && partial != null &&
              _type(file.path) == FileSystemEntityType.file &&
              staging.listSync(followLinks: false).length == 1) {
            final bytes = await file.length();
            if (bytes > 0 && bytes < partial.total && bytes == e.received) {
              partial.bytes = bytes;
              partial.partialDigest = (await sha256.bind(file.openRead()).first).toString();
              e.received = bytes; e.total = partial.total;
              keep = true;
            }
          }
          if (!keep) {
            _resume.remove(e.id);
            _removeChild(job, 'staging');
          }
          _removeChild(job, 'media');
        }
        _state(e, _stopStates[e.id] ?? DownloadState.failed,
          error: token.cancelled ? null : err is FileSystemException
            ? 'storageError' : err is DownloadFailure ? err.code : 'transferError');
      } catch (_) {
        _resume.remove(e.id);
        e.state = _stopStates[e.id] ?? DownloadState.failed;
        e.error = 'storageError';
      }
    } finally {
      if (e.state != DownloadState.completed) {
        if (!_resume.containsKey(e.id)) { e.received = 0; e.total = null; }
        try { _persist(e); } catch (_) { e.error = 'storageError'; }
      }
      _releaseReservation(e.id);
      _active.remove(e.id); _stopStates.remove(e.id);
      notifyListeners(); _pump();
    }
  }

  /// Graceful application exit checkpoints paused transfers. Unexpected
  /// process termination restores the request but may discard unverified bytes.
  Future<void> pauseForExit() async {
    _shuttingDown = true;
    if (!ready) return;
    for (final entry in entries.where((e) => e.running)) {
      stop(entry.id, pause: true);
    }
    if (_active.isEmpty) return;
    final done = Completer<void>();
    void check() {
      if (_active.isEmpty && !done.isCompleted) done.complete();
    }
    addListener(check);
    try {
      check();
      await done.future.timeout(const Duration(seconds: 8));
    } on TimeoutException { /* Incomplete bytes are never marked completed. */ }
    finally { removeListener(check); }
  }

  void stop(String id, {required bool pause}) {
    final e = _entries[id];
    if (e == null || !e.running) return;
    final state = pause ? DownloadState.paused : DownloadState.cancelled;
    final token = _active[id];
    if (token != null) {
      _stopStates[id] = state;
      token.cancel();
    } else {
      _queue.remove(id);
      try {
        if (!pause || !_resume.containsKey(id)) {
          _resume.remove(id);
          _removeChild(_job(id), 'staging');
          e.received = 0; e.total = null;
        }
        _state(e, state);
      } catch (_) { e.state = state; e.error = 'storageError'; notifyListeners(); }
    }
  }

  Future<void> delete(String id) async {
    if (_active.containsKey(id) || _playing.contains(id) || !_deleting.add(id)) return;
    try {
      _queue.remove(id);
      final dir = _job(id);
      if (await dir.exists()) await dir.delete(recursive: true);
      final entry = _entries.remove(id);
      if (entry != null) _unindexEntry(entry);
      _requests.remove(id); _resume.remove(id);
    } finally { _deleting.remove(id); notifyListeners(); }
  }

  /// Reserve the entry while it is open so deletion cannot race the player.
  Future<LocalDownload?> open(String id) async {
    final e = _entries[id];
    if (e == null || e.state != DownloadState.completed ||
        _deleting.contains(id) || !_playing.add(id)) return null;
    notifyListeners();
    try {
      if (!_checkFiles(e)) throw const DownloadFailure('missingFile');
      final dir = _child(_job(id), 'media');
      for (final f in e.files.entries) {
        final file = File(p.join(dir.path, f.key));
        final digest = (await sha256.bind(file.openRead()).first).toString();
        if (digest != f.value.digest) throw const DownloadFailure('missingFile');
      }
      final media = File(p.join(dir.path, e.entry!));
      if (e.entry == 'episode.m3u8') {
        if (media.lengthSync() > 1024 * 1024 || !EpisodeDownloadTransport.validLocalPlaylist(
            await media.readAsString(), e.files.keys.toSet())) {
          throw const DownloadFailure('missingFile');
        }
      } else if (!await EpisodeDownloadTransport.validMp4(media)) {
        throw const DownloadFailure('missingFile');
      }
      final audio = e.audio == null ? null : File(p.join(dir.path, e.audio!));
      if (audio != null && !await EpisodeDownloadTransport.validMp4(audio)) {
        throw const DownloadFailure('missingFile');
      }
      return LocalDownload(media,
        {for (final sub in e.subtitles.entries) File(p.join(dir.path, sub.key)): sub.value}, audio: audio);
    } catch (_) {
      _playing.remove(id);
      try { _state(e, DownloadState.failed, error: 'missingFile'); }
      catch (_) { e.error = 'storageError'; }
      notifyListeners();
      return null;
    }
  }

  void close(String id) {
    _playing.remove(id);
    notifyListeners();
  }

  void savePosition(String id, Duration position) {
    final e = _entries[id];
    if (e == null || e.state != DownloadState.completed) return;
    e.position = position.inSeconds;
    try { _persist(e); } catch (_) { /* Keep video playable if disk is full. */ }
  }
}
