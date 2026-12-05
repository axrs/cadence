part of 'version_policy.dart';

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
  String? read(RawRequest request) => paramVersionIn(param, AcceptHeader.parse(request.header('accept')));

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
  String? read(RawRequest request) => vendorVersionIn(vendor, AcceptHeader.parse(request.header('accept')));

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
