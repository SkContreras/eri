import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/services/windows_timings.dart';
import 'package:win32/win32.dart' as win;

enum VanguardState { inactive, active, unknown }

enum ServiceState { absent, stopped, running, other, unknown }

typedef VanguardServices = ({ServiceState vgc, ServiceState vgk});

extension VanguardServicesPolicy on VanguardServices {
  VanguardState get policy {
    for (final state in [vgc, vgk]) {
      // Transitions, including pending starts/stops, also enable protection.
      if (state == ServiceState.running || state == ServiceState.other) {
        return VanguardState.active;
      }
    }
    if (vgc == ServiceState.unknown || vgk == ServiceState.unknown) {
      return VanguardState.unknown;
    }
    return VanguardState.inactive;
  }
}

/// Read only the two public service statuses. Never open a game process,
/// change a service, or require elevation. The driver can outlive vgc.
VanguardServices windowsVanguardServices() {
  if (!Platform.isWindows) {
    return (vgc: ServiceState.absent, vgk: ServiceState.absent);
  }
  final manager = win.OpenSCManager(nullptr, nullptr, win.SC_MANAGER_CONNECT);
  if (manager == 0) {
    return (vgc: ServiceState.unknown, vgk: ServiceState.unknown);
  }
  try {
    return using((arena) {
      final status = arena<win.SERVICE_STATUS>();
      // win32 5.x resolves bindings lazily. Resolve GetLastError *before*
      // OpenService so its first lookup cannot overwrite the native error.
      win.GetLastError();
      ServiceState read(String name) {
        final service = win.OpenService(
          manager,
          name.toNativeUtf16(allocator: arena),
          win.SERVICE_QUERY_STATUS,
        );
        if (service == 0) {
          final error = win.GetLastError();
          return error == win.ERROR_SERVICE_DOES_NOT_EXIST
              ? ServiceState.absent
              : ServiceState.unknown;
        }
        try {
          if (win.QueryServiceStatus(service, status) == 0) {
            return ServiceState.unknown;
          }
          return switch (status.ref.dwCurrentState) {
            win.SERVICE_STOPPED => ServiceState.stopped,
            win.SERVICE_RUNNING => ServiceState.running,
            _ => ServiceState.other,
          };
        } finally {
          win.CloseServiceHandle(service);
        }
      }

      return (vgc: read('vgc'), vgk: read('vgk'));
    });
  } finally {
    win.CloseServiceHandle(manager);
  }
}

VanguardState windowsVanguardState() => windowsVanguardServices().policy;

typedef ServiceSample = ({VanguardState state, int elapsedUs});

ServiceSample _measureProbe(VanguardState Function() probe) {
  final clock = Stopwatch()..start();
  VanguardState state;
  try {
    state = probe();
  } catch (_) {
    state = VanguardState.unknown;
  }
  return (state: state, elapsedUs: clock.elapsedMicroseconds);
}

// Top-level callbacks keep widget trees and FFI handles out of the isolate.
ServiceSample _sampleServices() => _measureProbe(windowsVanguardState);
Future<ServiceSample> _pollServices() =>
    Isolate.run(_sampleServices, debugName: 'Sameeri service status');

/// Temporary Windows policy. No profile, cloud or registry settings are edited.
class VanguardGuard extends ChangeNotifier {
  VanguardGuard(this._probe, {this.backgroundPoll, WindowsTimings? timings})
    : _timings = timings ?? WindowsTimings.shared;

  static final shared = VanguardGuard(
    windowsVanguardState,
    backgroundPoll: Platform.isWindows ? _pollServices : null,
  );
  final VanguardState Function() _probe;
  final Future<ServiceSample> Function()? backgroundPoll;
  final WindowsTimings _timings;
  Timer? _timer;
  Timer? _deadline;
  int _readVersion = 0;
  int _revision = 0;
  bool _busy = false;
  VanguardState _state = VanguardState.inactive;
  VanguardState get state => _state;
  bool get protected => _state != VanguardState.inactive;
  int get revision => _revision;
  bool get monitoring => _timer != null;

  /// Only a local, explicit opt-in enables the legacy restrictions. The
  /// presence of the Riot driver says nothing about GPU or decoder health.
  /// With normal playback there is no timer, foreground SCM call or worker.
  void configureForPlayback(Object? preference) {
    if (preference == true) {
      start();
      return;
    }
    stop();
    if (_state == VanguardState.inactive) return;
    _state = VanguardState.inactive;
    ++_revision;
    notifyListeners();
  }

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
    _apply(_read(WindowsOperation.serviceStart));
  }

  void _record(WindowsOperation op, ServiceSample sample) {
    _timings.record(
      op,
      sample.elapsedUs,
      failed: sample.state == VanguardState.unknown,
    );
  }

  VanguardState _read(WindowsOperation operation) {
    // A synchronous admission/resume decision supersedes an older poll.
    ++_readVersion;
    final sample = _measureProbe(_probe);
    _record(operation, sample);
    return sample.state;
  }

  void _apply(VanguardState next) {
    if (_timer == null || _state == next) return;
    _state = next;
    ++_revision;
    reportState();
    notifyListeners();
  }

  void reportState() {
    if (monitoring) _timings.reportState(_state.name);
  }

  Future<void> _tick() async {
    final poll = backgroundPoll;
    if (poll == null) {
      _apply(_read(WindowsOperation.servicePoll));
      return;
    }
    if (_busy) {
      // A foreground check can invalidate an earlier result, but must not
      // leave the guard open if that worker never returns for a new poll.
      if (!protected && _deadline?.isActive != true) {
        _apply(VanguardState.unknown);
      }
      return;
    }
    _busy = true;
    final version = ++_readVersion;
    final clock = Stopwatch()..start();
    var expired = false;
    // Keep the slot occupied until the native call really returns. Never
    // accumulate isolates if the Windows service manager stops responding.
    _deadline = Timer(const Duration(seconds: 1), () {
      if (_timer == null) return;
      expired = true;
      _timings.record(
        WindowsOperation.pollTimeout,
        clock.elapsedMicroseconds,
        failed: true,
      );
      if (version == _readVersion) _apply(VanguardState.unknown);
    });
    ServiceSample? sample;
    try {
      sample = await poll();
    } catch (_) {
      // An isolate failure is an unknown state, never an affirmative stop.
    } finally {
      _busy = false;
      _deadline?.cancel();
      _deadline = null;
    }
    if (_timer == null) return;
    if (sample != null) _record(WindowsOperation.servicePoll, sample);
    _timings.record(
      WindowsOperation.pollRoundTrip,
      clock.elapsedMicroseconds,
      failed: sample == null || expired,
    );
    if (version != _readVersion || expired) return;
    _apply(sample?.state ?? VanguardState.unknown);
  }

  void refresh() {
    if (_timer != null) _apply(_read(WindowsOperation.serviceResume));
  }

  /// Admission is synchronous even when the periodic check is in flight.
  /// Defer notification so a widget construction never invalidates its parent.
  bool get blockNow {
    if (protected) return true;
    if (_timer == null) return false;
    final next = _read(WindowsOperation.serviceAdmission);
    if (next == VanguardState.inactive) return false;
    final version = _readVersion;
    scheduleMicrotask(() {
      if (version == _readVersion) _apply(next);
    });
    return true;
  }

  void stop() {
    ++_readVersion;
    _timer?.cancel();
    _timer = null;
    _deadline?.cancel();
    _deadline = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
