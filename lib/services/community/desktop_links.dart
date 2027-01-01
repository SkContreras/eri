import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../repository_link.dart';
import '../watch_party/protocol.dart';
import 'links.dart';

/// A second launch from the browser forwards only a validated action.
/// Bind to loopback, authenticate both processes with a per-launch nonce in
/// the user cache, and never put the room fragment or login token on disk.
class DesktopLinks {
  static final shared = DesktopLinks();
  final _links = StreamController<EriLink>();
  late final Stream<EriLink> links = _links.stream.asBroadcastStream();
  // Keep installation requests separate from chat and public share links.
  final _repositories = StreamController<RepositoryLink>();
  late final Stream<RepositoryLink> repositories =
      _repositories.stream.asBroadcastStream();
  ServerSocket? _listener;
  File? _endpoint;
  String? _ticket;
  static const _limit = Duration(seconds: 2);
  static String _mac(String key, String body) =>
      Hmac(sha256, ascii.encode(key)).convert(utf8.encode(body)).toString();

  // Unix file locks serialize processes. Serialize callers in this isolate too.
  static Future<void> _launch = Future.value();
  Future<bool> start(List<String> args, {Directory? directory}) {
    final started = _launch.then((_) => _start(args, directory));
    _launch = started.then<void>((_) {}, onError: (Object _) {});
    return started;
  }

  Future<bool> _start(List<String> args, Directory? directory) async {
    if (!Platform.isLinux && !Platform.isWindows) return false;
    final raw = args.where((s) => s.startsWith('sameeri://')).firstOrNull;
    final intent = raw == null ? null : EriLink.parse(raw);
    final repo = raw == null ? null : RepositoryLink.parse(raw);
    if (raw != null && intent == null && repo == null) return true;
    RandomAccessFile? lock;
    try {
      final dir = directory ?? await getApplicationCacheDirectory();
      await dir.create(recursive: true);
      const endpoint = bool.fromEnvironment('ERI_READER_TRIAL')
          ? 'sameeri-reader-trial-links-v1'
          : 'sameeri-links-v1';
      final file = File(p.join(dir.path, endpoint));
      // Keep the lock file across launches so waiters always lock the same inode.
      lock = await File('${file.path}.lock').open(mode: FileMode.append);
      await lock.lock(FileLock.blockingExclusive);
      if (await _forward(file, raw)) return true;
      final key = newPartyKey();
      final server = _listener = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      server.listen(
        (socket) => unawaited(_receive(socket, key)),
        onError: (_) {},
      );
      _ticket = '${server.port} $key';
      _endpoint = file;
      final pending = File('${file.path}.$pid.tmp');
      await pending.writeAsString(_ticket!, flush: true);
      if (Platform.isLinux) {
        await Process.run('/usr/bin/chmod', ['600', pending.path]);
      }
      await pending.rename(file.path);
    } catch (_) {
      // A read-only cache must not prevent a cold launch.
    } finally {
      await lock?.close();
    }
    if (intent != null) _links.add(intent);
    if (repo != null) _repositories.add(repo);
    return false;
  }

  Future<bool> _forward(File file, String? raw) async {
    Socket? socket;
    try {
      if (!await file.exists() || await file.length() > 60) return false;
      final parts = (await file.readAsString()).split(' ');
      if (parts.length != 2 || !validKey(parts.last)) return false;
      final peer = socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        int.parse(parts.first),
        timeout: _limit,
      );
      final challenge = newPartyKey();
      peer.writeln(challenge);
      final lines = StreamIterator(
        peer
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .timeout(_limit),
      );
      if (!await lines.moveNext() ||
          lines.current != _mac(parts.last, challenge)) {
        return false;
      }
      if (raw == null) return true;
      peer.writeln('${_mac(parts.last, '$challenge/$raw')} $raw');
      return await lines.moveNext() && lines.current == 'ok';
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<void> _receive(Socket socket, String key) async {
    final timer = Timer(_limit, socket.destroy);
    try {
      var bytes = 0;
      final lines = StreamIterator(
        socket
            .takeWhile((chunk) => (bytes += chunk.length) <= 768)
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      if (!await lines.moveNext() || !validKey(lines.current)) return;
      final challenge = lines.current;
      socket.writeln(_mac(key, challenge));
      await socket.flush();
      if (!await lines.moveNext()) return;
      final parts = lines.current.split(' ');
      if (parts.length != 2 ||
          parts.first != _mac(key, '$challenge/${parts.last}')) {
        return;
      }
      final link = EriLink.parse(parts.last);
      if (_links.isClosed) return;
      if (link != null) {
        _links.add(link);
      } else {
        final repo = RepositoryLink.parse(parts.last);
        if (repo == null) return;
        _repositories.add(repo);
      }
      socket.writeln('ok');
      await socket.flush();
    } catch (_) {
      // Incomplete or unrelated local connection.
    } finally {
      timer.cancel();
      socket.destroy();
    }
  }

  Future<void> close() async {
    await _listener?.close();
    final file = _endpoint;
    if (file != null) {
      try {
        if (await file.readAsString() == _ticket) await file.delete();
      } catch (_) {}
    }
    unawaited(_links.close());
    unawaited(_repositories.close());
  }
}
