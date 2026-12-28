import 'dart:math' as math;
import 'dart:typed_data';

typedef FramePixels = ({Uint8List bgr, int width, int height});
typedef FrameAssessment = ({
  bool blocked,
  bool noisy,
  int black,
  int temperature,
  int vibrance,
  int gamma,
  int contrast,
});

/// Estimate on one unfiltered BGR0 frame. No image leaves the process.
/// Sample away from the letterbox and compare block boundaries with the
/// interior of blocks. A strong line or a gradient is not evidence of noise.
FrameAssessment? assessFrame(FramePixels frame) {
  final (:bgr, :width, :height) = frame;
  if (width < 64 ||
      height < 48 ||
      width > 1920 ||
      height > 1080 ||
      bgr.length % height != 0) {
    return null;
  }
  // screenshot-raw may pad each BGR0 row to a SIMD boundary.
  final rowBytes = bgr.length ~/ height;
  if (rowBytes < width * 4 ||
      rowBytes >= width * 4 + 128 ||
      rowBytes % 4 != 0) {
    return null;
  }
  final hist = List<int>.filled(256, 0);
  int yAt(int i) => (bgr[i + 2] * 54 + bgr[i + 1] * 183 + bgr[i] * 19) >> 8;
  int chroma(int i) => bgr[i + 2] - bgr[i];
  int count = 0, neutrals = 0, tint = 0, saturation = 0;
  int edges = 0, interiors = 0, flat = 0, noisy = 0;
  double blockSteps = 0, otherSteps = 0;
  void inspect(int pos, int i, int stride, int y) {
    final a = yAt(i - stride), b = yAt(i + stride);
    final delta = (y - a).abs();
    if (delta <= 18 &&
        (b - y).abs() <= 5 &&
        (a - yAt(i - stride * 2)).abs() <= 5) {
      if (pos % 8 == 0) {
        edges++;
        blockSteps += delta;
      } else {
        interiors++;
        otherSteps += delta;
      }
    }
    if ((a - b).abs() <= 5 && delta <= 16 && (y - b).abs() <= 16) {
      flat++;
      final color = (2 * chroma(i) - chroma(i - stride) - chroma(i + stride))
          .abs();
      if ((2 * y - a - b).abs() >= 10 || color >= 16) noisy++;
    }
  }

  // Odd strides sample all phases of the 8-pixel block grid.
  for (var row = height ~/ 8; row < height - height ~/ 8; row += 5) {
    for (var x = width ~/ 10; x < width - width ~/ 10; x += 3) {
      final i = row * rowBytes + x * 4, y = yAt(i);
      hist[y]++;
      count++;
      final r = bgr[i + 2], g = bgr[i + 1], b = bgr[i];
      final spread = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
      saturation += spread.toInt();
      if (y >= 48 && y <= 214 && spread <= 18) {
        tint += r - b;
        neutrals++;
      }
      inspect(x, i, 4, y);
      inspect(row, i, rowBytes, y);
    }
  }

  int percentile(double q) {
    int sum = 0;
    for (var i = 0; i < hist.length; i++) {
      sum += hist[i];
      if (sum >= count * q) return i;
    }
    return 255;
  }

  final lo = percentile(.02), hi = percentile(.98), mid = percentile(.50);
  // Ignore fades and title cards. Do not white-balance a deliberately
  // saturated scene or stretch a low-key shot to the full signal range.
  if (hi - lo < 36 || hi < 64 || lo > 192) return null;
  final tonal = lo <= 35 && hi >= 195;
  final washed = tonal && lo >= 10 && hi <= 246;
  final block =
      edges > 48 &&
      interiors > 128 &&
      blockSteps / edges > 1.65 * (otherSteps / interiors) + 0.9;
  return (
    blocked: block,
    noisy: flat > 128 && noisy / flat > .16,
    black: washed ? (lo ~/ 8).clamp(1, 3) : 0,
    temperature: tonal && neutrals > count * .22
        ? (-tint / neutrals / 4).round().clamp(-2, 2)
        : 0,
    vibrance: tonal && saturation / count > 5 && saturation / count < 40
        ? 6
        : 0,
    gamma: tonal && mid >= 50 && mid < 100 ? 3 : 0,
    contrast: washed ? 2 : 0,
  );
}
