part of 'reply_encoder.dart';

/// The result of [ReplyEncoder.encode]: the [response], and the [issues] that the client does not see in full.
final class EncodedReply {
  /// Makes the result.
  const EncodedReply(
    this.response, {
    this.issues,
    this.negotiation,
    this.logged,
    this.data,
    this.contract,
    this.streamed = false,
  });

  /// The response to send.
  final RawResponse response;

  /// The issues of a failure, with the internal issues, or `null` if there is no failure.
  ///
  /// The problem in the [response] has the public form of these issues. Give the full issues to the logs.
  final Issues? issues;

  /// The codec and the media type that the negotiation chose, or `null` if there was no negotiation.
  final Negotiation? negotiation;

  /// The `ContractViolation` of a payload that the encoder sent with `OutgoingPolicy.logAndSend`, or `null`.
  ///
  /// The [response] has the payload, and [issues] is `null`. Write these issues to the log as an error.
  final Issues? logged;

  /// The Data of a `Contracted` payload before the codec encoded it, or `null`.
  ///
  /// The engine keeps it for an idempotent replay, which encodes it again for the `Accept` of the retry.
  final Object? data;

  /// The name of the contract of [data], or `null` if the payload was not `Contracted`.
  final String? contract;

  /// Whether the body is the stream of a `StreamedPayload`. The items are not read yet.
  final bool streamed;
}
