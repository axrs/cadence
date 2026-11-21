/// What a handler gives back: a response to send, or issues.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/headers.dart';
import '../http/set_cookie.dart';
import 'payload.dart';

/// What a handler gives back. A handler does not make a `RawResponse`, and it does not throw.
///
/// A [Respond] is a success or a redirect. A [Reject] is a failure, as a value.
sealed class Reply {
  const Reply();

  /// `200 OK` with the [payload].
  const factory Reply.ok(Payload payload, {Headers headers}) = Respond._ok;

  /// The [status] with the [payload] and the [headers].
  ///
  /// Use it for a status that has no factory of its own. The endpoint must document the [status]. For example, a
  /// mock server gives each documented status with it.
  factory Reply.status(int status, Payload payload, {Headers headers = const Headers.empty()}) =>
      Respond._(status, payload, headers);

  /// `201 Created` with the [payload], and the URI of the new resource in the header `Location`.
  factory Reply.created(Payload payload, {required Uri location, Headers headers = const Headers.empty()}) =>
      Respond._(201, payload, headers.set('location', location));

  /// `202 Accepted`. The request is accepted, but the work is not complete.
  ///
  /// If you do not give a [payload], the response has no body. If you give [monitor], the header `Location` has the
  /// URI where the client can see the progress.
  factory Reply.accepted({Payload payload = Payload.empty, Uri? monitor}) => Respond._(
    202,
    payload,
    monitor == null ? const Headers.empty() : const Headers.empty().add('location', monitor),
  );

  /// `202 Accepted` for the long-running [operation] that `ctx.effects.startOperation` gave.
  ///
  /// The body is the status of the operation. The header `Location` has the URI of the status resource, [prefix]
  /// and the id. The header `Retry-After` tells the client when to read the status, in seconds. Declare the response
  /// with `ResponseSpec.of(OperationStatus.contract)`.
  factory Reply.operation(
    OperationStatus operation, {
    String prefix = '/operations',
    Duration retryAfter = const Duration(seconds: 1),
  }) => Respond._(
    202,
    OperationStatus.contract.of(operation),
    const Headers.empty()
        .add('location', Uri(path: '$prefix/${Uri.encodeComponent(operation.id)}'))
        .add('retry-after', '${retryAfter.inSeconds < 1 ? 1 : retryAfter.inSeconds}'),
  );

  /// `204 No Content`. The response has no body.
  const factory Reply.noContent({Headers headers}) = Respond._noContent;

  /// `303 See Other`. The client must get the [location] with `GET`. The response has no body.
  factory Reply.seeOther(Uri location) =>
      Respond._(303, Payload.empty, const Headers.empty().add('location', location));

  /// A redirect to [location]. The response has no body.
  ///
  /// The status is `301` if [permanent] is `true`, else `302`. If [preserveMethod] is `true`, the status is `308` or
  /// `307`, and the client must send the same method again.
  factory Reply.moved(Uri location, {bool permanent = false, bool preserveMethod = false}) => Respond._(
    switch ((permanent, preserveMethod)) {
      (true, false) => 301,
      (true, true) => 308,
      (false, false) => 302,
      (false, true) => 307,
    },
    Payload.empty,
    const Headers.empty().add('location', location),
  );

  /// `300 Multiple Choices`. The [payload] lists the choices.
  const factory Reply.multipleChoices(Payload payload) = Respond._multipleChoices;

  /// A failure with the [issues].
  ///
  /// If you do not give [status], the status comes from the issues. Give [status] only for a kind that you return
  /// with a status that is not its own.
  const factory Reply.reject(Issues issues, {int? status}) = Reject;

  /// A failure with one issue of the kind [kind]. The arguments have the same meaning as in `Issue.new`.
  factory Reply.fail(IssueKind kind, {IssuePath at = .root, Hint? hint, IssueSource? source}) =>
      Reject(Issues.of(Issue(kind, at: at, hint: hint, source: source)));

  /// `200 OK` with a page of a list. The engine signs the cursors of the [page], and adds the `Link` header.
  ///
  /// Declare the response with `ResponseSpec.page(item)`.
  static Reply page<T>(Contract<T> item, Page<T> page, {Headers headers = const Headers.empty()}) =>
      Respond._(200, Paged(item, page), headers);

  /// Uses [checked] to decide. A `Pass` gives the reply of [onPass]. A `Fail` gives a [Reject] with its issues.
  static Reply from<T>(Checked<T> checked, Reply Function(T value) onPass) => switch (checked) {
    Pass(:final value) => onPass(value),
    Fail(:final issues) => Reject(issues),
  };

  /// Returns a copy of this reply that also sets the [cookie] with a `Set-Cookie` header.
  ///
  /// Call it one time for each cookie. Each cookie gets its own `Set-Cookie` header on each runtime. Make the cookie
  /// with `SetCookie.of`, or remove a cookie with `SetCookie.expire`.
  ///
  /// A [Reject] does not set cookies, so this method gives a [Reject] back with no change. A failure does not
  /// change the state of the browser.
  Reply cookie(SetCookie cookie) => switch (this) {
    Respond(:final status, :final payload, :final headers) => Respond._(
      status,
      payload,
      headers.add('set-cookie', cookie.header),
    ),
    final Reject reject => reject,
  };
}

/// A success or a redirect: the [status], the [payload] and the [headers].
///
/// The codec sets the header `Content-Type`. A header in [headers] does not change it.
final class Respond extends Reply {
  const Respond._(this.status, this.payload, this.headers);

  const Respond._ok(this.payload, {this.headers = const Headers.empty()}) : status = 200;

  const Respond._noContent({this.headers = const Headers.empty()}) : status = 204, payload = Payload.empty;

  const Respond._multipleChoices(this.payload) : status = 300, headers = const Headers.empty();

  /// The status of the response.
  final int status;

  /// The content of the response.
  final Payload payload;

  /// The headers that the handler adds.
  final Headers headers;

  @override
  String toString() => 'Respond($status, $payload)';
}

/// A failure as a value: the [issues], and a [status] if the handler gives one.
final class Reject extends Reply {
  /// Makes a failure with the [issues]. Use `Reply.reject`.
  const Reject(this.issues, {this.status});

  /// The issues. There is always one issue or more.
  final Issues issues;

  /// The status that the handler gives, or `null`. If it is `null`, the status comes from the [issues].
  final int? status;

  @override
  String toString() => 'Reject(${status ?? issues.status}, ${issues.map((i) => i.code).join(', ')})';
}
