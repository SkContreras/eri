import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShutdownFixture());
}

class ShutdownFixture extends StatefulWidget {
  const ShutdownFixture({super.key});

  @override
  State<ShutdownFixture> createState() => _ShutdownFixtureState();
}

class _ShutdownFixtureState extends State<ShutdownFixture>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..repeat();
  late final AppLifecycleListener _lifecycle;
  int _frames = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        // Exercise the asynchronous Dart exit response before the native loop
        // returns. The production app also finishes player cleanup here.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return AppExitResponse.exit;
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_frames < 2) {
        throw StateError('The real-engine fixture did not render two frames.');
      }
      // Keep animation running while the quit reply is handled, so a live
      // raster thread is present at the terminal barrier.
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _animation,
    builder: (context, child) {
      _frames++;
      return ColoredBox(
        color: Color.fromARGB(255, (_animation.value * 255).round(), 80, 160),
        child: const SizedBox.expand(),
      );
    },
  );
}
