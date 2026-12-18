import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:html/parser.dart' as html;
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';

/// A browser destination only. Never pass web metadata to Eri's router,
/// extension importer or player.
class ChatWebLink {
  const ChatWebLink._(this.uri);
  final Uri uri;

  static final _reserved = Uri.parse(partySite).host;
  static final _host = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
  );
  static final _unsafe = RegExp(
    r'[\s\x00-\x1f\x7f-\x9f\\<>"\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]|%(?:0a|0d|00|5c)',
    caseSensitive: false,
  );
  static final _download = RegExp(
    r'\.(?:[cm]?js|exe|msi|msix|apk|appimage|bat|cmd|scr|ps1|sh|dll|so|jar|zip|rar|7z|dmg|deb|rpm|reg|lnk)(?:[.;/\\]|$)',
    caseSensitive: false,
  );

  static ChatWebLink? parse(String text) {
    if (text.length > 2048 ||
        !text.startsWith('https://') ||
        _unsafe.hasMatch(text)) {
      return null;
    }
    try {
      final uri = Uri.parse(text);
      final host = uri.host;
      final authority = text
          .substring(8)
          .split(RegExp('[/?#]'))
          .first
          .toLowerCase();
      if ((authority != host && authority != '$host:443') ||
          host.length > 253 ||
          !_host.hasMatch(host) ||
          !PublicSourcePage.validUri(uri) ||
          uri.port != 443 ||
          host == _reserved ||
          const {
            'lan',
            'home',
            'arpa',
            'onion',
            'test',
            'invalid',
            'example',
          }.contains(host.split('.').last) ||
          _download.hasMatch(Uri.decodeComponent(uri.path))) {
        return null;
      }
      return ChatWebLink._(uri);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}

typedef ChatLinkPreview = ({String? title, ui.Image? thumbnail});
typedef _Metadata = ({String? title, String? image});

// Keep the network client and cancellation listeners outside the isolate closure.
Future<_Metadata> _parseHead(Uint8List bytes) =>
    Isolate.run(() => _metadata(bytes));

_Metadata _metadata(Uint8List bytes) {
  final document = html.parse(utf8.decode(bytes, allowMalformed: true));
  final fields = <String, String>{};
  for (final meta in document.querySelectorAll('meta[content]')) {
    final key = meta.attributes['property'] ?? meta.attributes['name'];
    final value = meta.attributes['content']!.trim();
    if (key != null && value.isNotEmpty) {
      fields.putIfAbsent(key.toLowerCase(), () => value);
    }
  }
  final raw =
      fields['og:title'] ??
      fields['twitter:title'] ??
      document.querySelector('title')?.text ??
      '';
  final title = raw
      .replaceAll(
        RegExp(
          r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]',
        ),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return (
    title: title.isEmpty ? null : String.fromCharCodes(title.runes.take(160)),
    image:
        fields['og:image:secure_url'] ??
        fields['og:image'] ??
        fields['og:image:url'] ??
        fields['twitter:image'] ??
        fields['twitter:image:src'],
  );
}

/// One explicit preview request. No global cache, cookies, referrer, script
/// execution, or requests on receipt. Only the original link can be opened.
class ChatPreviewService {
  const ChatPreviewService({
    this.createClient = PublicSourcePage.extensionClient,
  });
  final HttpClient Function() createClient;
  static const _images = {'image/png', 'image/jpeg', 'image/webp'};
  static const _headLimit = 128 * 1024;
  static const _imageLimit = 2 * 1024 * 1024;

  Future<ChatLinkPreview> load(
    ChatWebLink link,
    DiscoverCancellation token,
  ) async {
    token.throwIfCancelled();
    final client = createClient();
    void close() => client.close(force: true);
    final detach = token.onCancel((_) => close());
    final deadline = Timer(const Duration(seconds: 10), close);
    String? title;
    try {
      var result = await _read(client, link.uri, token, imageOnly: false);
      if (!result.image) {
        final metadata = await _parseHead(result.bytes);
        token.throwIfCancelled();
        title = metadata.title;
        final image = metadata.image;
        if (image == null || image.length > 2048) {
          return (title: title, thumbnail: null);
        }
        final target = ChatWebLink.parse(result.uri.resolve(image).toString());
        if (target == null) return (title: title, thumbnail: null);
        result = await _read(client, target.uri, token, imageOnly: true);
      }
      token.throwIfCancelled();
      final thumbnail = await _thumbnail(result.bytes);
      if (token.cancelled) thumbnail.dispose();
      token.throwIfCancelled();
      return (title: title, thumbnail: thumbnail);
    } catch (_) {
      token.throwIfCancelled();
      // A missing image should not discard a useful page title.
      return (title: title, thumbnail: null);
    } finally {
      deadline.cancel();
      detach();
      close();
    }
  }

  Future<({Uri uri, bool image, Uint8List bytes})> _read(
    HttpClient client,
    Uri initial,
    DiscoverCancellation token, {
    required bool imageOnly,
  }) async {
    var uri = initial.removeFragment();
    for (var hop = 0; hop <= 2; hop++) {
      token.throwIfCancelled();
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        [if (!imageOnly) 'text/html', ..._images].join(', '),
      );
      final response = await request.close();
      final stream = StreamIterator<List<int>>(response);
      try {
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || location.length > 2048) break;
          final next = ChatWebLink.parse(uri.resolve(location).toString());
          if (next == null || next.uri.origin != initial.origin) break;
          uri = next.uri.removeFragment();
          continue;
        }
        if (response.statusCode != HttpStatus.ok) break;
        final type = response.headers.contentType?.mimeType;
        final image = _images.contains(type);
        if (!image && (imageOnly || type != 'text/html')) break;
        if (image && response.contentLength > _imageLimit) break;
        final bytes = BytesBuilder(copy: false);
        while (await stream.moveNext()) {
          token.throwIfCancelled();
          final chunk = stream.current;
          if (!image && bytes.length + chunk.length >= _headLimit) {
            bytes.add(chunk.sublist(0, _headLimit - bytes.length));
            break;
          }
          if (bytes.length + chunk.length > _imageLimit) {
            throw const FormatException();
          }
          bytes.add(chunk);
        }
        return (uri: uri, image: image, bytes: bytes.takeBytes());
      } finally {
        await stream.cancel();
      }
    }
    throw const FormatException('Unsupported preview');
  }

  // Display only a bounded first frame, without populating the app image cache.
  Future<ui.Image> _thumbnail(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width, h = descriptor.height;
      if (w < 1 || h < 1 || w > 8192 || h > 8192 || w * h > 12000000) {
        throw const FormatException();
      }
      final scale = math.min(1.0, 640 / math.max(w, h));
      codec = await descriptor.instantiateCodec(
        targetWidth: (w * scale).ceil(),
        targetHeight: (h * scale).ceil(),
      );
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
