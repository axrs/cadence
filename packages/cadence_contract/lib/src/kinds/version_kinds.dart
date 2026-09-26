part of '../issue_kind.dart';

/// The base of the kinds for the API version of a request. The default source is header.
sealed class _VersionKind extends IssueKind {
  const _VersionKind();

  @override
  IssueSource get defaultSource => IssueSource.header;
}

/// The request gave no API version, and the app requires one.
final class VersionRequired extends _VersionKind {
  /// Makes the kind with the [sources] that can give the version, for example `header api-version`.
  const VersionRequired(this.sources);

  /// The public description of this kind.
  static const info = IssueInfo<VersionRequired>('cadence.version_required', status: 400);

  /// The places where the request can give the version.
  final List<String> sources;

  @override
  IssueInfo<VersionRequired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'sources': sources};
}

/// The app does not know the [requested] version.
final class UnsupportedVersion extends _VersionKind {
  /// Makes the kind for the [requested] version and the versions that the app [supported].
  const UnsupportedVersion(this.requested, this.supported);

  /// The public description of this kind.
  static const info = IssueInfo<UnsupportedVersion>('cadence.unsupported_version', status: 400);

  /// The version that the request gave.
  final ApiVersion requested;

  /// The versions that the app serves now.
  final List<ApiVersion> supported;

  @override
  IssueInfo<UnsupportedVersion> get descriptor => info;

  @override
  Map<String, Object?> get params => {
    'requested': '$requested',
    'supported': [for (final version in supported) '$version'],
  };
}

/// Two sources of the request gave different versions.
final class VersionConflict extends _VersionKind {
  /// Makes the kind with the text of each source, by the name of the source, for example `header api-version`.
  const VersionConflict(this.values);

  /// The public description of this kind.
  static const info = IssueInfo<VersionConflict>('cadence.version_conflict', status: 400);

  /// The text that each source gave.
  final Map<String, String> values;

  @override
  IssueInfo<VersionConflict> get descriptor => info;

  @override
  Map<String, Object?> get params => {'values': values};
}

/// The [version] is past its [sunset]. The app does not serve it now.
final class VersionRetired extends _VersionKind {
  /// Makes the kind for the [version] and the time of its [sunset].
  const VersionRetired(this.version, this.sunset);

  /// The public description of this kind.
  static const info = IssueInfo<VersionRetired>('cadence.version_retired', status: 410);

  /// The version that the request gave.
  final ApiVersion version;

  /// The time after which the app does not serve the version.
  final DateTime sunset;

  @override
  IssueInfo<VersionRetired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'version': '$version', 'sunset': sunset.toUtc().toIso8601String()};
}
