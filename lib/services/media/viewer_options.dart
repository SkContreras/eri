import 'package:flutter/painting.dart';

/// Presentation is local to a profile, and never sent to a shared room.
class ViewerOptions {
  const ViewerOptions({
    this.fit = BoxFit.contain,
    this.delay = 3,
    this.dim = 0,
  });

  final BoxFit fit;
  final int delay, dim;
  static const fits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];
  static const delays = [2, 3, 5, 8];

  factory ViewerOptions.read(Object? value) {
    if (value is! Map) return const ViewerOptions();
    final delay = value['delay'], dim = value['dim'];
    return ViewerOptions(
      fit:
          fits.where((fit) => fit.name == value['fit']).firstOrNull ??
          BoxFit.contain,
      delay: delay is int && delays.contains(delay) ? delay : 3,
      dim: dim is int ? dim.clamp(0, 60) : 0,
    );
  }

  ViewerOptions copyWith({BoxFit? fit, int? delay, int? dim}) => ViewerOptions(
    fit: fit ?? this.fit,
    delay: delay ?? this.delay,
    dim: dim ?? this.dim,
  );

  Map<String, Object> toMap() => {'fit': fit.name, 'delay': delay, 'dim': dim};
}
