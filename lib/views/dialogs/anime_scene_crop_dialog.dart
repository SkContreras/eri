import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';

/// Crop one normalized frame in memory. No file, clipboard change or request.
Future<Uint8List> cropSceneFrame(Uint8List png, Rect selection) async {
  final codec = await ui.instantiateImageCodec(png);
  ui.Image? source, image;
  ui.Picture? picture;
  try {
    source = (await codec.getNextFrame()).image;
    final rect = selection.intersect(const Rect.fromLTWH(0, 0, 1, 1));
    if (rect.isEmpty) throw const SceneLookupFailure('invalidImage');
    final x = (rect.left * source.width).floor();
    final y = (rect.top * source.height).floor();
    final w = (rect.right * source.width).ceil() - x;
    final h = (rect.bottom * source.height).ceil() - y;
    final recorder = ui.PictureRecorder();
    Canvas(
      recorder,
    ).drawImage(source, Offset(-x.toDouble(), -y.toDouble()), Paint());
    picture = recorder.endRecording();
    image = await picture.toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > sceneUploadLimit) {
      throw const SceneLookupFailure('imageSize');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image?.dispose();
    picture?.dispose();
    source?.dispose();
    codec.dispose();
  }
}

class AnimeSceneCropDialog extends StatefulWidget {
  const AnimeSceneCropDialog({
    super.key,
    required this.png,
    required this.spanish,
  });
  final Uint8List png;
  final bool spanish;
  @override
  State<AnimeSceneCropDialog> createState() => _AnimeSceneCropDialogState();
}

class _AnimeSceneCropDialogState extends State<AnimeSceneCropDialog> {
  Rect? _selection;
  Offset? _start;

  String _t(String es, String en) => widget.spanish ? es : en;
  Offset _relative(Offset point, Size size) => Offset(
    (point.dx / size.width).clamp(0, 1).toDouble(),
    (point.dy / size.height).clamp(0, 1).toDouble(),
  );

  void _begin(Offset position, Size size) {
    _start = _relative(position, size);
    final selected = _selection;
    if (selected == null) return;
    for (final (a, b) in [
      (selected.topLeft, selected.bottomRight),
      (selected.topRight, selected.bottomLeft),
      (selected.bottomLeft, selected.topRight),
      (selected.bottomRight, selected.topLeft),
    ]) {
      if ((a.scale(size.width, size.height) - position).distance < 19) {
        _start = b;
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // All inputs are metadata-free PNG frames produced by normalizeSceneImage.
    final header = ByteData.sublistView(widget.png);
    final w = header.getUint32(16), h = header.getUint32(20);
    final rect = _selection;
    final pixelsWide = rect == null
        ? 0
        : (rect.right * w).ceil() - (rect.left * w).floor();
    final pixelsHigh = rect == null
        ? 0
        : (rect.bottom * h).ceil() - (rect.top * h).floor();
    final valid =
        rect != null &&
        rect.width * w >= math.min(8, w) &&
        rect.height * h >= math.min(8, h);
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 930, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t('Recortar captura', 'Crop frame'),
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                _t(
                  'Arrastra para enmarcar el personaje. Ajusta las esquinas para afinar el recorte.',
                  'Drag around the character. Drag a corner to adjust the crop.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: w / h,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final size = box.biggest;
                        return MouseRegion(
                          cursor: SystemMouseCursors.precise,
                          child: GestureDetector(
                            key: const Key('scene-crop-area'),
                            onPanDown: (d) => _begin(d.localPosition, size),
                            onPanUpdate: (d) {
                              final start = _start;
                              if (start != null) {
                                setState(
                                  () => _selection = Rect.fromPoints(
                                    start,
                                    _relative(d.localPosition, size),
                                  ),
                                );
                              }
                            },
                            child: CustomPaint(
                              foregroundPainter: _CropOverlay(
                                rect,
                                theme.colorScheme.primary,
                              ),
                              child: Image.memory(widget.png, fit: BoxFit.fill),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  if (valid)
                    Text(
                      '$pixelsWide × $pixelsHigh px',
                      style: theme.textTheme.labelMedium,
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(_t('Cancelar', 'Cancel')),
                  ),
                  FilledButton(
                    key: const Key('scene-crop-apply'),
                    onPressed: valid
                        ? () => Navigator.pop(context, rect)
                        : null,
                    child: Text(_t('Aplicar recorte', 'Apply crop')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.selection, this.color);
  final Rect? selection;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = selection;
    if (r == null || r.isEmpty) return;
    final crop = Rect.fromPoints(
      r.topLeft.scale(size.width, size.height),
      r.bottomRight.scale(size.width, size.height),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(crop),
      Paint()..color = Colors.black54,
    );
    canvas.drawRect(
      crop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    for (final p in [
      crop.topLeft,
      crop.bottomRight,
      crop.topRight,
      crop.bottomLeft,
    ]) {
      canvas.drawCircle(p, 6, Paint()..color = Colors.black87);
      canvas.drawCircle(p, 5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_CropOverlay old) =>
      old.selection != selection || old.color != color;
}
