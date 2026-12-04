/// A source of feature flags that a test changes.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A source of feature flags for a test. Give it to `MkApp(flags:)`, and change a flag between two requests.
///
/// ```dart
/// final flags = MkFlags({newCheckout.name: true});
/// final app = MkApp(routes: routes, dependencies: deps, flags: flags);
/// flags.set(newCheckout, false);
/// ```
///
/// If [failing] is `true`, [read] gives a `Fail`, as a remote source that is not available.
final class MkFlags implements FlagSource {
  /// Makes the source with the [values], by the name of the flag.
  MkFlags({Map<String, Object?> values = const {}}) : _values = {...values};

  final Map<String, Object?> _values;

  /// Whether [read] gives a `Fail`.
  bool get failing => _failing;
  bool _failing = false;

  /// The number of calls of [read].
  int get reads => _reads;
  int _reads = 0;

  /// Makes each next [read] give a `Fail`, as a remote source that is not available.
  void fail() => _failing = true;

  /// Makes each next [read] give the values again.
  void recover() => _failing = false;

  /// Gives the [flag] the [value] for the next requests.
  void set<T extends Object>(FeatureFlag<T> flag, T value) => _values[flag.name] = value;

  /// Removes the [flag], so that it has its fallback.
  void clear(FeatureFlag<Object> flag) => _values.remove(flag.name);

  @override
  Future<Checked<FlagSnapshot>> read() async {
    _reads++;
    if (_failing) {
      return Fail(Issues.single(const Unavailable(), hint: const Because('MkFlags.failing is true.')));
    }
    return FlagSource.fixed({..._values}).read();
  }

  @override
  String toString() => 'MkFlags(${_values.keys.join(', ')})';
}
