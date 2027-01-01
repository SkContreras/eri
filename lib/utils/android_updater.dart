import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'jiruhub_storage.dart';

class AndroidRelease {
  const AndroidRelease._(this.url, this.version, this.bytes, this.hash);
  final Uri url;
  final String version;
  final int bytes;
  final String hash;

  static AndroidRelease? select(String tag, Object? assets, String package) {
    if (!RegExp(r'^v?\d+\.\d+\.\d+$').hasMatch(tag) || assets is! List) {
      return null;
    }
    final trial = package == 'com.skcontreras.eri.trial';
    if (!trial && package != 'com.skcontreras.eri') return null;
    final number = tag.replaceFirst(RegExp('^v'), '');
    final name = 'Eri-$number-Android${trial ? "-Prueba" : ""}.apk';
    final matches = assets.whereType<Map<Object?, Object?>>().where((e) => e['name'] == name);
    if (matches.length != 1) return null;
    final asset = matches.single;
    final size = asset['size'];
    final digest = asset['digest'];
    if (size is! int ||
        size <= 0 ||
        size > 512 * 1024 * 1024 ||
        digest is! String ||
        !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
      return null;
    }
    return AndroidRelease._(
      Uri.https('github.com', '/SkContreras/eri/releases/download/$tag/$name'),
      trial ? '$number-prueba' : number,
      size,
      digest.substring(7),
    );
  }

  Future<bool> matches(File file) async =>
      await file.exists() &&
      await file.length() == bytes &&
      (await sha256.bind(file.openRead()).first).toString() == hash;

  static bool allowedRedirect(Uri url) =>
      url.scheme == 'https' &&
      url.port == 443 &&
      url.userInfo.isEmpty &&
      const {
        'github.com',
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
      }.contains(url.host);

  Future<void> download(
    HttpClient client,
    File target,
    ValueChanged<double?> progress,
  ) async {
    if (await matches(target)) return;
    final temp = File('${target.path}.part');
    try {
      var uri = url;
      for (int i = 0; i < 5; i++) {
        if (!allowedRedirect(uri)) throw const FormatException();
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.isRedirect) {
          uri = uri.resolve(
            response.headers.value(HttpHeaders.locationHeader)!,
          );
          await response.drain<void>().timeout(const Duration(seconds: 10));
          continue;
        }
        if (response.statusCode != 200 ||
            (response.contentLength >= 0 && response.contentLength != bytes)) {
          throw const FormatException();
        }
        var received = 0;
        final sink = await temp.open(mode: FileMode.write);
        try {
          await for (final chunk in response.timeout(
            const Duration(seconds: 35),
          )) {
            received += chunk.length;
            if (received > bytes) throw const FormatException();
            await sink.writeFrom(chunk);
            progress(received / bytes);
          }
        } finally {
          await sink.close();
        }
        progress(null);
        if (!await matches(temp)) throw const FormatException();
        await temp.rename(target.path);
        return;
      }
      throw const FormatException();
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}

class AndroidUpdater {
  static const channel = MethodChannel('eri/android_updates');
  static bool busy = false;

  static Future<void> offer(
    BuildContext context,
    AndroidRelease release, {
    required bool manual,
  }) async {
    if (busy) return;
    busy = true;
    final es = Localizations.localeOf(context).languageCode == 'es';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    var cancelled = false;
    try {
      final automatic =
          !manual &&
          JiruHubStorage.getSetting(SettingKey.androidAutoDownload) == true &&
          await channel.invokeMethod<bool>('unmetered') == true;
      if (!context.mounted) return;
      if (!automatic) {
        final mb = (release.bytes / 1048576).toStringAsFixed(1);
        final accept = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text('Eri ${release.version}'),
            content: Text(
              es
                  ? '¿Descargar la actualización ($mb MB)? Android te pedirá confirmar la instalación.'
                  : 'Download this update ($mb MB)? Android will ask you to confirm installation.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(es ? 'Más tarde' : 'Later'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(es ? 'Actualizar' : 'Update'),
              ),
            ],
          ),
        );
        if (accept != true || !context.mounted) return;
      }
      final folder = Directory(
        '${(await getTemporaryDirectory()).path}/eri-update',
      );
      await folder.create(recursive: true);
      final file = File('${folder.path}/update.apk');
      if (!context.mounted) return;
      final progress = ValueNotifier<double?>(0);
      final navigator = Navigator.of(context, rootNavigator: true);
      final route = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text('Eri ${release.version}'),
            content: ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, value, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(value: value),
                  const SizedBox(height: 12),
                  Text(
                    value == null
                        ? (es ? 'Verificando…' : 'Verifying…')
                        : '${(value * 100).floor()}%',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cancelled = true;
                  client.close(force: true);
                  if (ModalRoute.isCurrentOf(dialog) == true) navigator.pop();
                },
                child: Text(es ? 'Cancelar' : 'Cancel'),
              ),
            ],
          ),
        ),
      );
      navigator.push(route);
      try {
        await release.download(client, file, (v) {
          if (!cancelled) progress.value = v;
        });
      } finally {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
        await route.completed;
        progress.dispose();
      }
      if (!cancelled && context.mounted) {
        await channel.invokeMethod<void>('install', release.version);
      }
    } catch (e) {
      if (context.mounted && !cancelled) {
        final denied = e is PlatformException && e.code == 'permission';
        final message = denied
            ? (es
                  ? 'Permite instalar aplicaciones desde Eri y vuelve a comprobar.'
                  : 'Allow installs from Eri and check again.')
            : (es
                  ? 'No se pudo descargar, verificar o instalar la actualización.'
                  : 'Could not download, verify or install the update.');
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      client.close(force: true);
      busy = false;
    }
  }
}
