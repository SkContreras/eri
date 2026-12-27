import 'package:jiruhub/edition.dart';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:path/path.dart' as p;

import 'release_download.dart';

class WindowsUpdater {
  static bool busy = false;
  static const pausedMessage =
      'Actualizaciones en pausa por compatibilidad con Vanguard.';

  // Never launch an installer before the playback, file and log owners have
  // acknowledged shutdown. A service can start during either await.
  static Future<void> finishInstallation(
    Future<void> Function() launch, {
    required VanguardGuard guard,
    required CancelToken token,
  }) async {
    if (guard.blockNow || token.isCancelled) throw StateError(pausedMessage);
    final binding = WidgetsBinding.instance;
    if (await binding.handleRequestAppExit() != AppExitResponse.exit) {
      throw StateError('Actualización cancelada al cerrar el reproductor.');
    }
    try {
      if (guard.blockNow || token.isCancelled) throw StateError(pausedMessage);
      await launch();
    } finally {
      // Playback and the profile are already closed at this point.
      await binding.exitApplication(AppExitType.required);
    }
  }

  static bool get packaged =>
      Platform.isWindows && (isStoreEdition || Platform.environment['SAMEERI_MSIX'] == '1');

  static bool get supported {
    if (packaged) return false;
    final local = Platform.environment['LOCALAPPDATA'];
    if (!Platform.isWindows || local == null) return false;
    final directory = p.join(local, 'Programs', 'Sameeri');
    return p.equals(
          Platform.resolvedExecutable,
          p.join(directory, 'sameeri.exe'),
        ) &&
        File(p.join(directory, 'unins000.exe')).existsSync();
  }

  static String? installerName(String tag) {
    final version = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag)?.group(1);
    return version == null
        ? null
        : 'sameeri-$version-windows-x64-autosetup.exe';
  }

  static bool hasAssets(Object? assets, String tag) {
    final name = installerName(tag);
    return name != null && hasVerifiedReleaseAsset(assets, name);
  }

  static Future<void> install(
    String tag,
    void Function(int, int) progress,
  ) async {
    final guard = VanguardGuard.shared;
    if (guard.blockNow) throw StateError(pausedMessage);
    final name = installerName(tag);
    if (!supported || busy || name == null) {
      throw StateError('Instalación no compatible o actualización en curso');
    }
    busy = true;
    final token = CancelToken();
    void cancelIfProtected() {
      if (guard.protected && !token.isCancelled) token.cancel(pausedMessage);
    }
    guard.addListener(cancelIfProtected);
    var launched = false;
    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp('sameeri-update-');
      final installer = await downloadReleaseAsset(
        tag: tag,
        name: name,
        directory: directory,
        progress: progress,
        cancelToken: token,
      );
      await finishInstallation(() async {
        await Process.start(installer.path, const ['/NORESTART'],
            mode: ProcessStartMode.detached);
        launched = true;
      }, guard: guard, token: token);
    } catch (_) {
      if (!launched && directory != null) await directory.delete(recursive: true);
      if (token.isCancelled) throw StateError(pausedMessage);
      rethrow;
    } finally {
      guard.removeListener(cancelIfProtected);
      busy = false;
    }
  }
}
