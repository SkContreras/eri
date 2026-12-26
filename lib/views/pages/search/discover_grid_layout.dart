import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Immersive catalog geometry, measured in logical pixels inside the panel.
/// Normal desktop windows grow the posters rather than adding a tenth or
/// eleventh column. Ultrawide windows gain columns only when necessary.
class DiscoverGridLayout {
  const DiscoverGridLayout._({
    required this.inset,
    required this.contentWidth,
    required this.columns,
    required this.horizontalGap,
    required this.verticalGap,
    required this.cardWidth,
    required this.cardHeight,
  });

  final double inset, contentWidth, horizontalGap, verticalGap;
  final double cardWidth, cardHeight;
  final int columns;

  static const desktopColumns = 9;
  static const posterRatio = 1.54;
  static const cacheExtent = 220.0;
  static const panelPadding = EdgeInsets.fromLTRB(8, 4, 12, 12);

  factory DiscoverGridLayout.resolve(double panelWidth,
      {TextScaler textScaler = TextScaler.noScaling, int? preferredColumns}) {
    final available = panelWidth.isFinite ? math.max(1.0, panelWidth) : 1.0;
    final compact = available < 700;
    final wide = available >= 1200;
    final preferredInset = compact ? 12.0 : wide ? 24.0 : 20.0;
    final inset = math.min(preferredInset, math.max(0.0, (available - 1) / 2));
    final width = available - inset * 2;
    final gap = compact ? 12.0 : wide ? 18.0 : 16.0;
    final rowGap = compact ? 14.0 : 18.0;

    // Preserve legibility when system text scaling is increased. Choose
    // fewer columns before squeezing text into very narrow posters.
    final textScale = (textScaler.scale(14) / 14).clamp(1.0, 2.0).toDouble();
    final minimumWidth = (compact ? 128.0 : 140.0) * textScale;
    final fitting = ((width + gap) / (minimumWidth + gap)).floor();
    // On ultrawide layouts add columns only when nine would be oversized.
    final ceiling = ((width + gap) / (200 + gap)).floor()
        .clamp(desktopColumns, 18).toInt();
    final columns = fitting.clamp(1, const {4,6,8}.contains(preferredColumns) ? preferredColumns! : ceiling).toInt();
    final cardWidth = (width - (columns - 1) * gap) / columns;
    final extraTextHeight = (textScaler.scale(14) - 14).clamp(0.0, 40.0) * 3;
    return DiscoverGridLayout._(
      inset: inset, contentWidth: width, columns: columns,
      horizontalGap: gap, verticalGap: rowGap, cardWidth: cardWidth,
      cardHeight: cardWidth * posterRatio + extraTextHeight,
    );
  }

  SliverGridDelegateWithFixedCrossAxisCount get delegate =>
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns, mainAxisExtent: cardHeight,
        crossAxisSpacing: horizontalGap, mainAxisSpacing: verticalGap,
      );
}
