// ignore_for_file: use_build_context_synchronously
import 'dart:io';
import 'package:jiruhub/edition.dart';
import 'android_updater.dart';

import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/utils/linux_updater.dart';
import 'package:jiruhub/utils/windows_updater.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';

late PackageInfo packageInfo;
late AndroidDeviceInfo androidDeviceInfo;
late WindowsDeviceInfo windowsDeviceInfo;
late LinuxDeviceInfo linuxDeviceInfo;

class ApplicationUtils {
  static Future<PackageInfo> ensureInitialized() async {
    await Future.wait<void>([
      PackageInfo.fromPlatform().then<void>((value) => packageInfo = value),
      _readDeviceInfo(),
    ]);
    return packageInfo;
  }

  static Future<void> _readDeviceInfo() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      androidDeviceInfo = await deviceInfo.androidInfo;
      return;
    }
    if (Platform.isLinux) {
      linuxDeviceInfo = await deviceInfo.linuxInfo;
      return;
    }
    if (Platform.isWindows) {
      windowsDeviceInfo = await deviceInfo.windowsInfo;
    }
  }

  static const _releaseApi =
      'https://api.github.com/repos/SkContreras/eri/releases/latest';

  // Only stable numeric versions are comparable to PackageInfo.version.
  static List<int>? _versionParts(String version) {
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+\d+)?$')
        .firstMatch(version.trim());
    if (match == null) return null;
    return List.generate(3, (i) => int.parse(match.group(i + 1)!));
  }

  static bool isNewerVersion(String remote, String local) {
    final r = _versionParts(remote);
    final l = _versionParts(local);
    if (r == null || l == null) return false;
    for (var i = 0; i < 3; i++) {
      if (r[i] != l[i]) return r[i] > l[i];
    }
    return false;
  }

  static Future<void> checkUpdate(BuildContext context,
      {bool showSnackbar = false}) async {
    if (WindowsUpdater.packaged) return;
    final guard = VanguardGuard.shared;
    final token = CancelToken();
    bool paused({required bool notify}) {
      if (!guard.blockNow && !token.isCancelled) return false;
      if (notify && context.mounted) {
        showPlatformSnackbar(context: context, title: 'Sameeri',
            content: WindowsUpdater.pausedMessage);
      }
      return true;
    }
    if (paused(notify: showSnackbar)) return;
    void cancelCheck() {
      if (guard.protected && !token.isCancelled) token.cancel();
    }
    guard.addListener(cancelCheck);
    try {
      final res = await dio.get<dynamic>(_releaseApi, cancelToken: token);
      if (paused(notify: showSnackbar)) return;
      final data = res.data;
      if (data is! Map || data['tag_name'] is! String) {
        throw const FormatException('Invalid release metadata');
      }
      final tag = data['tag_name'] as String;
      final android = Platform.isAndroid && !isTvEdition;
      final local = android && packageInfo.packageName == 'com.skcontreras.eri.trial'
          ? packageInfo.version.replaceFirst(RegExp(r'-prueba$'), '') : packageInfo.version;
      if (_versionParts(tag) == null || _versionParts(local) == null) {
        throw const FormatException('Unsupported version format');
      }
      if (!context.mounted) return;
      if (!isNewerVersion(tag, local)) {
        if (showSnackbar) {
          showPlatformSnackbar(
            context: context,
            title: 'upgrade.check-update'.i18n,
            content: 'upgrade.no-update'.i18n,
          );
        }
        return;
      }

      if (android) {
        final release = AndroidRelease.select(tag, data['assets'], packageInfo.packageName);
        if (release == null) {
          if (showSnackbar) {
            showPlatformSnackbar(context: context, title: 'Eri',
              content: Localizations.localeOf(context).languageCode == 'es'
                  ? 'No hay una actualización compatible con esta edición de Android.'
                  : 'No compatible update for this Android edition.');
          }
          return;
        }
        await AndroidUpdater.offer(context, release, manual: showSnackbar);
        return;
      }

      final canUpdateLinux =
          LinuxUpdater.supported && LinuxUpdater.hasAssets(data['assets']);
      final canUpdateWindows = WindowsUpdater.supported &&
          WindowsUpdater.hasAssets(data['assets'], tag);
      final automatic = canUpdateLinux || canUpdateWindows;
      final release = Uri(
        scheme: 'https',
        host: 'github.com',
        pathSegments: ['SkContreras', 'eri', 'releases', 'tag', tag],
      );
      final remoteVersion = tag.replaceFirst(RegExp(r'^v'), '');
      await showPlatformDialog(
        context: context,
        title: FlutterI18n.translate(
          context,
          'upgrade.new-version',
          translationParams: {'version': remoteVersion},
        ),
        content: Markdown(
          shrinkWrap: true,
          data: data['body'] is String ? data['body'] as String : '',
          onTapLink: (_, __, ___) {},
        ),
        actions: [
          Builder(builder: (dialogContext) => PlatformTextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('upgrade.not-now'.i18n),
          )),
          Builder(builder: (dialogContext) => PlatformFilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              if (paused(notify: true)) return;
              if (automatic) {
                await _installDesktopUpdate(context, tag);
                return;
              }
              try {
                if (await ExternalBrowserService.open(release)) {
                  return;
                }
              } catch (_) {
                // Report failure using the existing platform messenger.
              }
              if (context.mounted) {
                showPlatformSnackbar(
                  context: context,
                  title: 'upgrade.check-update'.i18n,
                  content: 'upgrade.error'.i18n,
                );
              }
            },
            child: Text(automatic ? 'Actualizar e instalar' : 'upgrade.download'.i18n),
          )),
        ],
      );
    } on DioException catch (e) {
      if (paused(notify: showSnackbar)) return;
      if (!context.mounted || !showSnackbar) return;
      showPlatformSnackbar(
        context: context,
        title: 'upgrade.check-update'.i18n,
        content: e.response?.statusCode == 404
            ? 'No hay una versión publicada de サメeri todavía.'
            : 'upgrade.error'.i18n,
      );
    } catch (_) {
      if (!context.mounted || !showSnackbar) return;
      showPlatformSnackbar(
        context: context,
        title: 'upgrade.check-update'.i18n,
        content: 'upgrade.error'.i18n,
      );
    } finally {
      guard.removeListener(cancelCheck);
    }
  }
  static Future<void> _installDesktopUpdate(BuildContext context, String tag) async {
    if (LinuxUpdater.busy || WindowsUpdater.busy || !context.mounted) return;
    final progress = ValueNotifier<double?>(null);
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = fluent.showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => fluent.ContentDialog(
        title: const Text('Actualizando サメeri'),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (_, value, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              fluent.ProgressBar(value: value == null ? null : value * 100),
              const SizedBox(height: 12),
              Text(value == null ? 'Preparando descarga…' : '${(value * 100).round()}%'),
              const Text('Tu biblioteca y configuración permanecen en el perfil separado.'),
            ],
          ),
        ),
      ),
    );
    try {
      final install = Platform.isWindows ? WindowsUpdater.install : LinuxUpdater.install;
      await install(tag, (received, total) {
        progress.value = total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : null;
      });
    } catch (error) {
      if (navigator.mounted) navigator.pop();
      await dialog;
      if (context.mounted) {
        showPlatformSnackbar(context: context, title: 'Actualización fallida',
          content: error.toString(), severity: fluent.InfoBarSeverity.error);
      }
    } finally {
      progress.dispose();
    }
  }
}
