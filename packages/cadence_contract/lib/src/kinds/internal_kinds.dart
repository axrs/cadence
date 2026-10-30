part of '../issue_kind.dart';

/// The base of the kinds for a fault in the app. These kinds are [Visibility.internal], and the source is internal.
///
/// The client sees only a generic 500. The logs show the full issue.
sealed class _InternalKind extends IssueKind {
  const _InternalKind();

  @override
  IssueSource get defaultSource => .internal;

  @override
  Visibility get visibility => .internal;
}

/// An exception that the code did not expect. The safety net and `Checked.guard` make this kind.
///
/// The logs show the [error] and the [stackTrace].
final class Unexpected extends _InternalKind {
  /// Makes the kind for the exception [error] with its [stackTrace].
  const Unexpected(this.error, [this.stackTrace]);

  /// The public description of this kind. A client cannot make this kind again from its params.
  static const info = IssueInfo<Unexpected>('cadence.unexpected', status: 500);

  /// The exception or error that the code threw.
  final Object error;

  /// The stack trace of the [error], or `null` if it is not known.
  final StackTrace? stackTrace;

  @override
  IssueInfo<Unexpected> get descriptor => info;

  /// Always empty. Do not put the error in the params, because it can contain secrets.
  @override
  Map<String, Object?> get params => const {};
}

/// Where a value that does not obey its contract comes from.
enum Direction {
  /// A payload that the app sends in a response.
  outgoing,

  /// A row that the app reads from a store.
  row,

  /// A response that the app gets from a system that it calls.
  upstream,

  /// An effect that the app recorded or stored.
  effect,
}

/// A value that the app made or read does not obey its [contract]. The `causes` of the issue tell why.
///
/// The status is 500. For [Direction.upstream] the status is 502, because the other system sent the wrong value.
final class ContractViolation extends _InternalKind {
  /// Makes the kind for the name of the [contract] and the [direction] of the value.
  const ContractViolation(this.contract, {required this.direction});

  /// The public description of this kind.
  static const info = IssueInfo<ContractViolation>('cadence.contract_violation', status: 500);

  /// The name of the contract, for example `products row`.
  final String contract;

  /// Where the value comes from.
  final Direction direction;

  @override
  IssueInfo<ContractViolation> get descriptor => info;

  @override
  int get status => direction == .upstream ? 502 : info.status;

  @override
  Map<String, Object?> get params => {'contract': contract, 'direction': direction.name};
}

/// The code used a store after its unit of work closed, for example from a call that it did not await.
final class WorkClosed extends _InternalKind {
  /// Makes the kind.
  const WorkClosed();

  /// The public description of this kind.
  static const info = IssueInfo<WorkClosed>('cadence.work_closed', status: 500);

  @override
  IssueInfo<WorkClosed> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The code used a store of one request from a different request.
final class WorkMismatch extends _InternalKind {
  /// Makes the kind.
  const WorkMismatch();

  /// The public description of this kind.
  static const info = IssueInfo<WorkMismatch>('cadence.work_mismatch', status: 500);

  @override
  IssueInfo<WorkMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The code recorded an effect of a [type] that has no route in the effect registry.
final class UnregisteredEffect extends _InternalKind {
  /// Makes the kind for the effect [type].
  const UnregisteredEffect(this.type);

  /// The public description of this kind.
  static const info = IssueInfo<UnregisteredEffect>('cadence.unregistered_effect', status: 500);

  /// The type of the effect.
  final Type type;

  @override
  IssueInfo<UnregisteredEffect> get descriptor => info;

  @override
  Map<String, Object?> get params => {'type': '$type'};
}

/// A sampler cannot make a correct value for the [rule]. The [reason] tells why, for example a pattern with no
/// examples.
///
/// `schema.samples` and `Sampler` give this kind. A sample is not part of a request, so the kind is internal.
final class NoSample extends _InternalKind {
  /// Makes the kind for the [rule], for example `string` or the name of a contract, with the [reason].
  const NoSample(this.rule, this.reason);

  /// The public description of this kind.
  static const info = IssueInfo<NoSample>('cadence.no_sample', status: 500);

  /// The type or the name of the rule, for example `string` or `OutgoingProduct`.
  final String rule;

  /// Why the sampler cannot make a value.
  final String reason;

  @override
  IssueInfo<NoSample> get descriptor => info;

  @override
  Map<String, Object?> get params => {'rule': rule, 'reason': reason};
}

/// The public form of all internal issues of a response. The client sees this kind and nothing more.
///
/// `Issues.public` makes this kind. Do not make it in the code of an app.
final class Internal extends IssueKind {
  /// Makes the kind.
  const Internal();

  /// The public description of this kind.
  static const info = IssueInfo<Internal>('cadence.internal', status: 500, fromParams: _fromParams);

  static Checked<Internal> _fromParams(Map<String, Object?> params) => const Pass(Internal());

  @override
  IssueInfo<Internal> get descriptor => info;

  @override
  IssueSource get defaultSource => .internal;

  @override
  Map<String, Object?> get params => const {};
}
