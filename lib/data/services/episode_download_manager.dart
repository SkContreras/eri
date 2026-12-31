import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:jiruhub/services/achievements/medal_book.dart' show FinishedRelease;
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
    List<Object?>? seriesIdentity, Iterable<List<Object?>> aliasIdentities = const [], this.medalId, this.finishedRelease,
    this.canonical = false, this.lowData = false, this.allowPresence=false})
    : id = hashIdentity(identity),
      seriesKey = hashIdentity(seriesIdentity ?? identity),
      aliases = Set.unmodifiable(aliasIdentities.take(64).map(hashIdentity)),
      candidates = List.unmodifiable(candidates);
  EpisodeDownloadRequest.restore({required this.id, required this.title,
    required this.group, required this.episode, required List<DownloadCandidate> candidates,
    required this.seriesKey, Set<String> aliases = const {}, this.canonical = false, this.medalId, this.finishedRelease,
    this.lowData = false,this.allowPresence=false}) : candidates = List.unmodifiable(candidates),
    aliases = Set.unmodifiable(aliases);
  final String id, title, group, episode, seriesKey;
  final String? medalId;
  final FinishedRelease? finishedRelease;
  final Set<String> aliases;
  final List<DownloadCandidate> candidates;
  final bool canonical, lowData, allowPresence;
  static String hashIdentity(List<Object?> identity) =>
    sha256.convert(utf8.encode(jsonEncode(identity))).toString();
}

class DownloadEntry {
  DownloadEntry({required this.id, required this.title, required this.group,
    required this.episode, this.allowPresence=false, String? seriesKey, this.canonicalId, this.medalId, this.finishedRelease,
    Iterable<String> aliases = const [], DateTime? created})
    : seriesKey = seriesKey ?? id, aliases = aliases.toSet(),
      created = created ?? DateTime.now();
  final String id;
  String title, group, episode, seriesKey;
  String? canonicalId;
  String? medalId;
  FinishedRelease? finishedRelease;
  // Older journals cannot establish whether a source was marked adult.
  bool allowPresence;
  final Set<String> aliases;
  DownloadState state = DownloadState.queued;
  int received = 0;
  int? total;
  String? error, entry, audio;
  Map<String, ({int size, String digest})> files = {};
  Map<String, String> subtitles = {};
  int position = 0;
  final DateTime created;

  bool get hasManifest => entry != null && files.containsKey(entry);
  bool get canOpen => state == DownloadState.completed ||
      (state == DownloadState.failed && hasManifest);

  bool get running => const {DownloadState.queued, DownloadState.resolving,
    DownloadState.downloading, DownloadState.verifying}.contains(state);
  double? _hlsFraction;
  double? get fraction {
    if (total != null && total! > 0) {
      return (received / total!).clamp(0.0, 1.0).toDouble();
    }
    return state == DownloadState.downloading ? _hlsFraction : null;
  }

  Map<String, Object?> toJson() => {
    'version': 1, 'id': id, 'allowPresence':allowPresence, 'title': title, 'group': group, 'episode': episode,
    'seriesKey': seriesKey, 'canonicalId': canonicalId, 'aliases': aliases.toList(),
    if (medalId != null) 'medalId': medalId,
    if (finishedRelease != null) 'finishedRelease': finishedRelease!.toJson(),
    'state': state.name, 'received': received, 'total': total, 'error': error,
    'entry': entry, 'audio': audio, 'position': position, 'created': created.toIso8601String(),
    'files': {for (final f in files.entries) f.key:
      {'size': f.value.size, 'digest': f.value.digest}},
    'subtitles': subtitles,
  };

  static DownloadEntry fromJson(Map<String, dynamic> json, String id) {
    if (json['version'] != 1 || json['id'] != id) throw const FormatException();
    final key = json['seriesKey'], canonical = json['canonicalId'], aliases = json['aliases'];
    final value = DownloadEntry(id: id, allowPresence:json['allowPresence']==true, title: json['title'] as String,
      created: DateTime.parse(json['created'] as String),
      group: json['group'] as String, episode: json['episode'] as String,
      seriesKey: validDownloadHash(key) ? key as String : id,
      canonicalId: validDownloadHash(canonical) ? canonical as String : null,
      medalId: validDownloadHash(json['medalId']) ? json['medalId'] as String : null,
      finishedRelease: FinishedRelease.fromJournal(json['finishedRelease']),
      aliases: aliases is List ? aliases.take(64).where(validDownloadHash).cast<String>() : const []);
    value.state = DownloadState.values.byName(json['state'] as String);
    value.received = json['received'] as int;
    value.total = json['total'] as int?;
    value.error = json['error'] as String?;
    value.entry = json['entry'] as String?;
    value.audio = json['audio'] as String?;
    value.position = (json['position'] as int? ?? 0).clamp(0, 1 << 31).toInt();
    final data = json['files'] as Map<String, dynamic>;
    if (data.length > 12020) throw const FormatException();
    for (final f in data.entries) {
      if (!safeFileName(f.key) || f.value is! Map) throw const FormatException();
      final size = f.value['size'], digest = f.value['digest'];
      if (size is! int || size <= 0 || digest is! String ||
          !validDownloadHash(digest)) {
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

  static bool safeFileName(String name) => EpisodeDownloadTransport.safeFileName(name);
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
  final _hls = <String, HlsResume>{};
  bool _hasPartial(String id) => _resume.containsKey(id) || _hls[id]?.hasParts == true;
  final _queue = Queue<String>();
  final _active = <String, DownloadToken>{};
  final _stopStates = <String, DownloadState>{};
  final _deleting = <String>{};
  final _playing = <String>{};
  // Trust only checks made by this process, never timestamps from record.json.
  final _verified = <String, Map<String, DownloadFileStamp>>{};
  final _positionWrites = <String, Future<void>>{};

  Future<void>? _initialization;
  late Directory _root;
  bool ready = false;
  bool _switching = false, _shuttingDown = false;
  bool get canChangeFolder => (ready || storageError != null) &&
      _initialization == null && !_switching && _entries.isEmpty && _active.isEmpty;
  String? storageError;
  final _changed = Stopwatch()..start();

  // Progress updates change the entries, never their creation order.
  // Reuse the immutable list until membership changes.
  List<DownloadEntry>? _ordered;
  List<DownloadEntry> get entries => _ordered ??= UnmodifiableListView(
    _entries.values.toList(growable: false)
      ..sort((a, b) => b.created.compareTo(a.created)),
  );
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
    if (_aliases.isEmpty) return null;
    final direct = _aliases[request.id];
    if (direct == null && request.aliases.isEmpty) return null;

    // This lookup runs for every visible download button on progress events.
    // Keep a single candidate instead of collecting and sorting all matches.
    DownloadEntry? best;
    int priority(DownloadEntry entry) =>
        entry.state == DownloadState.completed ? 0 : entry.running ? 1 : 2;

    bool consider(Set<String>? ids) {
      if (ids == null) return true;
      for (final id in ids) {
        final entry = _entries[id];
        if (entry == null ||
            (request.canonical && entry.canonicalId != null &&
                entry.canonicalId != request.id)) {
          continue;
        }
        final previous = best;
        if (previous == null) {
          best = entry;
          continue;
        }
        if (identical(previous, entry)) continue;
        if (!request.canonical) return false;
        final order = priority(entry).compareTo(priority(previous));
        if (order < 0 || (order == 0 && entry.created.isBefore(previous.created))) {
          best = entry;
        }
      }
      return true;
    }

    if (!consider(direct)) return null;
    for (final alias in request.aliases) {
      if (!consider(_aliases[alias])) return null;
    }
    return best;
  }

  bool _adopt(DownloadEntry entry, EpisodeDownloadRequest request) {
    var changed = false;
    if (request.medalId != null && entry.medalId == null) {
      entry.medalId = request.medalId;
      changed = true;
    }
    if (entry.finishedRelease == null && request.finishedRelease != null &&
        request.canonical && request.medalId == entry.medalId) {
      entry.finishedRelease = request.finishedRelease;
      changed = true;
    }
    if (entry.allowPresence && !request.allowPresence) {
      entry.allowPresence=false;
      changed=true;
    }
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

  Future<void> initialize() {
    if (ready || _switching) return Future.value();
    return _initialization ??= _load().whenComplete(() {
      _initialization = null;
      notifyListeners();
    });
  }
  static FileSystemEntityType _type(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);

  Directory _job(String id) {
    if (!validDownloadHash(id)) throw const DownloadFailure('storageError');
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
      final hls = _hls[e.id]?.toCheckpoint();
      if (hls != null) data['hlsResume'] = hls;
    }
    temp.writeAsStringSync(jsonEncode(data), flush: true);
    temp.renameSync(target.path);
  }

  void _removeChild(Directory dir, String name) {
    final child = _child(dir, name);
    if (child.existsSync()) child.deleteSync(recursive: true);
  }

  Future<bool> _checkFiles(DownloadEntry e, Directory dir, {bool verify = false}) async {
    if (!e.hasManifest || (e.entry != 'episode.mp4' && e.entry != 'episode.m3u8')) return false;
    if (!await dir.exists()) return false;
    final cached = _verified[e.id];
    final checked = <String, DownloadFileStamp>{};
    var count = 0;
    await for (final child in dir.list(followLinks: false)) {
      final name = p.basename(child.path);
      final expected = e.files[name];
      if (child is! File || expected == null) return false;
      final stamp = downloadFileStamp(await child.stat());
      if (stamp.size != expected.size) return false;
      if (verify) {
        if (cached?[name] != stamp) {
          final digest = await sha256.bind(child.openRead()).first;
          if (digest.toString() != expected.digest ||
              downloadFileStamp(await child.stat()) != stamp) return false;
        }
        checked[name] = stamp;
      }
      count++;
    }
    if (count != e.files.length) return false;
    if (verify) _verified[e.id] = checked;
    return true;
  }

  Future<bool> _recoverMedia(DownloadEntry entry, Directory job) async {
    final media = _child(job, 'media');
    if (await media.exists()) return _checkFiles(entry, media, verify: entry.state == DownloadState.failed);
    final staging = _child(job, 'staging');
    if (!await _checkFiles(entry, staging, verify: true)) return false;
    await staging.rename(media.path);
    return true;
  }

  Future<void> _readPosition(DownloadEntry entry, Directory job) async {
    final file = File(p.join(job.path, 'position'));
    try {
      if (_type(file.path) != FileSystemEntityType.file || await file.length() > 12) return;
      final seconds = int.tryParse(await file.readAsString());
      if (seconds != null && seconds >= 0) entry.position = seconds;
    } on FileSystemException { /* The manifest retains the legacy position. */ }
  }

  static (DownloadEntry,Map<String,dynamic>) _decodeJournal(String raw,String id) {
    final data = jsonDecode(raw) as Map<String,dynamic>;
    final entry = DownloadEntry.fromJson(data,id);
    // The potentially large file table is already represented by entry.
    data.remove('files');
    return (entry,data);
  }

  static Future<(DownloadEntry,Map<String,dynamic>)?> _readJournal(
      Directory child,String id) async {
    final target = File(p.join(child.path,'record.json'));
    final temp = File(p.join(child.path,'record.tmp'));
    for(final file in [target,temp]){
      final type = await FileSystemEntity.type(file.path,followLinks:false);
      if(type==FileSystemEntityType.notFound)continue;
      if(type!=FileSystemEntityType.file)return null;
      if(await file.length()>4*1024*1024)continue;
      late final (DownloadEntry,Map<String,dynamic>) row;
      try {
        final raw=await file.readAsString();
        row=raw.length>=128*1024
            ? await Isolate.run(()=>_decodeJournal(raw,id))
            : _decodeJournal(raw,id);
      }on FormatException{continue;}
      on TypeError{continue;}
      on ArgumentError{continue;}
      if(file==temp){
        // Only a validated sidecar for this exact job can repair a torn
        // record. Rename directly so the sole valid copy is never truncated.
        final type=await FileSystemEntity.type(target.path,followLinks:false);
        if(type!=FileSystemEntityType.file && type!=FileSystemEntityType.notFound)return null;
        await temp.rename(target.path);
      }
      return row;
    }
    return null;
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
        if (child is! Directory || !validDownloadHash(id)) continue;
        try {
          final journal = await _readJournal(child,id);
          if (journal == null) continue;
          final (value,data) = journal;
          final rows = data['retry'];
          if (value.state != DownloadState.completed && rows is List) {
            final candidates = rows.take(12).map(DownloadCandidate.fromRetryJson)
              .whereType<DownloadCandidate>().toList();
            if (candidates.isNotEmpty) {
              _requests[id] = EpisodeDownloadRequest.restore(id: id, title: value.title,allowPresence:value.allowPresence,
                group: value.group, episode: value.episode, candidates: candidates,
                seriesKey: value.seriesKey, aliases: value.aliases, medalId: value.medalId,
                finishedRelease: value.finishedRelease,
                canonical: value.canonicalId == id, lowData: data['lowData'] == true);
            }
          }
          final initialState = value.state, initialError = value.error;
          if (value.hasManifest &&
              (value.canOpen || value.state == DownloadState.verifying)) {
            // A verified journal is recoverable on either side of the rename.
            // An unavailable drive or a damaged sidecar must never erase media.
            try {
              final valid = await _recoverMedia(value, child);
              value.state = valid ? DownloadState.completed : DownloadState.failed;
              value.error = valid ? null : 'missingFile';
            } catch (_) {
              value.state = DownloadState.failed;
              value.error = 'storageError';
            }
            value.received = value.files.values.fold(0, (int n, f) => n + f.size);
            value.total = value.received;
            await _readPosition(value, child);
            if (value.state == DownloadState.completed) _requests.remove(id);
          } else {
            final checkpoint = Mp4Resume.fromCheckpoint(data['resume']);
            final hls = HlsResume.fromCheckpoint(data['hlsResume']);
            final staging = _child(child, 'staging');
            final partial = File(p.join(staging.path, 'episode.mp4'));
            if (checkpoint != null && _type(partial.path) == FileSystemEntityType.file &&
                await partial.length() == checkpoint.bytes &&
                await staging.list(followLinks: false).take(2).length == 1) {
              _resume[id] = checkpoint;
            } else if (hls != null && await staging.exists()) {
              await hls.prune(staging);
              if (hls.hasParts) _hls[id] = hls;
            } else {
              _removeChild(child, 'staging');
            }
            if (value.running) value.state = DownloadState.paused;
            if (value.state == DownloadState.paused && !_requests.containsKey(id)) {
              value.error = 'reopenEpisode';
            }
            if (value.state == DownloadState.completed) {
              value.state = DownloadState.failed;
              value.error = 'missingFile';
            }
            value.received = _resume[id]?.bytes ?? _hls[id]?.bytes ?? 0;
            value.total = _resume[id]?.total;
          }
          _entries[id] = value;
          _ordered = null;
          _indexEntry(value);
          if (initialState != value.state || initialError != value.error) _persist(value);
        } catch (_) { /* A corrupt record must not block the library. */ }
      }
      ready = true;
      storageError = null;
    } catch (_) {
      // A partial directory enumeration cannot be used as a library.
      _ordered = null;
      _entries.clear(); _aliases.clear(); _resume.clear(); _hls.clear(); _requests.clear(); _verified.clear();
      storageError = 'storageError';
    }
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
      ready = true;
      storageError = null;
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
    final e = prior ?? DownloadEntry(id: request.id, title: request.title,allowPresence:request.allowPresence,
      group: request.group, episode: request.episode, seriesKey: request.seriesKey,
      canonicalId: request.canonical ? request.id : null, aliases: request.aliases);
    _adopt(e, request);
    if (prior == null) {
      _entries[e.id] = e;
      _ordered = null;
    }
    _indexEntry(e);
    _requests[e.id] = request;
    e.state = DownloadState.queued;
    e.error = null;
    if (!_hasPartial(e.id)) { e.received = 0; e.total = null; }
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
        // A verified partial already has a known full size. Do not fall
        // through to a fresh GET (or an alternative) that would truncate it.
        final partial = _resume[entry.id];
        if (limit <= 0 || (partial != null && partial.total > limit)) {
          throw const DownloadFailure('insufficientSpace');
        }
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
    // On restart every transient state becomes paused. The queued record
    // already holds the retry locator. Flush the verified journal before
    // publishing media and retain the durable terminal / pause checkpoints.
    if (!e.running || e.hasManifest) _persist(e);
    notifyListeners();
  }

  Future<void> _run(DownloadEntry e, EpisodeDownloadRequest request,
      DownloadToken token) async {
    Directory? job;
    try {
      job = _job(e.id);
      _verified.remove(e.id);
      _removeChild(job, 'media');
      if (!_hasPartial(e.id)) _removeChild(job, 'staging');
      final limit = await _reserve(e,token);
      token.check();
      _state(e, DownloadState.resolving);
      String? failure;
      var supported = false;
      await for (final media in _resolve(request, token)) {
        token.check();
        if (media.hls) {
          if (_resume.remove(e.id) != null) _removeChild(job, 'staging');
          _hls.putIfAbsent(e.id, HlsResume.new);
        } else if (_hls.remove(e.id) != null) {
          _removeChild(job, 'staging');
        }
        final staging = _child(job, 'staging');
        await staging.create();
        try {
          if (!_hasPartial(e.id)) { e.received = 0; e.total = null; }
          e._hlsFraction = null;
          _state(e, DownloadState.downloading);
          final result = await _transport.transfer(media, staging, token, (n,total) {
            e.received = n; e.total = total;
            e._hlsFraction = _hls[e.id]?.completedFraction;
            if (_changed.elapsedMilliseconds >= 250) {
              _changed.reset(); notifyListeners();
            }
          }, verifying: () => _state(e, DownloadState.verifying),
            resume: _resume[e.id], hlsResume: _hls[e.id], byteLimit: limit, onResume: (value) {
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
          _resume.remove(e.id); _hls.remove(e.id);
          _state(e, DownloadState.verifying);
          token.check();
          try {
            staging.renameSync(_child(job, 'media').path);
          } on FileSystemException {
            // Keep the durable manifest and staged files for a local retry.
            e.state = DownloadState.failed;
            e.error = 'storageError';
            return;
          }
          _verified[e.id] = result.verified;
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
        // Keep the last recoverable attempt until a new candidate actually
        // arrives. A changed representation is checked by the transport.
        final transient = const {'httpError','transferError','incomplete','retryLater'}.contains(failure);
        if (!transient || !_hasPartial(e.id)) {
          _resume.remove(e.id); _hls.remove(e.id);
          _removeChild(job, 'staging');
        }
        _removeChild(job, 'media');
        _state(e, DownloadState.resolving);
      }
      token.check();
      if (_hasPartial(e.id)) throw DownloadFailure(failure ?? 'noDownloadSource');
      _resume.remove(e.id); _hls.remove(e.id);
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
          final recoverable = _stopStates[e.id] == DownloadState.paused ||
              (!token.cancelled && err is DownloadFailure && const {
                'insufficientSpace','httpError','transferError','incomplete','retryLater','noDownloadSource',
              }.contains(err.code));
          final hls = _hls[e.id];
          if (recoverable && hls != null && hls.hasParts) {
            await hls.prune(staging);
            e.received = hls.bytes; e.total = null;
            keep = hls.hasParts;
          }
          if (recoverable && partial != null &&
              _type(file.path) == FileSystemEntityType.file &&
              staging.listSync(followLinks: false).length == 1) {
            final bytes = await file.length();
            if (bytes > 0 && bytes < partial.total && bytes == e.received) {
              // The transport issues a new validator once writing begins.
              // A retry that never reached that point (e.g. low space) must
              // never re-sign a changed file with the original validator.
              final digest = (await sha256.bind(file.openRead()).first).toString();
              if (partial.partialDigest == null ||
                  (partial.partialDigest == digest && partial.bytes == bytes)) {
                partial.bytes = bytes;
                partial.partialDigest = digest;
                e.received = bytes; e.total = partial.total;
                keep = true;
              }
            }
          }
          if (!keep) {
            _resume.remove(e.id); _hls.remove(e.id);
            _removeChild(job, 'staging');
          }
          _removeChild(job, 'media');
        }
        _state(e, _stopStates[e.id] ?? DownloadState.failed,
          error: token.cancelled ? null : err is FileSystemException
            ? 'storageError' : err is DownloadFailure ? err.code : 'transferError');
      } catch (_) {
        _resume.remove(e.id); _hls.remove(e.id);
        e.state = _stopStates[e.id] ?? DownloadState.failed;
        e.error = 'storageError';
      }
    } finally {
      if (e.state != DownloadState.completed) {
        if (!e.hasManifest && !_hasPartial(e.id)) { e.received = 0; e.total = null; }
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
        if (!pause || !_hasPartial(id)) {
          _resume.remove(id); _hls.remove(id);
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
      await _positionWrites[id];
      final dir = _job(id);
      if (await dir.exists()) await dir.delete(recursive: true);
      final entry = _entries.remove(id);
      if (entry != null) {
        _unindexEntry(entry);
        _ordered = null;
      }
      _requests.remove(id); _resume.remove(id); _hls.remove(id); _verified.remove(id);
    } finally { _deleting.remove(id); notifyListeners(); }
  }

  /// Reserve the entry while it is open so deletion cannot race the player.
  Future<LocalDownload?> open(String id) async {
    final e = _entries[id];
    if (e == null || !e.canOpen ||
        _deleting.contains(id) || !_playing.add(id)) return null;
    notifyListeners();
    try {
      final job = _job(id);
      final dir = _child(job, 'media');
      if ((!await dir.exists() && !await _recoverMedia(e, job)) ||
          !await _checkFiles(e, dir, verify: true)) {
        throw const DownloadFailure('missingFile');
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
      if (e.state != DownloadState.completed || e.error != null) {
        try { _state(e, DownloadState.completed); } catch (_) { e.error = 'storageError'; }
      }
      return LocalDownload(media,
        {for (final sub in e.subtitles.entries) File(p.join(dir.path, sub.key)): sub.value}, audio: audio);
    } catch (err) {
      _playing.remove(id);
      _verified.remove(id);
      if (err is FileSystemException || err is DownloadFailure && err.code == 'storageError') {
        e.state = DownloadState.failed;
        e.error = 'storageError';
      } else {
        try { _state(e, DownloadState.failed, error: 'missingFile'); }
        catch (_) { e.error = 'storageError'; }
      }
      notifyListeners();
      return null;
    }
  }

  void close(String id) {
    _playing.remove(id);
    notifyListeners();
  }

  Future<void> savePosition(String id, Duration position) {
    final e = _entries[id];
    if (e == null || e.state != DownloadState.completed || _deleting.contains(id) ||
        position.isNegative) return Future.value();
    if (e.position == position.inSeconds) return _positionWrites[id] ?? Future.value();
    e.position = position.inSeconds;
    return _positionWrites[id] ??= Future.microtask(() => _writePosition(e));
  }

  Future<void> _writePosition(DownloadEntry e) async {
    // Coalesce seeks during a write and publish only a complete position.
    try {
      final job = _job(e.id);
      final target = File(p.join(job.path, 'position'));
      final temp = File(p.join(job.path, 'position.tmp'));
      int saved;
      do {
        saved = e.position;
        for (final file in [temp, target]) {
          final type = await FileSystemEntity.type(file.path, followLinks: false);
          if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) return;
        }
        await temp.writeAsString(saved.toString(), flush: true);
        await temp.rename(target.path);
      } while (e.position != saved && !_deleting.contains(e.id));
    } on FileSystemException { /* Keep the episode playable if storage is unavailable. */ }
    on DownloadFailure { /* The storage path changed since playback began. */ }
    finally { _positionWrites.remove(e.id); }
  }
}
