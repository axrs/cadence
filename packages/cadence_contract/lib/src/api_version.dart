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
      case VersionScheme.major:
        if (_major.hasMatch(raw)) {
          if (int.tryParse(raw) case final major?) return Pass(ApiVersion.major(major));
        }
      case VersionScheme.dated:
        if (Date.parse(raw) case Pass(:final value)) return Pass(ApiVersion.dated(value));
    }
    return Fail(Issues.of(Issue(const InvalidFormat(Format.apiVersion), received: Recorded(raw))));
  }

  static final _major = RegExp(r'^[1-9][0-9]{0,8}$');

  /// The scheme of this version.
  VersionScheme get scheme;

  /// Whether this version is the same as [other] or later. Versions of two schemes are not compared.
  bool operator >=(ApiVersion other) => compareTo(other) >= 0;

  /// Whether this version is earlier than [other].
  bool operator <(ApiVersion other) => compareTo(other) < 0;

  /// Compares the versions. A version of the scheme `major` comes before a version of the scheme `dated`.
  @override
  int compareTo(ApiVersion other) => switch ((this, other)) {
    (MajorVersion(major: final a), MajorVersion(major: final b)) => a.compareTo(b),
    (DatedVersion(date: final a), DatedVersion(date: final b)) => a.compareTo(b),
    (MajorVersion(), DatedVersion()) => -1,
    (DatedVersion(), MajorVersion()) => 1,
  };
}

/// A version that is a number, for example `2`.
final class MajorVersion extends ApiVersion {
  /// Makes the version [major].
  const MajorVersion(this.major) : super._();

  /// The number of the version.
  final int major;

  @override
  VersionScheme get scheme => VersionScheme.major;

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
  VersionScheme get scheme => VersionScheme.dated;

  @override
  bool operator ==(Object other) => other is DatedVersion && other.date == date;

  @override
  int get hashCode => date.hashCode;

  /// The date in the form `YYYY-MM-DD`. A header and a path use this text.
  @override
  String toString() => '$date';
}
