import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/preview_readiness.dart';

void main() {
  test('requires loaded media, requested play, playing and both dimensions', () {
    final gate = PreviewReadiness();
    expect(gate.update(playing: true, width: 1280, height: 720), isFalse);
    gate.loaded = true;
    expect(gate.update(playing: true, width: 1280, height: 720), isFalse);
    gate.playRequested = true;
    expect(gate.update(playing: false, width: 1280, height: 720), isFalse);
    expect(gate.update(playing: true, width: 1280, height: null), isFalse);
    expect(gate.update(playing: true, width: 0, height: 720), isFalse);
    expect(gate.confirmed, isFalse);
    expect(gate.update(playing: true, width: 1280, height: 720), isTrue);
    expect(gate.confirmed, isTrue);
    expect(gate.update(playing: false, width: 1280, height: 720), isFalse);
    expect(gate.confirmed, isTrue);
    gate.reset();
    expect(gate.confirmed, isFalse);
    expect(gate.update(playing: true, width: 1280, height: 720), isFalse);
  });
}
