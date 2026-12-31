import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';

typedef SubmitInstall = Future<Json> Function(String? owner, Json body);

/// Shared across profiles. No device serial, advertising ID or viewing history.
class FirstInstall {
  static const marker = '.eri-exclude-installs';
  static const internal = bool.fromEnvironment('ERI_INTERNAL_BUILD');
  static FirstInstall? _live;
  static bool get eligible =>
      kReleaseMode &&
      !isTvEdition &&
      !internal &&
      Platform.environment['CI'] != 'true' &&
      Platform.environment['ERI_INTERNAL_BUILD'] != '1';

  static void start() {
    if (!eligible || _live != null) return;
    final community = Community.shared;
    final counter = _live = FirstInstall(
      Directory(JiruHubDirectory.root),
      () => community.accountId,
      (owner, body) => owner == null
          ? apiJson('rest/v1/rpc/eri_first_install', body)
          : community.firstInstall(owner, body),
    );
    community.addListener(counter._identityChanged);
    counter._identityChanged();
  }

  static void stop() {
    final counter = _live;
    if (counter == null) return;
    Community.shared.removeListener(counter._identityChanged);
    _live = null;
  }

  static bool get canOffer =>
      eligible && !excluded(Directory(JiruHubDirectory.root));
  static bool excluded(Directory root) =>
      File.fromUri(root.parent.uri.resolve(marker)).existsSync() ||
      File.fromUri(root.uri.resolve(marker)).existsSync();

  static Future<void> accept() async {
    if (!canOffer) return;
    // The setup wizard may finish before account restoration.
    final root = Directory(JiruHubDirectory.root);
    try {
      await enroll(
        root,
        isStoreEdition ? 'windows-store' : Platform.operatingSystem,
        packageInfo.version,
      );
      final counter = _live;
      if (counter != null) unawaited(counter.sync());
    } catch (_) {
      /* Optional metrics must not hold up setup. */
    }
  }

  static File _event(Directory root) =>
      File.fromUri(root.uri.resolve('.eri-install-v1'));
  static Future<void> enroll(
    Directory root,
    String platform,
    String version,
  ) async {
    if (excluded(root)) return;
    final event = _event(root);
    if (await event.exists()) return;
    final random = Random.secure();
    final token = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final tmp = File('${event.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'install_token': token,
        'os_name': platform,
        'app_version': version,
      }),
      flush: true,
    );
    await tmp.rename(event.path);
  }

  FirstInstall(this.root, this.identity, this.submit);
  final Directory root;
  final String? Function() identity;
  final SubmitInstall submit;
  Future<void> _tail = Future.value();
  bool _initialized = false;
  String? _last;

  void _identityChanged() {
    final current = identity();
    if (_initialized && current == _last) return;
    _initialized = true;
    _last = current;
    unawaited(sync());
  }

  Future<void> sync() {
    final owner = identity();
    return _tail = _tail.then((_) async {
      try {
        if (excluded(root) || identity() != owner) return;
        final event = _event(root);
        if (!await event.exists()) return;
        final data = jsonDecode(await event.readAsString()) as Json;
        final token = data['install_token'];
        if (token is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
          return;
        }
        final ack = File('${event.path}.sent');
        final tag = sha256
            .convert(utf8.encode(jsonEncode([token, owner])))
            .toString();
        if (await ack.exists()) {
          final prior = await ack.readAsString();
          if (prior == tag || (owner == null && prior.isNotEmpty)) return;
        }
        final response = await submit(owner, {
          'install_token': token,
          'os_name': data['os_name'],
          'app_version': data['app_version'],
        });
        if (response['status'] == 'ok') {
          await ack.writeAsString(tag, flush: true);
        }
      } catch (_) {
        /* Reuse the same token at the next launch. */
      }
    });
  }
}
