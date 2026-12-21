import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'account.dart';
import 'devices.dart';
import 'tv_link_channel.dart';
import 'vault.dart';

enum LinkPhase {
  connecting,
  code,
  searching,
  confirm,
  ready,
  authorizing,
  redeeming,
  linked,
  failed,
}

typedef ChannelFactory = LinkChannel Function(String, bool);

/// One attempt, with independent confirmation on both screens. The TV binds
/// the first request to a newly generated PKCE verifier. No desktop session
/// (including its refresh token) is ever used to sign the TV in.
class TvLink extends ChangeNotifier {
  TvLink.tv(
    this._login,
    VoidCallback onLinked, {
    ChannelFactory channel = TvLinkChannel.new,
  }) : _onLinked = onLinked,
       _currentAccount = null,
       _makeChannel = channel,
       _code = generate(),
       _verifier = ManagedVault.random();

  TvLink.pc(
    String input,
    String provider,
    String? Function() currentAccount, {
    AccountLogin? browser,
    ChannelFactory channel = TvLinkChannel.new,
  }) : _login = browser ?? AccountLogin('eri-pc-tv-approval'),
       _onLinked = null,
       _currentAccount = currentAccount,
       _makeChannel = channel,
       _code = normalize(input),
       _verifier = null {
    _provider = provider;
    _id = ManagedVault.random();
    final uid = currentAccount();
    _owner = uid == null ? '' : _identity(uid);
  }

  static const _alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  static const duration = Duration(minutes: 5);
  static String generate() {
    final rng = Random.secure();
    return List.generate(
      12,
      (_) => _alphabet[rng.nextInt(_alphabet.length)],
    ).join();
  }

  static String normalize(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  static bool valid(String input) {
    final value = normalize(input);
    return value.length == 12 && value.split('').every(_alphabet.contains);
  }

  final AccountLogin _login;
  final VoidCallback? _onLinked;
  final String? Function()? _currentAccount;
  final ChannelFactory _makeChannel;
  final String _code;
  final String? _verifier;
  final _clock = Stopwatch();
  final _receipt = Completer<String>();
  LinkChannel? _channel;
  Timer? _expiry, _search;
  bool _ended = false;
  String? _id, _provider, _owner, _challenge;
  LinkPhase _phase = LinkPhase.connecting;
  String? problem;

  bool get _tv => _verifier != null;
  LinkPhase get phase => _phase;
  String get provider => _provider == 'discord' ? 'Discord' : 'Google';
  String get code =>
      [for (var i = 0; i < 12; i += 4) _code.substring(i, i + 4)].join('-');
  bool get _expired => _clock.elapsed >= duration;
  int get secondsLeft => max(0, duration.inSeconds - _clock.elapsed.inSeconds);
  String _identity(String uid) =>
      sha256.convert(utf8.encode('eri/tv/owner/$_id/$uid')).toString();
  bool get _sameUser {
    final uid = _currentAccount!();
    return (uid == null ? '' : _identity(uid)) == _owner;
  }

  String get comparison {
    final hash = sha256.convert(
      utf8.encode('eri/tv/check/$_id/$_challenge/$_provider/$_owner'),
    );
    final n = int.parse(hash.toString().substring(0, 8), radix: 16) % 1000000;
    final digits = n.toString().padLeft(6, '0');
    return '${digits.substring(0, 3)} ${digits.substring(3)}';
  }

  void _set(LinkPhase next) {
    if (_ended) return;
    _phase = next;
    notifyListeners();
  }

  Future<void> start() async {
    if (_ended || _clock.isRunning) return;
    _clock.start();
    _expiry = Timer(duration, () => _fail('expired'));
    try {
      if (!valid(_code)) throw const SyncFailure('invalid');
      if (_tv) {
        if (await _login.hasSession()) throw const SyncFailure('busy');
      } else if (!AccountLogin.providers.contains(_provider)) {
        throw const SyncFailure('provider');
      }
      if (_ended) return;
      final channel = _channel = _makeChannel(_code, _tv);
      await channel.open(_receive, () => _fail('offline', tellPeer: false));
      if (_ended) return;
      if (_tv) {
        _set(LinkPhase.code);
      } else {
        _set(LinkPhase.searching);
        _hello();
        _search = Timer.periodic(const Duration(seconds: 2), (timer) {
          if (timer.tick >= 6) {
            _fail('not_found', tellPeer: false);
          } else {
            _hello();
          }
        });
      }
    } catch (e) {
      _fail(_reason(e));
    }
  }

  void _hello() =>
      _send({'t': 'hello', 'provider': _provider, 'owner': _owner});
  void _send(Json body) {
    if (_ended) return;
    _channel!.send({'id': _id, ...body}).catchError((Object _) {
      _fail('offline', tellPeer: false);
    });
  }

  void _receive(Json frame) {
    if (_ended) return;
    if (_expired) return _fail('expired');
    final t = frame['t'], id = frame['id'];
    if (id is! String || !RegExp(r'^[\w-]{43}$').hasMatch(id)) return;
    if (_tv && phase == LinkPhase.code && t == 'hello') {
      final p = frame['provider'], owner = frame['owner'];
      if (!AccountLogin.providers.contains(p) ||
          owner is! String ||
          (owner.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(owner))) {
        return;
      }
      _id = id;
      _provider = p as String;
      _owner = owner;
      _challenge = AccountLogin.challengeOf(_verifier!);
      _set(LinkPhase.confirm);
    }
    if (id != _id) return;
    if (t == 'error') {
      final reason = frame['reason'];
      _fail(reason is String ? reason : 'cancelled', tellPeer: false);
    } else if (_tv) {
      if (t == 'hello' && phase == LinkPhase.confirm) {
        _send({'t': 'offer', 'challenge': _challenge});
      } else if (t == 'grant' &&
          phase == LinkPhase.authorizing &&
          frame['code'] is String) {
        unawaited(_redeem(frame['code'] as String));
      }
    } else if ((t == 'offer' || t == 'allow') &&
        (phase == LinkPhase.searching || phase == LinkPhase.confirm)) {
      final challenge = frame['challenge'];
      if (challenge is! String ||
          !RegExp(r'^[\w-]{43}$').hasMatch(challenge) ||
          (_challenge != null && _challenge != challenge)) {
        return;
      }
      _search?.cancel();
      _challenge = challenge;
      _set(t == 'allow' ? LinkPhase.ready : LinkPhase.confirm);
    } else if (t == 'linked' &&
        phase == LinkPhase.redeeming &&
        !_receipt.isCompleted) {
      _receipt.complete('ok');
      _finish();
    }
  }

  void allow() {
    if (_ended || !_tv || phase != LinkPhase.confirm) return;
    if (_expired) return _fail('expired');
    _set(LinkPhase.authorizing);
    _send({'t': 'allow', 'challenge': _challenge});
  }

  Future<void> authorize() async {
    if (_ended || _tv || phase != LinkPhase.ready) return;
    if (_expired) return _fail('expired');
    if (!_sameUser) return _fail('different_account');
    _set(LinkPhase.authorizing);
    try {
      await _login.authorizeTv(_provider!, _challenge!, (code) async {
        if (_ended || _expired) throw const SyncFailure('expired');
        if (!_sameUser) throw const SyncFailure('different_account');
        _set(LinkPhase.redeeming);
        _send({'t': 'grant', 'code': code});
        final result = await _receipt.future.timeout(
          const Duration(seconds: 32),
          onTimeout: () => 'unconfirmed',
        );
        if (result != 'ok') throw SyncFailure(result);
      });
    } catch (e) {
      _fail(_reason(e));
    }
  }

  Future<void> _redeem(String code) async {
    _set(LinkPhase.redeeming);
    try {
      await _login.redeemTv(
        _provider!,
        code,
        _verifier!,
        accepts: (uid) =>
            !_ended &&
            !_expired &&
            (_owner!.isEmpty || _identity(uid) == _owner),
      );
      if (_ended) return;
      _onLinked!();
      _finish({'t': 'linked'});
    } catch (e) {
      _fail(_reason(e));
    }
  }

  static String _reason(Object error) =>
      error is SyncFailure ? error.reason : 'offline';

  void cancel() => _fail('cancelled');

  void _fail(String reason, {bool tellPeer = true}) {
    if (_ended) return;
    problem = reason;
    _login.cancel();
    if (!_receipt.isCompleted) _receipt.complete(reason);
    _finish(tellPeer && _id != null ? {'t': 'error', 'reason': reason} : null);
  }

  void _finish([Json? finalMessage]) {
    _ended = true;
    _expiry?.cancel();
    _search?.cancel();
    _clock.stop();
    final channel = _channel;
    if (channel != null) {
      if (finalMessage != null) {
        channel
            .send({'id': _id, ...finalMessage})
            .whenComplete(channel.close)
            .ignore();
      } else {
        channel.close();
      }
    }
    _phase = problem == null ? LinkPhase.linked : LinkPhase.failed;
    notifyListeners();
  }

  @override
  void dispose() {
    if (!_ended) cancel();
    super.dispose();
  }
}
