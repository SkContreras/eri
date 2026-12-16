// Render original icons from the same code that draws the desktop header.
// Windows Vista and later support PNG frames inside a multi-size ICO.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/store/artwork.dart';

Future<Uint8List> _png(int size) async {
  final recorder = PictureRecorder();
  paintStoreMark(Canvas(recorder), Offset.zero & Size.square(size.toDouble()));
  final drawing = recorder.endRecording();
  final image = await drawing.toImage(size, size);
  try {
    final bytes = (await image.toByteData(format: ImageByteFormat.png))!;
    expect(bytes.getUint32(0), 0x89504e47);
    expect(bytes.getUint32(16), size);
    expect(bytes.getUint32(20), size);
    return Uint8List.sublistView(bytes);
  } finally {
    image.dispose();
    drawing.dispose();
  }
}

Uint8List _ico(Map<int, Uint8List> frames) {
  final entries = ByteData(6 + frames.length * 16)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, frames.length, Endian.little);
  var offset = entries.lengthInBytes;
  var header = 6;
  for (final frame in frames.entries) {
    final pixels = frame.key == 256 ? 0 : frame.key;
    entries
      ..setUint8(header, pixels)
      ..setUint8(header + 1, pixels)
      ..setUint16(header + 4, 1, Endian.little)
      ..setUint16(header + 6, 32, Endian.little)
      ..setUint32(header + 8, frame.value.length, Endian.little)
      ..setUint32(header + 12, offset, Endian.little);
    offset += frame.value.length;
    header += 16;
  }
  final icon = BytesBuilder()..add(entries.buffer.asUint8List());
  frames.values.forEach(icon.add);
  return icon.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Genera los iconos para Windows, MSIX y la ficha de la tienda',
    () async {
      final dest = Platform.environment['SAMEERI_STORE_ARTWORK'];
      final frames = {
        for (final size in [256, 128, 64, 48, 32, 16]) size: await _png(size),
      };
      final icon = _ico(frames);
      expect(
        ByteData.sublistView(icon).getUint16(4, Endian.little),
        frames.length,
      );
      if (dest == null) return;
      await Directory(dest).create(recursive: true);
      await File('$dest/app_icon.ico').writeAsBytes(icon);
      for (final image in const {
        'StoreLogo': 50,
        'Square44x44Logo': 44,
        'Square150x150Logo': 150,
        'AppTile': 300,
      }.entries) {
        await File(
          '$dest/${image.key}.png',
        ).writeAsBytes(await _png(image.value));
      }
    },
  );
}
