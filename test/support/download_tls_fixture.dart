import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Creates short-lived loopback credentials only for a running test suite.
/// No key or certificate is stored in the repository or system trust store.
/// Call [dispose] from tearDownAll, after closing the fixture's HTTPS servers.
class DownloadTlsFixture {
  DownloadTlsFixture._(this._directory);

  final Directory _directory;
  String get _certificate => p.join(_directory.path, 'server.pem');
  String get _key => p.join(_directory.path, 'server-key.pem');

  static Future<DownloadTlsFixture> create() async {
    final directory = await Directory.systemTemp.createTemp(
      'eri-download-tls-',
    );
    final fixture = DownloadTlsFixture._(directory);
    try {
      final config = File(p.join(directory.path, 'openssl.cnf'));
      // A local config avoids depending on Git/OpenSSL's installed config path
      // on Windows. The generated credential expires after two days.
      await config.writeAsString('''
[req]
distinguished_name = name
prompt = no
x509_extensions = server

[name]
CN = ERI loopback test

[server]
subjectAltName = IP:127.0.0.1
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage = serverAuth
''');
      final arguments = [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-sha256',
        '-nodes',
        '-days',
        '2',
        '-config',
        config.path,
        '-keyout',
        fixture._key,
        '-out',
        fixture._certificate,
      ];
      for (final executable in _opensslExecutables()) {
        if (await _generate(executable, arguments)) return fixture;
      }
      throw StateError(
        'OpenSSL is required to generate temporary HTTPS test credentials. '
        'Make openssl available on PATH or use the OpenSSL included with Git for Windows.',
      );
    } catch (_) {
      await fixture.dispose();
      rethrow;
    }
  }

  static Iterable<String> _opensslExecutables() sync* {
    yield 'openssl';
    if (!Platform.isWindows) return;
    yield 'openssl.exe';
    final roots = <String>{
      for (final variable in [
        'ProgramFiles',
        'ProgramW6432',
        'ProgramFiles(x86)',
      ])
        if (Platform.environment[variable] case final String value) value,
    };
    for (final root in roots) {
      yield p.join(root, 'Git', 'mingw64', 'bin', 'openssl.exe');
      yield p.join(root, 'Git', 'usr', 'bin', 'openssl.exe');
    }
  }

  static Future<bool> _generate(
    String executable,
    List<String> arguments,
  ) async {
    final Process process;
    try {
      process = await Process.start(executable, arguments, runInShell: false);
    } on ProcessException {
      return false;
    }
    // OpenSSL writes credentials only to the specified temporary files.
    // Drain all process output without including it in test or CI logs.
    final output = Future.wait([
      process.stdout.drain<void>(),
      process.stderr.drain<void>(),
    ]).then((_) {});
    try {
      return await process.exitCode.timeout(const Duration(seconds: 30)) == 0;
    } finally {
      process.kill();
      await output.timeout(const Duration(seconds: 5), onTimeout: () {});
    }
  }

  SecurityContext serverContext() => SecurityContext()
    ..useCertificateChain(_certificate)
    ..usePrivateKey(_key);

  SecurityContext clientContext() =>
      SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates(_certificate);

  Future<void> dispose() async {
    if (await _directory.exists()) await _directory.delete(recursive: true);
  }
}
