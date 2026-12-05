part of 'lambda_runtime.dart';

/// The answer of one invocation: a [BufferedReply] with a payload, or a [StreamedReply] with a streamed body.
sealed class LambdaReply {
  /// Makes a [BufferedReply] with the [payload]. The runtime runs [afterResponse] after it sends the payload.
  const factory LambdaReply(Object? payload, {Future<void> Function()? afterResponse}) = BufferedReply;

  /// Makes a [StreamedReply] with the [body] of the [contentType]. The runtime runs [afterResponse] after the last
  /// chunk.
  const factory LambdaReply.streamed(
    Stream<List<int>> body, {
    required String contentType,
    Future<void> Function()? afterResponse,
  }) = StreamedReply;

  const LambdaReply._({this.afterResponse});

  /// The work after the response, for example the `afterCommit` effects, or `null`.
  final Future<void> Function()? afterResponse;
}

/// The answer of one invocation with a payload. The client encodes the payload as JSON.
final class BufferedReply extends LambdaReply {
  /// Makes the answer with the [payload].
  const BufferedReply(this.payload, {super.afterResponse}) : super._();

  /// The response of the invocation.
  final Object? payload;
}

/// The answer of one invocation with the streamed [body] of a response.
final class StreamedReply extends LambdaReply {
  /// Makes the answer with the [body] of the [contentType].
  const StreamedReply(this.body, {required this.contentType, super.afterResponse}) : super._();

  /// The bytes of the response.
  final Stream<List<int>> body;

  /// The content type of the [body].
  final String contentType;
}
