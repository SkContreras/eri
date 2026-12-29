import 'dart:io';

import 'package:flutter/services.dart';

/// flutter_tester omits the app's font assets by default. Retain the CI font
/// when available and also support distributions with only Noto Sans.
Future<void> loadPreviewFonts({
  String family = 'PreviewSans',
  bool preferNoto = false,
}) async {
  final text = FontLoader(family);
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));

  final dejavu = [
    for (final name in ['DejaVuSans', 'DejaVuSans-Bold'])
      File('/usr/share/fonts/truetype/dejavu/$name.ttf'),
  ];
  final noto = <File>[];
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    for (final folder in [
      '/usr/share/fonts/noto',
      '/usr/share/fonts/truetype/noto',
    ]) {
      final file = File('$folder/NotoSans-$weight.ttf');
      if (!file.existsSync()) continue;
      noto.add(file);
      break;
    }
  }
  final files =
      (preferNoto && noto.isNotEmpty) ||
          !dejavu.every((file) => file.existsSync())
      ? noto
      : dejavu;
  for (final file in files) {
    text.addFont(file.readAsBytes().then(ByteData.sublistView));
  }
  await Future.wait([text.load(), icons.load()]);
}
