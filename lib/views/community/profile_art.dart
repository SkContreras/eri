import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';

/// Normalize to one bounded, cropped PNG. Strip metadata, discard all other
/// frames, and never pass a local path to the profile service.
Future<Uint8List> normalizeProfilePicture(
  Uint8List bytes, {
  required bool avatar,
}) async {
  if (bytes.length > 12 * 1024 * 1024) throw const FormatException();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width * descriptor.height > 40000000)
        throw const FormatException();
      final w = avatar ? 240 : 864, h = avatar ? 240 : 288;
      final scale =
          (w / descriptor.width > h / descriptor.height
                  ? w / descriptor.width
                  : h / descriptor.height)
              .clamp(0.0, 1.0);
      if (descriptor.width * scale > 4096 || descriptor.height * scale > 4096)
        throw const FormatException();
      final codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * scale).ceil(),
        targetHeight: (descriptor.height * scale).ceil(),
      );
      try {
        final original = (await codec.getNextFrame()).image;
        try {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          paintImage(
            canvas: canvas,
            rect: Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            image: original,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
          );
          final picture = recorder.endRecording();
          try {
            final image = await picture.toImage(w, h);
            try {
              final result = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (result == null ||
                  result.lengthInBytes > (avatar ? 270000 : 960000))
                throw const FormatException();
              return result.buffer.asUint8List(
                result.offsetInBytes,
                result.lengthInBytes,
              );
            } finally {
              image.dispose();
            }
          } finally {
            picture.dispose();
          }
        } finally {
          original.dispose();
        }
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

Future<Uint8List?> pickProfilePicture(bool avatar) async {
  final selected = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    withData: false,
  );
  if (selected == null) return null;
  final item = selected.files.single;
  if (item.size > 12 * 1024 * 1024) throw const FormatException();
  final bytes = item.bytes ?? await File(item.path!).readAsBytes();
  return normalizeProfilePicture(bytes, avatar: avatar);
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
    final image = card[slot] as String? ?? fallback;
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
    final child = preview != null
        ? pixels(preview!)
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
