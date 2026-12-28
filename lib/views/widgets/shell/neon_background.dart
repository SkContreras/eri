import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';

class NeonBackground extends StatelessWidget {
  const NeonBackground({super.key, required this.child});

  final Widget child;
  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    final duration = MediaQuery.maybeDisableAnimationsOf(context) == true
        ? Duration.zero
        : const Duration(milliseconds: 320);
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: RepaintBoundary(
            child: Obx(() {
              final p = pc.chrome;
              // Keep the artwork tint, but draw only one full-viewport gradient.
              // The foreground and navigation remain legible over bright covers.
              return AnimatedContainer(
                duration: duration,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(const Color(0xff101525), p.accent, .075)!,
                      Color.lerp(const Color(0xff0c1020), p.background, .42)!,
                      Color.lerp(const Color(0xff0d1020), p.accentAlt, .045)!,
                    ],
                    stops: const [0, .58, 1],
                  ),
                ),
              );
            }),
          ),
        ),
        child,
      ],
    );
  }
}
