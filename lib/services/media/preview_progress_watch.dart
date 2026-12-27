import 'dart:async';

/// One deadline for an actively playing trailer. Player state events alone
/// aren't evidence that the iframe is still advancing.
class PreviewProgressWatch {
  PreviewProgressWatch(this.onStall);

  static const deadline = Duration(seconds: 15);
  final void Function() onStall;
  Timer? _timer;
  Duration? _position;

  void playing() {
    _timer ??= Timer(deadline, _expired);
  }

  void progress(Duration position) {
    if (_timer == null || _position == position) return;
    _position = position;
    _timer!.cancel();
    _timer = Timer(deadline, _expired);
  }

  void _expired() {
    stop();
    onStall();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _position = null;
  }
}
