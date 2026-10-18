/// The interceptor that stops clients that are older than a minimum version.
///
/// An interceptor runs around the route of each request. `buildShopApp` adds this one. It is an example of an
/// interceptor that refuses a request before the handler runs.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

/// Stops each request from a client that is older than the minimum version, before the route runs.
///
/// The interceptor reads the version of the client from the header `Api-Version`, as a whole number. It gives a
/// problem with `ClientUpgradeRequired` and the status `400` in these conditions:
///
/// - The version is less than the minimum.
/// - The value of the header is not a whole number.
/// - The request has no header, and [allowMissing] is `false`.
///
/// The minimum comes from the root, with [minimumOf]. If [minimumOf] gives `null`, each request continues. The
/// problem uses the media type that `Accept` asks for, from the codecs of the [encoder].
///
/// This is not the `VersionPolicy` of the app. The policy ends one API version for all clients. This interceptor
/// stops old builds of a client, for example a mobile app with a bug.
///
/// ```dart
/// MinimumVersionInterceptor<ShopRoot>(
///   minimumOf: (root) => root.minimumClientVersion,
///   encoder: ReplyEncoder(codecs, messages: const ShopIssueMessages()),
///   skip: {'Health'},
/// )
/// ```
final class MinimumVersionInterceptor<R> implements Interceptor<R> {
  /// Makes the interceptor.
  ///
  /// - [minimumOf]: gives the minimum version from the root, or `null` for no minimum.
  /// - [encoder]: makes the problem.
  /// - [allowMissing]: if `true`, a request with no `Api-Version` continues. Use it for clients that are older than
  ///   the header.
  /// - [skip]: the names of the endpoints that the interceptor does not check, for example the health routes.
  const MinimumVersionInterceptor({
    required this.minimumOf,
    required this.encoder,
    this.allowMissing = false,
    this.skip = const {},
  });

  /// The name of the header with the version of the client.
  static const header = 'api-version';

  /// Gives the minimum version from the root, or `null` for no minimum.
  final int? Function(R root) minimumOf;

  /// Makes the problem.
  final ReplyEncoder encoder;

  /// Whether a request with no `Api-Version` continues.
  final bool allowMissing;

  /// The names of the endpoints that the interceptor does not check.
  final Set<String> skip;

  /// A whole number with no sign, for example `3`. The value of `Api-Version` must agree with it.
  static final _wholeNumber = RegExp(r'^[0-9]+$');

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final minimum = minimumOf(exchange.root);
    if (minimum == null || skip.contains(exchange.endpoint.name)) return next(exchange);
    final value = exchange.request.headers.first(header)?.trim();
    if (value == null && allowMissing) return next(exchange);
    final version = value != null && _wholeNumber.hasMatch(value) ? int.tryParse(value) : null;
    if (version != null && version >= minimum) return next(exchange);
    final reply = Reply.fail(ClientUpgradeRequired(minimum, version: version), at: IssuePath.header / header);
    return encoder
        .encode(
          reply,
          accept: AcceptHeader.parse(exchange.request.headers.first('accept')),
          requestId: exchange.request.meta.requestId,
        )
        .response;
  }
}
