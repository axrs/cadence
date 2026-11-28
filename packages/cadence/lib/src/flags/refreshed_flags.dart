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

  FlagSnapshot? _last;
  DateTime? _refreshedAt;
  Future<Checked<FlagSnapshot>>? _pending;

  /// The time of the last refresh, with or without a failure, or `null` before the first refresh.
  DateTime? get refreshedAt => _refreshedAt;

  @override
  Future<Checked<FlagSnapshot>> read() async {
    final last = _last;
    if (last == null) return refresh();
    final readAt = _refreshedAt;
    if (readAt == null || !clock.now().isBefore(readAt.add(every))) unawaited(refresh());
    return Pass(last);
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
    _refreshedAt = clock.now();
    switch (read) {
      case Pass(:final value):
        _last = value;
        return read;
      case Fail(:final issues):
        final last = _last;
        logger.warn(
          'flags.refresh_failed',
          fields: {'source': source.toString(), 'kept': last != null, 'issues': '$issues'},
        );
        return last == null ? read : Pass(last);
    }
  }

  @override
  String toString() => 'RefreshedFlags($source, every: $every)';
}
