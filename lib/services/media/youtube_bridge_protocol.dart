import 'dart:convert';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_trailer_audio.dart';

typedef YouTubeTimeline = ({Duration position, Duration duration});

/// Treat every channel payload as untrusted, including current-generation
/// messages. A generation is a freshness check, not authentication.
class YouTubeBridgeMessage {
  const YouTubeBridgeMessage._(this.type, this.generation, this.value);
  final String type;
  final int generation;
  final Object? value;

  static const maxMessageLength = 1024;
  static const maxGeneration = 9007199254740991;
  static const states = {-1, 0, 1, 2, 3, 5};
  static const errorCodes = {2, 5, 100, 101, 150, 153,
    'invalidOrigin', 'invalidVideoId', 'invalidLimit', 'loadTimeout',
    'apiLoad', 'playerCommand', 'unknown'};
  static const stopReasons = {'hidden', 'durationLimit', 'replaced',
    'requested', 'disposed'};

  static YouTubeBridgeMessage? decode(String raw, {String? expectedNonce}) =>
      inspect(raw, expectedNonce: expectedNonce).message;

  /// Authenticates the bounded envelope before interpreting the event schema.
  static ({YouTubeBridgeMessage? message, int? authenticatedGeneration}) inspect(
      String raw, {String? expectedNonce}) {
    const ignored = (message: null, authenticatedGeneration: null);
    if (raw.length > maxMessageLength) return ignored;
    final Object? object;
    try {
      object = jsonDecode(raw);
    } on FormatException {
      return ignored;
    }
    if (object is! Map<String, dynamic>) return ignored;
    if (expectedNonce != null && object.remove('nonce') != expectedNonce) return ignored;
    final generation = object['generation'];
    if (generation is! int || generation < -1 || generation > maxGeneration) {
      return ignored;
    }
    return (
      message: _decodeEvent(object, generation),
      authenticatedGeneration: expectedNonce == null ? null : generation,
    );
  }

  static YouTubeBridgeMessage? _decodeEvent(
      Map<String, dynamic> object, int generation) {
    final type = object['type'];
    if (type is! String) return null;
    String? field;
    switch (type) {
      case 'bridgeReady':
        if (generation != -1) return null;
        break;
      case 'loading':
      case 'ready':
      case 'autoplayBlocked':
      case 'ended':
      case 'resetDone':
        break;
      case 'audioChanged':
        field = 'audio';
        if (HomeTrailerAudio.decode(object[field]) == null) return null;
        break;
      case 'timeline':
        field = 'time';
        final time = object[field];
        if (time is! Map<String, dynamic> || time.length != 2) return null;
        final position = time['position'], duration = time['duration'];
        if (position is! int || duration is! int ||
            position < 0 || duration < position || duration > maxGeneration) return null;
        break;
      case 'stateChanged':
        field = 'state';
        if (object[field] is! int || !states.contains(object[field])) return null;
        break;
      case 'error':
        field = 'code';
        if (!(object[field] is int || object[field] is String) ||
            !errorCodes.contains(object[field])) return null;
        break;
      case 'stopped':
        field = 'reason';
        if (object[field] is! String || !stopReasons.contains(object[field])) return null;
        break;
      default:
        return null;
    }
    if (type != 'bridgeReady' && generation < 0) return null;
    if (object.length != (field == null ? 2 : 3) ||
        !object.keys.every((key) => key == 'type' || key == 'generation' || key == field)) return null;
    final value = switch (type) {
      'audioChanged' => HomeTrailerAudio.decode(object[field]),
      'timeline' => _timeline(object[field] as Map<String, dynamic>),
      _ => field == null ? null : object[field],
    };
    return YouTubeBridgeMessage._(type, generation, value);
  }

  static YouTubeTimeline _timeline(Map<String, dynamic> time) => (
    position: Duration(milliseconds: time['position'] as int),
    duration: Duration(milliseconds: time['duration'] as int),
  );
}

/// Only a fixed set of outbound operations exists. No arbitrary JS or URL
/// can be passed through this API by a received message.
class YouTubeBridgeCommand {
  const YouTubeBridgeCommand._(this._data);
  final Map<String, Object> _data;

  static bool validOrigin(String origin) {
    final uri = Uri.tryParse(origin);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
      uri.userInfo.isEmpty && !uri.hasQuery && !uri.hasFragment &&
      uri.path.isEmpty && uri.origin == origin;
  }

  static YouTubeBridgeCommand load(int generation, String videoId,
      String origin, int? limitMs, {HomeTrailerAudio audio = const HomeTrailerAudio()}) {
    if (TrailerAsset.youtube(videoId) == null || !validOrigin(origin) ||
        (limitMs != null && (limitMs <= 0 || limitMs > 30000))) {
      throw ArgumentError('Invalid preview configuration');
    }
    return _make('load', generation, {
      'videoId': videoId, 'origin': origin,
      if (limitMs == null) 'fullPreview': true else 'limitMs': limitMs,
      'audio': audio.toMap(),
    });
  }
  static YouTubeBridgeCommand loadMusic(int generation, String videoId, String origin) {
    if (TrailerAsset.youtube(videoId) == null || !validOrigin(origin)) {
      throw ArgumentError('Invalid music configuration');
    }
    return _make('load', generation, {
      'videoId': videoId, 'origin': origin, 'music': true,
    });
  }
  static YouTubeBridgeCommand seek(int generation, Duration position) =>
      _make('seek', generation, {'position': position.inMilliseconds.clamp(0, YouTubeBridgeMessage.maxGeneration)});
  static YouTubeBridgeCommand visibility(int generation, bool visible) =>
      _make('visibility', generation, {'visible': visible});
  static YouTubeBridgeCommand play(int generation) => _make('play', generation);
  static YouTubeBridgeCommand pause(int generation) => _make('pause', generation);
  static YouTubeBridgeCommand mute(int generation, bool muted) =>
      _make('mute', generation, {'muted': muted});
  static YouTubeBridgeCommand reset(int generation) => _make('reset', generation);
  static YouTubeBridgeCommand stop(int generation) => _make('stop', generation);
  static YouTubeBridgeCommand dispose(int generation) => _make('dispose', generation);

  static YouTubeBridgeCommand _make(String type, int generation,
      [Map<String, Object> fields = const {}]) {
    if (generation < 0 || generation > YouTubeBridgeMessage.maxGeneration) {
      throw ArgumentError('Invalid generation');
    }
    return YouTubeBridgeCommand._({'type': type, 'generation': generation, ...fields});
  }

  String get javascript => 'window.SameeriPreviewBridge.command(${jsonEncode(_data)});';
}

/// Navigation policy is a defense in depth, not a network firewall.
class YouTubePreviewNavigation {
  const YouTubePreviewNavigation(this.origin);
  final String origin;

  bool allowsActiveEmbed(String url, String videoId) {
    if (TrailerAsset.youtube(videoId) == null ||
        !allows(url, mainFrame: false, initial: false)) return false;
    return Uri.parse(url).path == '/embed/$videoId';
  }

  bool allows(String url, {required bool mainFrame, required bool initial}) {
    if (mainFrame) return initial && (url == 'about:blank' || url == '$origin/');
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty ||
        uri.port != 443) return false;
    return const {'www.youtube.com', 'www.youtube-nocookie.com'}.contains(uri.host) &&
      (uri.path.startsWith('/embed/') || uri.path == '/embed');
  }
}
