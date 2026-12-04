/// A source of flags that keeps the last snapshot of a remote source.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../support/clock.dart';
import '../telemetry/logger.dart';
import 'flag_source.dart';

/// Keeps the last snapshot of a remote [source], and reads it again in the background after each period [every].
///
/// A request does not wait for the remote service. It gets the last snapshot, and if the snapshot is older than
/// [every], the read starts a refresh for the next requests. Only the first read waits, because there is no snapshot.
/// The refresh needs no timer, so it also operates on AWS Lambda, where a timer does not run between two requests.
///
/// If a refresh fails, the source keeps the last snapshot, and [logger] writes the warning `flags.refresh_failed`.
/// The next refresh comes after the period [every].
///
/// ```dart
/// final flags = RefreshedFlags(RemoteFlags(client), every: const Duration(seconds: 30), logger: logger);
/// await flags.refresh();
/// final app = App.build(routes: routes, root: root, flags: flags);
/// ```
final class RefreshedFlags implements FlagSource {
  /// Makes the source. [clock] gives the age of the snapshot, and [logger] gets the failed refreshes.
  RefreshedFlags(this.source, {required this.every, this.clock = const Clock.system(), Logger? logger})
    : logger = logger ?? Logger.none();

  /// The remote source.
  final FlagSource source;

  /// The maximum age of the snapshot before the next refresh.
  final Duration every;

  /// The clock that gives the age of the snapshot.
  final Clock clock;

  /// The logger of the failed refreshes.
  final Logger logger;

  _Cache _last = const _NoRead();
  Future<Checked<FlagSnapshot>>? _pending;

  /// The time of the last refresh, with or without a failure, or `null` before the first refresh.
  DateTime? get refreshedAt => switch (_last) {
    _NoRead() => null,
    _FailedRead(:final at) || _Snapshot(:final at) => at,
  };

  @override
  Future<Checked<FlagSnapshot>> read() async {
    if (_last case _Snapshot(:final snapshot, :final at)) {
      if (!clock.now().isBefore(at.add(every))) unawaited(refresh());
      return Pass(snapshot);
    }
    return refresh();
  }

  /// Reads the [source] now, and gives the new snapshot, or the last snapshot if the read fails.
  ///
  /// If a refresh is in progress, gives its result. If the read fails and there is no snapshot, gives a `Fail`.
  /// A root can call it before the first request. This method does not throw.
  Future<Checked<FlagSnapshot>> refresh() => _pending ??= _load().whenComplete(() => _pending = null);

  Future<Checked<FlagSnapshot>> _load() async {
    Checked<FlagSnapshot> read;
    try {
      read = await source.read();
    } on Object catch (error, stackTrace) {
      read = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    final at = clock.now();
    switch (read) {
      case Pass(:final value):
        _last = _Snapshot(value, at: at);
        return read;
      case Fail(:final issues):
        return _keepLast(issues, at: at);
    }
  }

  /// Records a read that failed [at] a time with the [issues], and writes a warning to the log.
  ///
  /// Gives the last snapshot, if there is one. Else gives a `Fail` with the [issues].
  Checked<FlagSnapshot> _keepLast(Issues issues, {required DateTime at}) {
    final last = switch (_last) {
      _Snapshot(:final snapshot) => snapshot,
      _NoRead() || _FailedRead() => null,
    };
    _last = last == null ? _FailedRead(at) : _Snapshot(last, at: at);
    logger.warn(
      'flags.refresh_failed',
      fields: {'source': source.toString(), 'kept': last != null, 'issues': '$issues'},
    );
    return last == null ? Fail(issues) : Pass(last);
  }

  @override
  String toString() => 'RefreshedFlags($source, every: $every)';
}

/// What [RefreshedFlags] knows from its last read of the source.
sealed class _Cache {
  const _Cache();
}

/// The source was not read yet.
final class _NoRead extends _Cache {
  const _NoRead();
}

/// The last read of the source failed [at] a time, and no read passed before it.
final class _FailedRead extends _Cache {
  const _FailedRead(this.at);

  final DateTime at;
}

/// The last [snapshot] that a read gave. [at] is the time of the last read, also of a read that failed.
final class _Snapshot extends _Cache {
  const _Snapshot(this.snapshot, {required this.at});

  final FlagSnapshot snapshot;
  final DateTime at;
}
