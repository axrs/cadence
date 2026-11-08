/// The versions of an app, and where a request gives its version.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/accept_header.dart';
import '../http/query.dart';
import '../http/raw_request.dart';

/// Where a request gives its API version.
///
/// An app can use more than one source. A source does not rank above a different source.
sealed class VersionSource {
  const VersionSource._();

  /// The first segment of the path, for example `/v2/products`. The default [pattern] is `/v{version}`.
  ///
  /// The engine removes the segment before it matches the routes.
  const factory VersionSource.path({String pattern}) = PathVersion;

  /// The header [name], for example `api-version: 2`.
  const factory VersionSource.header(String name) = HeaderVersion;

  /// The parameter [param] of a media type in `Accept`, for example `Accept: application/json; v=2`.
  const factory VersionSource.mediaTypeParam({String param}) = MediaTypeParamVersion;

  /// A vendor media type in `Accept`, for example `application/vnd.shop.v2+json` for the vendor `shop`.
  const factory VersionSource.vendorMediaType({required String vendor}) = VendorMediaTypeVersion;

  /// The query parameter [name], for example `?api-version=2`.
  const factory VersionSource.query(String name) = QueryVersion;

  /// Reads the text of the version from the [request], or gives `null` if the request does not give it.
  ///
  /// This method does not parse the text.
  String? read(RawRequest request);

  /// The name of the source for a person, for example `header api-version`.
  String get label;

  /// The place in the request of an issue about the version of this source, for example `/header/api-version`.
  IssuePath get at;

  @override
  String toString() => label;
}

/// The version in the first segment of the path.
final class PathVersion extends VersionSource {
  /// Makes the source with the [pattern]. The pattern has one `{version}`.
  const PathVersion({this.pattern = '/v{version}'}) : super._();

  /// The form of the first segment, for example `/v{version}`.
  final String pattern;

  @override
  String get label => 'path $pattern';

  @override
  IssuePath get at => .path;

  @override
  String? read(RawRequest request) => split(request.routePath)?.version;

  /// Splits the [path] into the text of the version and the path that remains.
  ///
  /// For `/v2/products/prd_1`, gives `('2', '/products/prd_1')`. If the first segment does not have the form of the
  /// [pattern], gives `null`. The text of the version must start with a digit. Thus the path `/videos` does not
  /// give a version.
  ({String version, String rest})? split(String path) {
    final at = pattern.indexOf('{version}');
    if (at < 0) return null;
    final before = pattern.substring(0, at);
    final after = pattern.substring(at + '{version}'.length);
    final end = path.indexOf('/', 1);
    final segment = end < 0 ? path : path.substring(0, end);
    if (segment.length <= before.length + after.length) return null;
    if (!segment.startsWith(before) || !segment.endsWith(after)) return null;
    final version = segment.substring(before.length, segment.length - after.length);
    if (version.contains('/') || !_digit.hasMatch(version)) return null;
    return (version: version, rest: end < 0 ? '/' : path.substring(end));
  }

  static final _digit = RegExp('^[0-9]');

  @override
  bool operator ==(Object other) => other is PathVersion && other.pattern == pattern;

  @override
  int get hashCode => Object.hash(PathVersion, pattern);
}

/// The version in a header.
final class HeaderVersion extends VersionSource {
  /// Makes the source of the header [name].
  const HeaderVersion(this.name) : super._();

  /// The name of the header, for example `api-version`.
  final String name;

  @override
  String get label => 'header $name';

  @override
  IssuePath get at => IssuePath.header / name.toLowerCase();

  @override
  String? read(RawRequest request) => request.header(name)?.trim();

  @override
  bool operator ==(Object other) => other is HeaderVersion && other.name.toLowerCase() == name.toLowerCase();

  @override
  int get hashCode => Object.hash(HeaderVersion, name.toLowerCase());
}

/// The version in a parameter of a media type in `Accept`.
final class MediaTypeParamVersion extends VersionSource {
  /// Makes the source of the parameter [param].
  const MediaTypeParamVersion({this.param = 'v'}) : super._();

  /// The name of the parameter, for example `v`.
  final String param;

  @override
  String get label => 'media type parameter $param';

  @override
  IssuePath get at => IssuePath.header / 'accept';

  /// Gives the value of the first media range in `Accept` that has the parameter.
  @override
  String? read(RawRequest request) {
    final name = param.toLowerCase();
    for (final range in AcceptHeader.parse(request.header('accept')).ranges) {
      for (final MapEntry(:key, :value) in range.type.parameters.entries) {
        if (key.toLowerCase() == name) return value;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is MediaTypeParamVersion && other.param == param;

  @override
  int get hashCode => Object.hash(MediaTypeParamVersion, param);
}

/// The version in a vendor media type in `Accept`, for example `application/vnd.shop.v2+json`.
final class VendorMediaTypeVersion extends VersionSource {
  /// Makes the source of the [vendor].
  const VendorMediaTypeVersion({required this.vendor}) : super._();

  /// The name of the vendor, for example `shop`.
  final String vendor;

  @override
  String get label => 'vendor media type vnd.$vendor';

  @override
  IssuePath get at => IssuePath.header / 'accept';

  /// Gives the version of the first media range in `Accept` with the subtype `vnd.<vendor>.v<version>`.
  @override
  String? read(RawRequest request) {
    final prefix = 'vnd.${vendor.toLowerCase()}.v';
    for (final range in AcceptHeader.parse(request.header('accept')).ranges) {
      final subtype = range.type.subtype.toLowerCase();
      if (!subtype.startsWith(prefix)) continue;
      final plus = subtype.indexOf('+', prefix.length);
      final version = plus < 0 ? subtype.substring(prefix.length) : subtype.substring(prefix.length, plus);
      if (version.isNotEmpty) return version;
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is VendorMediaTypeVersion && other.vendor == vendor;

  @override
  int get hashCode => Object.hash(VendorMediaTypeVersion, vendor);
}

/// The version in a query parameter.
final class QueryVersion extends VersionSource {
  /// Makes the source of the query parameter [name].
  const QueryVersion(this.name) : super._();

  /// The name of the query parameter, for example `api-version`.
  final String name;

  @override
  String get label => 'query $name';

  @override
  IssuePath get at => IssuePath.query / name;

  @override
  String? read(RawRequest request) => decodeQuery(request.uri).valueOrNull?[name]?.lastOrNull;

  @override
  bool operator ==(Object other) => other is QueryVersion && other.name == name;

  @override
  int get hashCode => Object.hash(QueryVersion, name);
}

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
        if (source.split(path) case (rest: final rest, version: _)) return rest;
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
