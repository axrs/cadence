/// The versions of an app, and where a request gives its version.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/accept_header.dart';
import '../http/query.dart';
import '../http/raw_request.dart';
import 'accept_versions.dart';

part 'version_sources.dart';

/// What the engine does when a request gives no version.
sealed class MissingVersion {
  const MissingVersion._();

  /// Use the [version]. This is the recommended choice: a client with no version keeps the same version.
  const factory MissingVersion.use(ApiVersion version) = UseVersion;

  /// Give `400` with `VersionRequired`.
  const factory MissingVersion.required() = RequireVersion;

  /// Use the latest version that is released.
  ///
  /// Warning: Do not use this choice for a public API. A client with no version gets a different version after each
  /// release.
  const factory MissingVersion.latest() = LatestVersion;

  /// Get the version from the function [resolve], for example from a claim of the `principal`.
  ///
  /// If the function gives `null`, the engine gives `400` with `VersionRequired`.
  const factory MissingVersion.resolve(ApiVersion? Function(RawRequest request) resolve) = ResolveVersion;
}

/// Use one version when a request gives no version.
final class UseVersion extends MissingVersion {
  /// Uses the [version].
  const UseVersion(this.version) : super._();

  /// The version to use.
  final ApiVersion version;
}

/// Give `400` with `VersionRequired` when a request gives no version.
final class RequireVersion extends MissingVersion {
  /// Requires a version.
  const RequireVersion() : super._();
}

/// Use the latest released version when a request gives no version.
final class LatestVersion extends MissingVersion {
  /// Uses the latest version.
  const LatestVersion() : super._();
}

/// Get the version from a function when a request gives no version.
final class ResolveVersion extends MissingVersion {
  /// Uses the function [resolve].
  const ResolveVersion(this.resolve) : super._();

  /// Gives the version for the request, or `null`.
  final ApiVersion? Function(RawRequest request) resolve;
}

/// The dates of one version.
final class VersionInfo {
  /// Makes the dates of the [version].
  const VersionInfo(this.version, {required this.released, this.deprecated, this.sunset, this.migrationGuide});

  /// The version.
  final ApiVersion version;

  /// The date of the release.
  final DateTime released;

  /// The date after which the version is deprecated, or `null`. The engine gives it in the `Deprecation` header.
  final DateTime? deprecated;

  /// The date after which the version is retired, or `null`. The engine gives it in the `Sunset` header.
  ///
  /// After this date, a request for the version gets `410` with `VersionRetired`.
  final DateTime? sunset;

  /// The page that tells how to go to a later version, or `null`. The engine gives it in a `Link` header.
  final Uri? migrationGuide;

  /// Whether the version is retired at the time [now].
  bool retiredAt(DateTime now) => switch (sunset) {
    final sunset? => !now.isBefore(sunset),
    null => false,
  };

  @override
  String toString() => 'VersionInfo($version)';
}

/// The versions of an app, the sources of the version, and what to do when a request gives no version.
///
/// Give the policy to `App.build`. The default policy is [VersionPolicy.single].
final class VersionPolicy {
  /// Makes a policy.
  ///
  /// The default [sources] are the path and the header `api-version`. The default [whenMissing] uses the version
  /// `1`. Each response gives the version in the header [echoHeader], if it is not `null`.
  const VersionPolicy({
    required this.scheme,
    required this.versions,
    this.sources = const [VersionSource.path(), VersionSource.header('api-version')],
    this.whenMissing = const MissingVersion.use(ApiVersion.major(1)),
    this.echoHeader = 'api-version',
  });

  /// The policy of an app with one version: the version `1`, no source, and no header in the response.
  ///
  /// You can add versions later. A request with no version continues to get the version `1`.
  const VersionPolicy.single()
    : scheme = VersionScheme.major,
      versions = const [],
      sources = const [],
      whenMissing = const MissingVersion.use(ApiVersion.major(1)),
      echoHeader = null;

  /// How the app names its versions.
  final VersionScheme scheme;

  /// The versions of the app, with their dates. For [VersionPolicy.single], this list is empty.
  final List<VersionInfo> versions;

  /// Where a request gives its version.
  final List<VersionSource> sources;

  /// What to do when a request gives no version.
  final MissingVersion whenMissing;

  /// The name of the header that gives the version in each response, or `null` for no header.
  final String? echoHeader;

  /// Gives the [path] with no version, as the engine routes it. For `/v1/_admin/info`, gives `/_admin/info`.
  ///
  /// If a path source gives a version in the first segment, the result has no first segment. Else the result is
  /// [path]. Use it to decide if a path is an admin path. A check of the raw path does not see `/v1/_admin`.
  String unversionedPath(String path) {
    for (final source in sources) {
      if (source is PathVersion) {
        if (source.split(path)?.rest case final rest?) return rest;
      }
    }
    return path;
  }

  /// The names of the request headers that choose the version, for the header `Vary` of each response.
  ///
  /// A header source gives its name. A media type source gives `Accept`. The path and the query give no name,
  /// because the URI is always in the key of a cache.
  List<String> get varyHeaders => [
    ...{
      for (final source in sources)
        switch (source) {
          HeaderVersion(:final name) => name,
          MediaTypeParamVersion() || VendorMediaTypeVersion() => 'Accept',
          PathVersion() || QueryVersion() => null,
        },
    }.nonNulls,
  ];

  /// Whether the policy has only the version `1` and no source.
  bool get isSingle => versions.isEmpty && sources.isEmpty;

  /// The known versions, from the earliest to the latest. For [VersionPolicy.single], gives the version `1`.
  List<ApiVersion> get known =>
      isSingle ? const [ApiVersion.major(1)] : (versions.map((info) => info.version).toList()..sort());

  /// The dates of the [version], or `null` if the policy does not know it.
  VersionInfo? infoOf(ApiVersion version) {
    for (final info in versions) {
      if (info.version == version) return info;
    }
    return null;
  }
}
