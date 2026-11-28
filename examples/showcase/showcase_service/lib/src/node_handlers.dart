/// The handlers of the terminal nodes of the decision diagram.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:showcase_contracts/showcase_contracts.dart';

/// Gives `200` with the [message].
Reply _message(String message) => Reply.ok(OutgoingMessage.contract.of(OutgoingMessage(message)));

/// A handler that gives the same reply for each request.
final class FixedHandler extends ActionHandler<void> {
  /// Makes the handler that gives the reply of [reply].
  const FixedHandler(this.reply);

  /// Makes the reply.
  final Reply Function() reply;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => reply();
}

/// The handler of `GET /nodes/forward/:id`. It gives the path parameter as it is, for example `...`.
Future<Reply> forward(String id, RequestContext _, Object? _) async => _message('forwarded: $id');

/// The handler of `GET /nodes/ok`.
FixedHandler okHandler() => FixedHandler(() => _message('ok'));

/// The handler of `POST /nodes/created`.
FixedHandler createdHandler() =>
    FixedHandler(() => Reply.created(Payload.empty, location: Uri.parse('/nodes/resources/here')));

/// The handler of `DELETE /nodes/no-content`.
FixedHandler noContentHandler() => FixedHandler(() => const Reply.noContent());

/// The handler of `POST /nodes/accepted`.
FixedHandler acceptedHandler() => FixedHandler(() => Reply.accepted(monitor: Uri.parse('/nodes/resources/here')));

/// The handler of `POST /nodes/see-other`.
FixedHandler seeOtherHandler() => FixedHandler(() => Reply.seeOther(Uri.parse('/nodes/resources/here')));

/// The handler of `GET /nodes/multiple-choices`.
FixedHandler multipleChoicesHandler() => FixedHandler(() => const Reply.multipleChoices(Payload.empty));

/// The handler of `POST /nodes/conflict`.
FixedHandler conflictHandler() => FixedHandler(() => Reply.fail(const Conflict()));

/// The resource `here`, and the resources that are gone, moved or missing.
final class ResourceNodeHandler extends ResourceHandler<String, String> {
  /// Makes the handler.
  const ResourceNodeHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => switch (incoming) {
    'here' => const Lookup.found('here'),
    'gone' => Lookup.gone(kind: Gone('resource', id: incoming)),
    'moved' => Lookup.moved(Uri.parse('/nodes/resources/here'), permanent: true),
    'away' => Lookup.moved(Uri.parse('/nodes/resources/here'), preserveMethod: true),
    _ => Lookup.missing(kind: NotFound('resource', id: incoming)),
  };

  @override
  String? etag(String resource) => '"$resource.1"';

  @override
  DateTime? lastModified(String resource) => DateTime.utc(2026, 12, 1, 9);

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async =>
      ctx.endpoint.method == HttpMethod.put ? const Reply.noContent() : _message('the resource $resource');
}

/// The handler of `GET /nodes/signed-in`.
final class SignedInHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignedInHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      _message('signed in as ${ctx.identity?.subject ?? 'nobody'}');
}

/// The handler of `POST /nodes/body`.
final class BodyHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler.
  const BodyHandler();

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async => _message('the title is ${incoming.title}');
}

/// The handler of `GET /nodes/forbidden`. It refuses each caller.
final class ForbiddenHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ForbiddenHandler();

  @override
  Checked<void> ensureAuthorized(void incoming, RequestContext ctx) => Fail(Issues.single(const Forbidden()));

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => _message('not sent');
}

/// The handler of `GET /nodes/payment-required`. It asks each caller for the plan `pro`.
final class PaymentRequiredHandler extends ActionHandler<void> {
  /// Makes the handler.
  const PaymentRequiredHandler();

  @override
  Checked<void> ensurePaid(void incoming, RequestContext ctx) =>
      Fail(Issues.single(const PaymentRequired(plan: 'pro')));

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => _message('not sent');
}

/// The handler of `GET /nodes/failure`.
///
/// It throws, to show the safety net. Do not throw in a real handler: give a `Fail` or a `Reply.fail`.
final class FailureHandler extends ActionHandler<void> {
  /// Makes the handler.
  const FailureHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => throw StateError('the showcase failure');
}

/// The handler of `GET /nodes/timeout`. It is slower than the timeout of its endpoint.
final class SlowHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SlowHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return _message('too late');
  }
}
