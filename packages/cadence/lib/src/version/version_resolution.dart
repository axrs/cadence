/// How the engine finds the API version of a request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/accept_header.dart';
import '../http/raw_request.dart';
import 'accept_versions.dart';
import 'version_policy.dart';

/// The API version of a request, and where the engine found it.
final class ResolvedVersion {
  /// Makes the result of the resolution.
  const ResolvedVersion(this.version, {required this.path, this.source, this.requested});

  /// The version that answers the request.
  final ApiVersion version;

  /// The path of the request, with no version segment. The engine matches the routes with this path.
  final String path;

  /// The source that gave the version, or `null` if the request gave no version.
  final VersionSource? source;

  /// The version that the request gave, or `null`. For the scheme `dated`, it can be later than [version].
  final ApiVersion? requested;
}

/// Finds the version of the [request] with the [policy] at the time [now], as `VersionPolicy.resolve` does.
///
/// A media type source reads the [accept] header that the engine parsed before. Thus the engine parses `Accept` one
/// time for each request. The package does not export this function.
Checked<ResolvedVersion> resolveVersionWith(
  VersionPolicy policy,
  AcceptHeader accept,
  RawRequest request, {
  required DateTime now,
}) => policy._resolve(request, now, accept);

/// The resolution of the version of a request with a [VersionPolicy].
extension VersionResolution on VersionPolicy {
  /// Finds the version of the [request] at the time [now].
  ///
  /// The engine does these steps:
  ///
  /// 1. It reads each source. If a text is not a version, it gives `422` with `InvalidFormat` for each source.
  /// 2. If two sources give different versions, it gives `400` with `VersionConflict`.
  /// 3. If no source gives a version, it uses [VersionPolicy.whenMissing].
  /// 4. For the scheme `dated`, it uses the latest known version on or before the date. For the scheme `major`, the
  ///    version must be known. Otherwise it gives `400` with `UnsupportedVersion`.
  /// 5. If the version is retired at [now], it gives `410` with `VersionRetired`.
  ///
  /// The issue of step 4 or 5 has the source and the pointer of the source that gave the version.
  ///
  /// This method does not throw.
  Checked<ResolvedVersion> resolve(RawRequest request, {required DateTime now}) => _resolve(request, now, null);

  /// Finds the version of the [request] at the time [now], as [resolve] does.
  ///
  /// If [accept] is not `null`, a media type source reads it and does not parse the `Accept` header again.
  Checked<ResolvedVersion> _resolve(RawRequest request, DateTime now, AcceptHeader? accept) {
    final path = request.routePath;
    if (isSingle) return Pass(ResolvedVersion(const ApiVersion.major(1), path: path));

    final invalid = <Issue>[];
    final given = <(VersionSource, String, ApiVersion)>[];
    for (final source in sources) {
      final raw = accept == null ? source.read(request) : readVersion(source, accept, request);
      if (raw == null) continue;
      switch (ApiVersion.parse(raw, scheme)) {
        case Pass(:final value):
          given.add((source, raw, value));
        case Fail():
          invalid.add(
            Issue(
              const InvalidFormat(.apiVersion),
              source: source.at.source,
              at: source.at,
              received: Recorded(raw),
            ),
          );
      }
    }
    if (Issues.tryOf(invalid) case final found?) return Fail(found);
    if ({for (final (_, _, version) in given) version}.length > 1) {
      final values = {for (final (source, raw, _) in given) source.label: raw};
      return Fail(Issues.single(VersionConflict(values), source: .header));
    }

    final VersionSource? source;
    final ApiVersion requested;
    if (given.firstOrNull case (final first, _, final version)) {
      source = first;
      requested = version;
    } else {
      source = null;
      switch (_missing(request, now)) {
        case final version?:
          requested = version;
        case null:
          return Fail(Issues.single(VersionRequired([for (final source in sources) source.label])));
      }
    }

    final known = this.known;
    final ApiVersion? version = switch (scheme) {
      .major => known.contains(requested) ? requested : null,
      .dated => known.where((candidate) => !(requested < candidate)).lastOrNull,
    };
    // Put the issue at the source that gave the version. A version of `whenMissing` has no source.
    final at = source?.at ?? .root;
    if (version == null) {
      return Fail(Issues.single(UnsupportedVersion(requested, known), source: at.source, at: at));
    }
    if (infoOf(version) case VersionInfo(:final sunset?) when !now.isBefore(sunset)) {
      return Fail(Issues.single(VersionRetired(version, sunset), source: at.source, at: at));
    }

    // Remove the segment of a path version that matched, also if another source comes first in the list. All the
    // sources agree on the version, because a conflict gave a `Fail` above.
    final rest = [
      for (final (given, _, _) in given)
        if (given is PathVersion) given.split(request.routePath)?.rest,
    ].nonNulls.firstOrNull;
    return Pass(ResolvedVersion(version, path: rest ?? path, source: source, requested: requested));
  }

  /// The version for a request that gives no version, or `null` if the app requires a version.
  ApiVersion? _missing(RawRequest request, DateTime now) => switch (whenMissing) {
    UseVersion(:final version) => version,
    RequireVersion() => null,
    LatestVersion() => [
      for (final info in versions)
        if (!now.isBefore(info.released)) info.version,
    ].fold<ApiVersion?>(null, (latest, version) => latest == null || latest < version ? version : latest),
    ResolveVersion(:final resolve) => resolve(request),
  };

  /// Checks the policy, and gives a reason for each problem. `App.build` calls this method.
  ///
  /// These are the checks:
  ///
  /// - The policy has at least one version, and each version is in the [VersionPolicy.scheme].
  /// - No two entries have the same version.
  /// - The version of `MissingVersion.use` is a known version.
  /// - No two sources are the same.
  /// - A path source has one `{version}` at the end of its first segment.
  List<String> problems() {
    if (isSingle) return const [];
    final found = <String>[];
    if (versions.isEmpty) found.add('the policy has no version.');
    final seen = <ApiVersion>{};
    for (final info in versions) {
      if (info.version.scheme != scheme) found.add('the version ${info.version} is not in the scheme ${scheme.name}.');
      if (!seen.add(info.version)) found.add('the version ${info.version} occurs more than one time.');
    }
    if (whenMissing case UseVersion(:final version) when !seen.contains(version)) {
      found.add('whenMissing uses the version $version, which is not in the versions.');
    }
    if (sources.toSet().length != sources.length) found.add('a source occurs more than one time.');
    for (final source in sources) {
      if (source case PathVersion(:final pattern) when !_pathPattern.hasMatch(pattern)) {
        found.add('the path pattern $pattern must be one segment with one {version}, for example /v{version}.');
      }
    }
    return found;
  }

  static final _pathPattern = RegExp(r'^/[^/{}]*\{version\}[^/{}]*$');
}
