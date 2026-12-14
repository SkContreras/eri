import 'dart:async';

/// Short-lived playback correction. The callback only changes the decoder
/// speed, never the selected playback speed or preference. Null restores it.
class PartyTempo {
  PartyTempo(this._set);
  final void Function(double?) _set;
  Timer? _reset;
  double? _base;
  int _direction = 0;
  double? get base => _base;

  void adjust(int driftMs, double speed) {
    final error = driftMs.abs();
    // Ignore clock jitter and leave large jumps to the ordinary seek path.
    if (error <= 40 ||
        error > 450 ||
        _base != null && (_base != speed || _direction != driftMs.sign)) {
      clear();
    }
    if (error < 90 ||
        error > 450 ||
        !speed.isFinite ||
        speed < .25 ||
        speed > 3) {
      return;
    }
    if (_direction == driftMs.sign) return; // Never extend the deadline.
    clear();
    final fraction = error > 200 ? .05 : .04;
    final adjusted = (speed * (1 + fraction * driftMs.sign)).clamp(.25, 3.0);
    final difference = (adjusted - speed).abs();
    if (difference < .001) return;
    _direction = driftMs.sign;
    _base = speed;
    _reset = Timer(
      Duration(milliseconds: (error / difference).round().clamp(250, 6500)),
      clear,
    );
    _set(adjusted);
  }

  void clear() {
    _reset?.cancel();
    _reset = null;
    if (_base == null) return;
    _base = null;
    _direction = 0;
    _set(null);
  }
}
