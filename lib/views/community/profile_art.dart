import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';

const profileSourceLimit = 12 * 1024 * 1024;
const profileCoverSize = Size(864, 288);
const profileCoverLimit = 960000;

/// Decode one frame without exposing the original metadata. The caller owns
/// the returned frame and must dispose it after rendering.
Future<ui.Image> decodeProfilePicture(Uint8List bytes, Size target) async {
  if (bytes.length > profileSourceLimit) throw const FormatException('size');
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width * descriptor.height > 40000000) {
        throw const FormatException('pixels');
      }
      final sx = target.width / descriptor.width;
      final sy = target.height / descriptor.height;
      final scale = (sx > sy ? sx : sy).clamp(0.0, 1.0);
      if (descriptor.width * scale > 4096 || descriptor.height * scale > 4096) {
        throw const FormatException('aspect');
      }
      final codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * scale).ceil(),
        targetHeight: (descriptor.height * scale).ceil(),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<Uint8List> renderProfilePicture(
  Size size,
  int maximum,
  void Function(Canvas, Size) paint,
) async {
  final recorder = ui.PictureRecorder();
  try {
    paint(Canvas(recorder), size);
  } catch (_) {
    if (recorder.isRecording) recorder.endRecording().dispose();
    rethrow;
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      size.width.toInt(),
      size.height.toInt(),
    );
    try {
      final result = await image.toByteData(format: ui.ImageByteFormat.png);
      if (result == null || result.lengthInBytes > maximum) {
        throw const FormatException('output');
      }
      return Uint8List.sublistView(result);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

/// Normalize to one bounded, cropped PNG. Never pass a local path to the
/// profile service.
Future<Uint8List> normalizeProfilePicture(
  Uint8List bytes, {
  required bool avatar,
  bool meme = false,
}) async {
  final size = meme
      ? const Size.square(480)
      : avatar
      ? const Size.square(240)
      : profileCoverSize;
  final original = await decodeProfilePicture(bytes, size);
  try {
    return await renderProfilePicture(
      size,
      meme
          ? 720000
          : avatar
          ? 270000
          : profileCoverLimit,
      (canvas, size) => paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: original,
        fit: meme ? BoxFit.contain : BoxFit.cover,
        filterQuality: FilterQuality.high,
      ),
    );
  } finally {
    original.dispose();
  }
}

Future<Uint8List?> pickProfilePicture(bool avatar, {bool meme = false}) async {
  final source = await pickProfileSource();
  if (source == null) return null;
  return normalizeProfilePicture(source, avatar: avatar, meme: meme);
}

Future<Uint8List?> pickProfileSource() async {
  // Use the GTK chooser included in the Linux runner. On minimal desktops
  // file_picker alone would require an additional executable such as zenity.
  String? path;
  if (Platform.isLinux) {
    const channel = MethodChannel('sameeri/anime_scene_clipboard');
    path = await channel.invokeMethod<String>('pickImage');
  } else {
    final selected = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      withData: false,
    );
    if (selected == null) return null;
    final item = selected.files.single;
    if (item.size > profileSourceLimit) throw const FormatException('size');
    if (item.bytes != null) return item.bytes;
    path = item.path;
  }
  if (path == null) return null;
  final file = File(path);
  if (await FileSystemEntity.type(path) != FileSystemEntityType.file ||
      await file.length() > profileSourceLimit) {
    throw const FormatException('size');
  }
  final handle = await file.open();
  try {
    final bytes = await handle.read(profileSourceLimit + 1);
    if (bytes.length > profileSourceLimit) throw const FormatException('size');
    return bytes;
  } finally {
    await handle.close();
  }
}

class ProfileArt extends StatelessWidget {
  const ProfileArt(
    this.card, {
    super.key,
    this.size = 42,
    this.cover = false,
    this.preview,
  });
  final Json card;
  final double size;
  final bool cover;
  final Uint8List? preview;
  @override
  Widget build(BuildContext context) {
    final slot = cover ? 'cover' : 'avatar';
    final fallback = cover ? 'c0' : 'a2';
    final value = card[slot];
    final image = value is String ? value : fallback;
    final local = preview ?? (value is Uint8List ? value : null);
    final code = card['code'] as String?;
    Widget preset(String value) => Image.asset(
      'assets/community/$value.webp',
      fit: BoxFit.cover,
      excludeFromSemantics: true,
    );
    Widget pixels(Uint8List bytes) => Image.memory(
      bytes,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, error, stack) => preset(fallback),
    );
    final child = local != null
        ? pixels(local)
        : RegExp(cover ? r'^c[0-2]$' : r'^a[0-5]$').hasMatch(image)
        ? preset(image)
        : code == null || !RegExp(r'^[a-f0-9]{32}$').hasMatch(image)
        ? preset(fallback)
        : FutureBuilder<Uint8List>(
            key: ValueKey('$code-$image'),
            future: Community.shared.photo(code, slot, image),
            builder: (_, snapshot) => snapshot.hasData
                ? pixels(snapshot.requireData)
                : preset(fallback),
          );
    return SizedBox(
      width: cover ? double.infinity : size,
      height: size,
      child: cover ? child : ClipOval(child: child),
    );
  }
}

class ProfileHeader extends StatelessWidget {
  const ProfileHeader(this.card, {super.key, this.avatar, this.cover});
  final Json card;
  final Uint8List? avatar, cover;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 206,
    child: Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: ProfileArt(card, size: 164, cover: true, preview: cover),
        ),
        Positioned(
          bottom: 0,
          left: 18,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Theme.of(context).colorScheme.surface,
            ),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: ProfileArt(card, size: 100, preview: avatar),
            ),
          ),
        ),
      ],
    ),
  );
}
