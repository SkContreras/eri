import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Decorative playback motion driven by play/pause, independent of the source
/// format and of the frequency of position updates.
class MusicWaveform extends StatefulWidget {
  const MusicWaveform({super.key, required this.playing, required this.accent});

  final bool playing;
  final Color accent;

  @override
  State<MusicWaveform> createState() => _MusicWaveformState();
}

class _MusicWaveformState extends State<MusicWaveform>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  );

  void _syncMotion() {
    if (widget.playing &&
        TickerMode.of(context) &&
        !MediaQuery.disableAnimationsOf(context)) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(MusicWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: const Size(double.infinity, 32),
        painter: _WavePainter(_motion, widget.accent, widget.playing),
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.motion, this.accent, this.playing) : super(repaint: motion);

  final Animation<double> motion;
  final Color accent;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = motion.value * math.pi * 2;
    final bars = (size.width / 6).floor().clamp(8, 115);
    final spacing = size.width / bars;
    final baseline = size.height * .78;
    final paint = Paint()
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (var bar = 0; bar < bars; bar++) {
      final x = (bar + .5) / bars;
      final envelope = math.sin(x * math.pi);
      final clusters =
          .35 + .65 * math.pow(math.sin(x * math.pi * 4.1 - phase).abs(), 7);
      final amplitude =
          .25 + .75 * math.sin(bar * 2.17 + phase * 2 + math.sin(x * 15)).abs();
      final height = playing
          ? 1.2 + (size.height * .67 * envelope * clusters * amplitude)
          : 1.2 + 2 * envelope * amplitude;
      paint.color = accent.withValues(
        alpha: (.16 + (playing ? .76 : .29) * envelope),
      );
      final center = (bar + .5) * spacing;
      canvas.drawLine(
        Offset(center, baseline - height),
        Offset(center, baseline),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) =>
      accent != oldDelegate.accent || playing != oldDelegate.playing;
}
