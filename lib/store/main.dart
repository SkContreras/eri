import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/store/dialogs.dart';
import 'package:jiruhub/store/home.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';
import 'package:jiruhub/views/widgets/shell/empty_section.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Sameeri',
      'JiruHub',
      'Atardecer',
    ], await rootBundle.loadString('assets/LICENSE.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'Sameeri',
      'libmpv',
      'FFmpeg',
      'media_kit_video',
    ], await rootBundle.loadString('assets/SOURCES.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'libmpv',
      'FFmpeg',
    ], await rootBundle.loadString('assets/GPL-3.0.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'libmpv',
    ], await rootBundle.loadString('assets/LGPL-2.1.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'libmpv',
      'FFmpeg',
    ], await rootBundle.loadString('assets/LGPL-3.0.txt'));
  });
  runApp(const StoreApp());
}

class StoreApp extends StatelessWidget {
  const StoreApp({super.key, this.home, this.locale});
  final Widget? home;
  final Locale? locale;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Sameeri',
    debugShowCheckedModeBanner: false,
    theme: desktopMaterialTheme,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('es'), Locale('en')],
    locale: locale,
    home: home ?? const _Startup(),
  );
}

class _Startup extends StatefulWidget {
  const _Startup();
  @override
  State<_Startup> createState() => _StartupState();
}

/// The Windows plugin encrypts its file using the current user's DPAPI key.
Future<StoreLibrary> openProtectedLibrary({
  String key = 'sameeri.store.library.v1',
}) async {
  const storage = FlutterSecureStorage(wOptions: WindowsOptions());
  return StoreLibrary(
    (value) => value == null
        ? storage.delete(key: key)
        : storage.write(key: key, value: value),
    data: await storage.read(key: key),
  );
}

class _StartupState extends State<_Startup> {
  late final AppLifecycleListener _listener;
  RandomAccessFile? _lock;
  StoreLibrary? _library;
  StoreFiles? _files;
  bool _failed = false, _inUse = false;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onExitRequested: _exit);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _failed = false;
      _inUse = false;
    });
    try {
      MediaKit.ensureInitialized();
      final directory = await getApplicationSupportDirectory();
      final handle = await File(
        p.join(directory.path, 'sameeri-store.lock'),
      ).open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        _lock = handle;
      } on FileSystemException {
        await handle.close();
        _inUse = true;
        rethrow;
      }
      final cache = await getApplicationCacheDirectory();
      _files = StoreFiles(
        Directory(p.join(cache.path, 'sameeri-store', 'films')),
      );
      _library = await openProtectedLibrary();
      if (mounted) setState(() {});
    } catch (_) {
      await _lock?.close();
      _lock = null;
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<AppExitResponse> _exit() async {
    try {
      await _files?.cancel();
      await PlaybackShutdown.shared.shutdown();
      await MediaKit.waitForPendingDisposals();
    } finally {
      await _library?.flushed;
      await _lock?.close();
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Scaffold(
        body: EmptySection(
          icon: Icons.video_library_outlined,
          title: _inUse
              ? context.words(
                  'Sameeri ya está abierto',
                  'Sameeri is already open',
                )
              : context.words(
                  'No se pudo abrir la biblioteca',
                  'Could not open your library',
                ),
          description: _inUse
              ? context.words(
                  'Vuelve a la otra ventana o ciérrala y reintenta.',
                  'Return to the other window or close it and retry.',
                )
              : context.words(
                  'Comprueba el acceso al almacenamiento de tu perfil de Windows.',
                  'Check access to your Windows profile storage.',
                ),
          action: FilledButton(
            onPressed: _load,
            child: Text(context.words('Reintentar', 'Retry')),
          ),
        ),
      );
    }
    if (_library == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return StoreHome(library: _library!, files: _files!);
  }
}
