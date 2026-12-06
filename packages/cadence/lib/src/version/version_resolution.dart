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
///
/// Gives a `Fail` in the same cases as `VersionPolicy.resolve`.
Checked<ResolvedVersion> resolveVersionWith(
  VersionPolicy policy,
  AcceptHeader accept,
  RawRequest request, {
  required DateTime now,
}) => policy._resolve(request, now, accept);

/// A version that a source of the request gave: the source, the text and the parsed version.
typedef _Given = (VersionSource, String, ApiVersion);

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
  ///
  /// If a step gives a status, the result is a `Fail` with the issue of that step.
  Checked<ResolvedVersion> resolve(RawRequest request, {required DateTime now}) => _resolve(request, now, null);

  /// Finds the version of the [request] at the time [now], as [resolve] does.
  ///
  /// If [accept] is not `null`, a media type source reads it and does not parse the `Accept` header again.
  Checked<ResolvedVersion> _resolve(RawRequest request, DateTime now, AcceptHeader? accept) {
    if (isSingle) return Pass(ResolvedVersion(const ApiVersion.major(1), path: request.routePath));
    final given = _given(request, accept);
    return given.andThen(
      (given) => _requested(request, now, given).andThen((requested) {
        final (source, version) = requested;
        // Put the issue at the source that gave the version. A version of `whenMissing` has no source.
        final at = source?.at ?? .root;
        return _supported(version, now, at: at).map(
          (supported) => ResolvedVersion(
            supported,
            path: _restOf(request, given) ?? request.routePath,
            source: source,
            requested: version,
          ),
        );
      }),
    );
  }

  /// Reads the version of each source of the [request]. A text that is not a version gives `InvalidFormat`, and
  /// two different versions give `VersionConflict`.
  Checked<List<_Given>> _given(RawRequest request, AcceptHeader? accept) {
    final read = [
      for (final source in sources)
        if (accept == null ? source.read(request) : readVersion(source, accept, request) case final raw?)
          (source, raw, ApiVersion.parse(scheme, raw)),
    ];
    final invalid = [
      for (final (source, raw, parsed) in read)
        if (parsed is Fail)
          Issue(const InvalidFormat(.apiVersion), source: source.at.source, at: source.at, received: Recorded(raw)),
    ];
    if (Issues.tryOf(invalid) case final found?) return Fail(found);
    final given = [
      for (final (source, raw, parsed) in read)
        if (parsed case Pass(:final value)) (source, raw, value),
    ];
    if ({for (final (_, _, version) in given) version}.length <= 1) return Pass(given);
    final values = {for (final (source, raw, _) in given) source.label: raw};
    return Fail(Issues.single(VersionConflict(values), source: .header));
  }

  /// Gives the source and the version that the request asks for: the first version that a source gave, else the
  /// version of [VersionPolicy.whenMissing]. If the app requires a version, gives `VersionRequired`.
  Checked<(VersionSource?, ApiVersion)> _requested(RawRequest request, DateTime now, List<_Given> given) {
    if (given.firstOrNull case (final source, _, final version)) return Pass((source, version));
    return switch (_missing(request, now)) {
      final version? => Pass((null, version)),
      null => Fail(Issues.single(VersionRequired([for (final source in sources) source.label]))),
    };
  }

  /// Gives the known version for the [requested] version. The issue is at [at].
  ///
  /// For the scheme `dated`, the known version is the latest on or before the date. A version that is not known
  /// gives `UnsupportedVersion`, and a version that is retired at [now] gives `VersionRetired`.
  Checked<ApiVersion> _supported(ApiVersion requested, DateTime now, {required IssuePath at}) {
    final known = this.known;
    final ApiVersion? version = switch (scheme) {
      .major => known.contains(requested) ? requested : null,
      .dated => known.where((candidate) => !(requested < candidate)).lastOrNull,
    };
    if (version == null) {
      return Fail(Issues.single(UnsupportedVersion(requested, known), source: at.source, at: at));
    }
    if (infoOf(version) case VersionInfo(:final sunset?) when !now.isBefore(sunset)) {
      return Fail(Issues.single(VersionRetired(version, sunset), source: at.source, at: at));
    }
    return Pass(version);
  }

  /// Gives the path of the [request] without the segment of a path version that matched, also if another source
  /// comes first in the list. All the sources agree on the version, because a conflict gave a `Fail` before.
  static String? _restOf(RawRequest request, List<_Given> given) => [
    for (final (source, _, _) in given)
      if (source is PathVersion) source.split(request.routePath)?.rest,
  ].nonNulls.firstOrNull;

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
