/// The result of `ResourceHandler.load`: the RETRIEVE phase of the decision diagram.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// What `ResourceHandler.load` found for the resource of a request.
///
/// The engine uses the result in the RETRIEVE phase:
///
/// - [Lookup.found]: the engine calls `ensureAuthorizedFor` and then `handleFound`.
/// - [Lookup.missing]: `404`, or `handleMissing` if there is no kind.
/// - [Lookup.moved]: `301`, `308`, `302` or `307` with a `Location` header.
/// - [Lookup.gone]: `410`.
/// - [Lookup.failed]: the status of the issues, for example `500` for a failure of a store.
sealed class Lookup<R> {
  const Lookup();

  /// The resource is there, with the [value].
  const factory Lookup.found(R value) = Found<R>;

  /// The resource is not there.
  ///
  /// If you give [kind], the engine answers with an issue of the [kind] and does not call `handleMissing`. For
  /// example, give `NotFound('product', id)`. If you do not give a kind, the engine calls `handleMissing`. Override
  /// `handleMissing` to make the resource, for example for a `PUT` that creates.
  const factory Lookup.missing([IssueKind? kind]) = Missing<R>;

  /// The resource is at [to] now.
  ///
  /// The status is `301` if [permanent] is `true`, else `302`. If [preserveMethod] is `true`, the status is `308` or
  /// `307`, and the client must send the same method again.
  const factory Lookup.moved(Uri to, {bool permanent, bool preserveMethod}) = Moved<R>;

  /// The resource was there, and it will not come back.
  ///
  /// The issue has the [kind]. The default is `Gone('resource')`.
  const factory Lookup.gone([IssueKind? kind]) = GoneLookup<R>;

  /// The handler could not find out if the resource is there, for example because a store failed.
  ///
  /// The response has the status of the [issues].
  const factory Lookup.failed(Issues issues) = LookupFailed<R>;
}

/// The resource is there. See [Lookup.found].
final class Found<R> extends Lookup<R> {
  /// Makes the result with the [value].
  const Found(this.value);

  /// The resource.
  final R value;
}

/// The resource is not there. See [Lookup.missing].
final class Missing<R> extends Lookup<R> {
  /// Makes the result with an optional [kind].
  const Missing([this.kind]);

  /// The kind of the issue, or `null` if `handleMissing` decides the reply.
  final IssueKind? kind;
}

/// The resource moved. See [Lookup.moved].
final class Moved<R> extends Lookup<R> {
  /// Makes the result with the new location [to].
  const Moved(this.to, {this.permanent = false, this.preserveMethod = false});

  /// The new location of the resource.
  final Uri to;

  /// `true` if the move does not change again.
  final bool permanent;

  /// `true` if the client must send the same method to [to].
  final bool preserveMethod;
}

/// The resource is gone. See [Lookup.gone].
final class GoneLookup<R> extends Lookup<R> {
  /// Makes the result with an optional [kind].
  const GoneLookup([this.kind]);

  /// The kind of the issue, or `null` for `Gone('resource')`.
  final IssueKind? kind;
}

/// The handler could not look for the resource. See [Lookup.failed].
final class LookupFailed<R> extends Lookup<R> {
  /// Makes the result with the [issues].
  const LookupFailed(this.issues);

  /// The issues that tell why.
  final Issues issues;
}
