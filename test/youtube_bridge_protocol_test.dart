import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/youtube_bridge_protocol.dart';

void main() {
  test('accepts only the exact media event schema', () {
    for (final value in [
      {'type':'bridgeReady','generation':-1},
      {'type':'ready','generation':0},
      {'type':'resetDone','generation':2},
      {'type':'stateChanged','generation':2,'state':1},
      {'type':'error','generation':2,'code':153},
      {'type':'error','generation':2,'code':'apiLoad'},
      {'type':'stopped','generation':2,'reason':'hidden'},
    ]) {
      expect(YouTubeBridgeMessage.decode(jsonEncode(value)), isNotNull);
    }
    for (final value in [
      {'type':'readFile','generation':2,'path':'/etc/passwd'},
      {'type':'ready','generation':2,'command':'anything'},
      {'type':'stateChanged','generation':2,'state':'1'},
      {'type':'stateChanged','generation':2,'state':4},
      {'type':'error','generation':2,'code':'arbitrary'},
      {'type':'stopped','generation':2,'reason':'arbitrary'},
      {'type':'bridgeReady','generation':1},
      {'type':'ready','generation':-1},
      {'type':'ready','generation':2.5},
      {'type':'ready','generation':9007199254740992},
      {'type':'visibility','generation':2,'visible':true},
    ]) {
      expect(YouTubeBridgeMessage.decode(jsonEncode(value)), isNull);
    }
    expect(YouTubeBridgeMessage.decode('not JSON'), isNull);
    expect(YouTubeBridgeMessage.decode('[]'), isNull);
    expect(YouTubeBridgeMessage.decode(List.filled(1025, 'x').join()), isNull);
  });
  test('document nonce must match when the native host requires it', () {
    final raw = jsonEncode({'type':'ready','generation':1,'nonce':'session-a'});
    expect(YouTubeBridgeMessage.decode(raw, expectedNonce:'session-a'), isNotNull);
    expect(YouTubeBridgeMessage.decode(raw, expectedNonce:'session-b'), isNull);
    expect(YouTubeBridgeMessage.decode('{"type":"ready","generation":1}',
      expectedNonce:'session-a'), isNull);
  });
  test('outbound commands are fixed and JSON encoded', () {
    final js = YouTubeBridgeCommand.load(1, 'abcdefghijk',
      'https://example.org', 20000).javascript;
    expect(js, 'window.SameeriPreviewBridge.command({"type":"load","generation":1,"videoId":"abcdefghijk","origin":"https://example.org","limitMs":20000});');
    expect(() => YouTubeBridgeCommand.load(1, 'bad',
      'https://example.org', 20000), throwsArgumentError);
    expect(() => YouTubeBridgeCommand.load(1, 'abcdefghijk',
      'file:///etc/passwd', 20000), throwsArgumentError);
    expect(() => YouTubeBridgeCommand.play(-1), throwsArgumentError);
  });
  test('Linux ambiguous frame exception permits only the active embed', () {
    const policy = YouTubePreviewNavigation('https://example.org');
    expect(policy.allowsActiveEmbed('https://www.youtube.com/embed/abcdefghijk?autoplay=0', 'abcdefghijk'), isTrue);
    expect(policy.allowsActiveEmbed('https://www.youtube.com/embed/abcdefghij2', 'abcdefghijk'), isFalse);
    expect(policy.allowsActiveEmbed('https://evil.example/embed/abcdefghijk', 'abcdefghijk'), isFalse);
    expect(policy.allows('https://www.youtube.com/embed/abcdefghijk', mainFrame:true, initial:false), isFalse);
  });
  test('navigation blocks local files, deceptive hosts and external pages', () {
    const policy = YouTubePreviewNavigation('https://example.org');
    expect(policy.allows('https://example.org/', mainFrame:true, initial:true), isTrue);
    expect(policy.allows('https://example.org/', mainFrame:true, initial:false), isFalse);
    expect(policy.allows('https://www.youtube.com/embed/abcdefghijk', mainFrame:false, initial:false), isTrue);
    for (final url in ['file:///etc/passwd','https://www.youtube.com.evil.org/embed/a',
      'https://evil.org/', 'javascript:alert(1)', 'https://user@www.youtube.com/embed/a',
      'https://www.youtube.com/watch?v=abcdefghijk']) {
      expect(policy.allows(url, mainFrame:false, initial:false), isFalse);
    }
  });
}
