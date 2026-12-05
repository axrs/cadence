/// Feature flags from a source that the app gives.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';

/// Gives the snapshots of the flags. The app gives the source to `App.build(flags:)`.
///
/// cadence has no integration with a remote service. Implement [read] to read the flags of your service. The engine
/// calls [read] for each request, so a remote source must keep its last snapshot.
abstract interface class FlagSource {
  /// A source of fixed [values], by the name of the flag. Use it for the flags of a configuration file.
  const factory FlagSource.fixed(Map<String, Object?> values) = _FixedSource;

  /// A source of the variables of an environment, for example `Platform.environment` that the root gives.
  ///
  /// The flag `new-checkout` is the variable `FLAG_NEW_CHECKOUT` with the default [prefix]. A letter becomes upper
  /// case, and each other character that is not a letter or a digit becomes `_`.
  factory FlagSource.environment(Map<String, String> environment, {String prefix}) = _EnvironmentSource;

  /// Gives the current snapshot. If the source cannot give one, gives a `Fail`. This method does not throw.
  Future<Checked<FlagSnapshot>> read();
}

/// What the source of the flags knows about one request: the caller, the tenant and the endpoint.
///
/// A source can use it to give another value to some callers, for example to the users of one tenant.
final class FlagContext {
  /// Makes the context.
  const FlagContext({this.subject, this.tenant, this.endpoint, this.requestId, this.attributes = const {}});

  /// The subject of the caller, or `null` if the caller is anonymous.
  final String? subject;

  /// The tenant of the caller, or `null`.
  final String? tenant;

  /// The name of the endpoint, or `null` outside a request.
  final String? endpoint;

  /// The id of the request, or `null` outside a request.
  final RequestId? requestId;

  /// More values that the app gives, for example the country of the caller.
  final Map<String, Object?> attributes;

  @override
  String toString() => 'FlagContext(${subject ?? 'anonymous'}, ${endpoint ?? '-'})';
}

/// The values of the flags at one time. It answers with no I/O, so a request never waits for it.
///
/// Extend it for a source that gives another value for each context. Override [lookup] only.
abstract base class FlagSnapshot {
  /// Makes the snapshot.
  const FlagSnapshot();

  /// A snapshot that knows no flag. Each flag has its fallback.
  static const FlagSnapshot empty = _Values({});

  /// Gives the value of the flag [name] for the [context], or `null` if the snapshot does not know the flag.
  Object? lookup(String name, FlagContext context);

  /// Whether the `bool` [flag] is on for the [context].
  bool isOn(FeatureFlag<bool> flag, {FlagContext context = const FlagContext()}) => variant(flag, context: context);

  /// Gives the value of the [flag] for the [context].
  ///
  /// A text from the source becomes the type of the fallback: `true`, `on` and `1` are on for a `bool`. If the
  /// value has another type, or the snapshot does not know the flag, the value is the fallback.
  T variant<T extends Object>(FeatureFlag<T> flag, {FlagContext context = const FlagContext()}) =>
      read(flag, context) ?? flag.fallback;

  /// Gives the value of the [flag] for the [context], or `null` if the snapshot gives no value of its type.
  T? read<T extends Object>(FeatureFlag<T> flag, FlagContext context) {
    final value = lookup(flag.name, context);
    if (value is T) return value;
    // A JSON source gives `1`, not `1.0`, for a whole number.
    if (flag.fallback is double && value is int) {
      final Object number = value.toDouble();
      return number is T ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    final Object? parsed = switch (flag.fallback) {
      bool() => switch (text.toLowerCase()) {
        'true' || 'on' || '1' || 'yes' => true,
        'false' || 'off' || '0' || 'no' => false,
        _ => null,
      },
      int() => int.tryParse(text),
      double() => double.tryParse(text),
      _ => null,
    };
    return parsed is T ? parsed : null;
  }

  @override
  String toString() => 'FlagSnapshot';
}

/// A snapshot of fixed values, by the name of the flag.
final class _Values extends FlagSnapshot {
  const _Values(this.values);

  final Map<String, Object?> values;

  @override
  Object? lookup(String name, FlagContext context) => values[name];

  @override
  String toString() => 'FlagSnapshot(${values.keys.join(', ')})';
}

final class _FixedSource implements FlagSource {
  const _FixedSource(this.values);

  final Map<String, Object?> values;

  @override
  Future<Checked<FlagSnapshot>> read() async => Pass(_Values(values));

  @override
  String toString() => 'FlagSource.fixed(${values.keys.join(', ')})';
}

final class _EnvironmentSource implements FlagSource {
  _EnvironmentSource(Map<String, String> environment, {String prefix = 'FLAG_'})
    : _snapshot = _EnvironmentSnapshot(environment, prefix);

  final _EnvironmentSnapshot _snapshot;

  @override
  Future<Checked<FlagSnapshot>> read() async => Pass(_snapshot);

  @override
  String toString() => 'FlagSource.environment(${_snapshot.prefix})';
}

final class _EnvironmentSnapshot extends FlagSnapshot {
  const _EnvironmentSnapshot(this.environment, this.prefix);

  final Map<String, String> environment;
  final String prefix;

  @override
  Object? lookup(String name, FlagContext context) =>
      environment['$prefix${name.toUpperCase().replaceAll(_notNameCharacter, '_')}'];

  /// A character that a name of an environment variable does not have. It becomes `_`.
  static final _notNameCharacter = RegExp('[^A-Z0-9]');
}

/// The flags of one request, for the handler: `ctx.flags.isOn(flag)`.
///
/// Each evaluation is a note `flag` in the trace of the request, with the name and the value of the flag.
final class RequestFlags {
  /// Makes the flags of a request from the [snapshot] and the [context]. The engine calls [note] for each
  /// evaluation.
  const RequestFlags(this.snapshot, this.context, {void Function(String key, Object? value)? note}) : _onNote = note;

  /// Flags with no source. Each flag has its fallback. A unit test of a handler can use them.
  static const fallbacks = RequestFlags(.empty, FlagContext());

  /// The snapshot of the flags for the request.
  final FlagSnapshot snapshot;

  /// The context of the evaluation: the caller and the endpoint of the request.
  final FlagContext context;

  final void Function(String key, Object? value)? _onNote;

  /// Whether the `bool` [flag] is on for this request.
  bool isOn(FeatureFlag<bool> flag) => variant(flag);

  /// Gives the value of the [flag] for this request.
  T variant<T extends Object>(FeatureFlag<T> flag) {
    final known = snapshot.read(flag, context);
    final value = known ?? flag.fallback;
    _onNote?.call('flag', {'name': flag.name, 'value': value, 'fallback': known == null});
    return value;
  }

  @override
  String toString() => 'RequestFlags($snapshot)';
}
