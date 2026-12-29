import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/desktop_players.dart';
import 'package:jiruhub/utils/external_player.dart';

void main() {
  test('Windows looks up exact player executables, never a shell or DLL', () {
    Iterable<String> paths(String name) => DesktopPlayers.candidates(
      name,
      {
        'ProgramFiles': r'C:\Program Files',
        'LOCALAPPDATA': r'C:\Users\Example\AppData\Local',
        'PATH': r'.;;relative;"D:\Local Apps";\relative',
      },
      windows: true,
      appPaths: (exe) => [
        '"E:\\Portable\\$exe"',
        r'C:\Unrelated\player.cmd',
        r'.\vlc.exe',
        r'C:\Other\libmpv-2.dll',
      ],
    );
    expect(paths('mpv'), [
      r'E:\Portable\mpv.exe',
      r'C:\Program Files\mpv\mpv.exe',
      r'C:\Users\Example\AppData\Local\Programs\mpv\mpv.exe',
      r'D:\Local Apps\mpv.exe',
    ]);
    expect(paths('vlc'), contains(r'C:\Program Files\VideoLAN\VLC\vlc.exe'));
    expect(
      paths('potplayer'),
      contains(r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe'),
    );
    expect(paths('../unrecognized'), isEmpty);
  });

  test('Linux accepts absolute PATH entries without using the registry', () {
    expect(
      DesktopPlayers.candidates(
        'vlc',
        {'PATH': '.::/usr/bin:bin:/opt/vlc'},
        windows: false,
        appPaths: (_) => throw StateError('registry'),
      ),
      ['/usr/bin/vlc', '/opt/vlc/vlc'],
    );
  });

  test(
    'VLC receives per-video HTTP options without private or control headers',
    () {
      const video = 'https://cdn.example:8161/episode.mp4';
      expect(
        vlcArguments(video, {
          'rEFereR': 'https://video.example/embed/3',
          'User-Agent': 'Example Player/1.0',
          'X-Servers': 'internal',
          'X-Primary-Server': 'example',
          'Authorization': 'private',
          'Cookie': 'private',
        }),
        [
          video,
          ':http-referrer=https://video.example/embed/3',
          ':http-user-agent=Example Player/1.0',
        ],
      );
      expect(
        vlcArguments(video, {
          'Referer': 'file:///secret',
          'user-agent': 'fake\r\nHeader: x',
        }),
        [video],
      );
      expect(() => vlcArguments('--not-a-video', {}), throwsFormatException);
    },
  );
}
