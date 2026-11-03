/// The versions of an API.
library;

import 'checked.dart';
import 'date.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issues.dart';

/// How an app names its API versions. An app uses one scheme.
enum VersionScheme {
  /// A number: `1`, `2` and so on.
  major,

  /// A date in the form `YYYY-MM-DD`, for example `2026-12-01`.
  dated,
}

/// One version of the whole API: a [MajorVersion] or a [DatedVersion].
///
/// Two versions of the same scheme compare by their number or their date.
sealed class ApiVersion implements Comparable<ApiVersion> {
  const ApiVersion._();

  /// Makes the version [major], for example `ApiVersion.major(2)`.
  const factory ApiVersion.major(int major) = MajorVersion;

  /// Makes the version of the [date], for example `ApiVersion.dated(Date(2026, 12, 1))`.
  const factory ApiVersion.dated(Date date) = DatedVersion;

  /// Parses the text of a version with the [scheme].
  ///
  /// A major version is a positive number with no leading zero, for example `2`. A dated version is a date in the form
  /// `YYYY-MM-DD`. If the text is not a version, gives `Fail` with `InvalidFormat(Format.apiVersion)`.
  static Checked<ApiVersion> parse(String raw, VersionScheme scheme) {
    switch (scheme) {
      case .major:
        if (_major.hasMatch(raw)) {
          if (int.tryParse(raw) case final major?) return Pass(ApiVersion.major(major));
        }
      case .dated:
        if (Date.parse(raw) case Pass(:final value)) return Pass(ApiVersion.dated(value));
    }
    return Fail(Issues.of(Issue(const InvalidFormat(.apiVersion), received: Recorded(raw))));
  }

  static final _major = RegExp(r'^[1-9][0-9]{0,8}$');

  /// The scheme of this version.
  VersionScheme get scheme;

  /// Whether this version is the same as [other] or later. Versions of two schemes are not compared.
  bool operator >=(ApiVersion other) => compareTo(other) >= 0;

  /// Whether this version is earlier than [other].
  bool operator <(ApiVersion other) => compareTo(other) < 0;

  /// Calls the choice of the latest key on or before this version, and gives its result.
  ///
  /// If no key is on or before this version, calls the choice of the earliest key. Thus a version `3` with the keys
  /// `1` and `2` gets the choice of `2`.
  ///
  /// ```dart
  /// Reply.ok(ctx.version.select({
  ///   ApiVersion.major(1): () => OutgoingProductV1.contract.of(toV1(product)),
  ///   ApiVersion.major(2): () => OutgoingProduct.contract.of(toV2(product)),
  /// }));
  /// ```
  ///
  /// Warning: Do not give an empty map. If [choices] is empty, this method throws a `StateError`.
  T select<T>(Map<ApiVersion, T Function()> choices) {
    final keys = choices.keys.toList()..sort();
    final key = keys.lastWhere((key) => !(this < key), orElse: () => keys.first);
    return choices[key]!();
  }

  /// Compares the versions. A version of the scheme `major` comes before a version of the scheme `dated`.
  @override
  int compareTo(ApiVersion other) => switch ((this, other)) {
    (MajorVersion(major: final a), MajorVersion(major: final b)) => a.compareTo(b),
    // The two cases compare values of different types.
    // ignore: no-equal-switch-expression-cases
    (DatedVersion(date: final a), DatedVersion(date: final b)) => a.compareTo(b),
    (MajorVersion(), DatedVersion()) => -1,
    (DatedVersion(), MajorVersion()) => 1,
  };

  /// The text of the version, for example `2` or `2026-12-01`. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// A version that is a number, for example `2`.
final class MajorVersion extends ApiVersion {
  /// Makes the version [major].
  const MajorVersion(this.major) : super._();

  /// The number of the version.
  final int major;

  @override
  VersionScheme get scheme => .major;

  @override
  bool operator ==(Object other) => other is MajorVersion && other.major == major;

  @override
  int get hashCode => major.hashCode;

  /// The number, for example `2`. A header and a path use this text.
  @override
  String toString() => '$major';
}

/// A version that is a date, for example `2026-12-01`.
final class DatedVersion extends ApiVersion {
  /// Makes the version of the [date].
  const DatedVersion(this.date) : super._();

  /// The date of the version.
  final Date date;

  @override
  VersionScheme get scheme => .dated;

  @override
  bool operator ==(Object other) => other is DatedVersion && other.date == date;

  @override
  int get hashCode => date.hashCode;

  /// The date in the form `YYYY-MM-DD`. A header and a path use this text.
  @override
  String toString() => '$date';
}

/// The range of API versions that an endpoint serves.
///
/// ```dart
/// versions: Versions.range(from: ApiVersion.major(1), until: ApiVersion.major(3)), // 1 and 2
/// ```
final class Versions {
  const Versions._(this.from, this.until);

  /// The version [from] and all later versions.
  const Versions.from(ApiVersion this.from) : until = null;

  /// The versions from [from], up to and not including [until].
  const Versions.range({required ApiVersion this.from, required ApiVersion this.until});

  /// All versions. This is the default of an endpoint.
  static const all = Versions._(null, null);

  /// The first version of the range, or `null` if the range has no start.
  final ApiVersion? from;

  /// The first version after the range, or `null` if the range has no end.
  final ApiVersion? until;

  /// Whether the range has the [version].
  bool contains(ApiVersion version) => (from == null || version >= from!) && (until == null || version < until!);

  /// Whether this range and [other] have a version in common.
  bool overlaps(Versions other) {
    final starts = [?from, ?other.from];
    final ends = [?until, ?other.until];
    if (starts.isEmpty || ends.isEmpty) return true;
    final start = starts.reduce((a, b) => a >= b ? a : b);
    final end = ends.reduce((a, b) => a < b ? a : b);
    return start < end;
  }

  @override
  bool operator ==(Object other) => other is Versions && other.from == from && other.until == until;

  @override
  int get hashCode => Object.hash(from, until);

  @override
  String toString() => switch ((from, until)) {
    (null, null) => 'Versions.all',
    (final from?, null) => 'Versions.from($from)',
    (final from, final until) => 'Versions.range(from: ${from ?? 'the first'}, until: ${until ?? 'the last'})',
  };
}
