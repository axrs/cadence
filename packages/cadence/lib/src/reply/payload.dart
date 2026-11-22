/// The content of a reply, without a media type.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/byte_range.dart';
import '../http/encoded_body.dart';
import '../http/media_type.dart';

/// The content of a reply. A payload does not name a media type: the engine chooses the codec from `Accept`.
sealed class Payload {
  const Payload();

  /// A payload with no content.
  static const empty = EmptyPayload();

  /// The text of the payload, for a log. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// A payload with no content, for example for `204 No Content`.
final class EmptyPayload extends Payload {
  /// Makes the empty payload. Use [Payload.empty].
  const EmptyPayload();

  @override
  String toString() => 'EmptyPayload()';
}

/// The usual payload: a [value] and the [contract] that makes Data from it.
///
/// Each codec can encode it. Before the engine encodes it, the engine makes sure that the Data parses again with
/// the contract.
final class Contracted<T> extends Payload {
  /// Makes the payload of [value] with the [contract]. You can also write `contract.of(value)`.
  const Contracted(this.value, this.contract);

  /// The value.
  final T value;

  /// The contract that makes Data from the [value].
  final Contract<T> contract;

  /// Returns the Data of the [value] from `Contract.toData`, with no check. If `toData` throws, this method throws.
  ///
  /// Use `contract.encode(value)` to get the Data with the check.
  Object? toData() => contract.toData(value);

  @override
  String toString() => 'Contracted(${contract.name})';
}

/// A representation that is not Data, for example an HTML page, a CSV export or an image.
///
/// Each entry of [renderers] makes the body for one media type. The engine chooses the media type from `Accept`,
/// and calls only that renderer:
///
/// ```dart
/// Reply.ok(Rendered({
///   MediaType('text', 'html'): () => Pass(EncodedBody.bytes(utf8.encode(page))),
///   MediaType('text', 'csv'): () => Pass(EncodedBody.bytes(utf8.encode(rows))),
/// }));
/// ```
///
/// No codec encodes a rendered payload, so it has only the media types of [renderers]. If `Accept` agrees with no
/// media type, the engine uses the first renderer. With `SystemPolicy.strictAccept`, the response is a 406.
///
/// A renderer gives a `Fail` if it cannot make the body. Then the response is a problem. If the body of the
/// renderer has no content type, the response has the media type of the renderer.
final class Rendered extends Payload {
  /// Makes the payload with the [renderers], in the order of the server.
  const Rendered(this.renderers);

  /// The function that makes the body of each media type, in the order of the server.
  final Map<MediaType, Checked<EncodedBody> Function()> renderers;

  @override
  String toString() => 'Rendered(${renderers.keys.join(', ')})';
}

/// Exact bytes, with no negotiation. Use it for a file, a download or a proxy.
///
/// The [body] gives its own content type. The engine does not change the bytes.
///
/// The engine answers a `Range` of a `GET` request, if all these conditions are true:
///
/// - [ranges] is `true`.
/// - The status is `200`.
/// - The [body] has a length.
/// - The reply has a strong `ETag`.
///
/// Then the response has `Accept-Ranges: bytes`. One range gives `206` with `Content-Range`, and a range out of the
/// body gives `416`. A list of ranges gives `206` with `multipart/byteranges`, one part for each range. The engine
/// merges the ranges that overlap or touch. A list of more than 16 ranges, or with more than 2 ranges that overlap
/// or go back, gives the whole body. If `If-Range` does not match the `ETag` or the `Last-Modified` of the reply,
/// the response is the whole body.
///
/// A body of bytes gives the bytes of each range. A stream gives the bytes of each range from [readRange], or else
/// the engine skips the bytes between the ranges.
///
/// ```dart
/// Reply.ok(
///   RawPayload(EncodedBody.bytes(report, contentType: 'text/csv')),
///   headers: Headers.of({'etag': '"report-7"'}),
/// );
/// ```
final class RawPayload extends Payload {
  /// Makes the payload of the [body].
  ///
  /// If [ranges] is `false`, the engine always sends the whole body. Give a [readRange] function if the source can
  /// read only the bytes of a range, for example a file.
  const RawPayload(this.body, {this.ranges = true, this.readRange});

  /// The bytes and their content type.
  final EncodedBody body;

  /// Whether the engine answers a `Range` of a `GET` request. A [body] with no length never gets a range.
  final bool ranges;

  /// Gives the bytes of one range of the [body], or `null`. If it is `null`, the engine reads the range from the
  /// [body].
  final RangeReader? readRange;

  @override
  String toString() => 'RawPayload(${body.contentType ?? 'no content type'})';
}

/// A page of a list, before the engine signs its cursors. Use `Reply.page`.
///
/// The engine makes a `Contracted` payload of `OutgoingPage.of(item)` from it. The engine signs the `next` and
/// `prev` keys of the [page] as cursors, and adds the `Link` header.
final class Paged<T> extends Payload {
  /// Makes the payload of the [page] with the [item] contract.
  const Paged(this.item, this.page);

  /// The contract of each item.
  final Contract<T> item;

  /// The page that the store gave.
  final Page<T> page;

  /// Returns the payload of the page with the signed cursors [next] and [prev].
  Contracted<OutgoingPage<T>> signed({String? next, String? prev}) => .new(
    OutgoingPage(
      items: page.items,
      limit: page.request.limit,
      next: next,
      prev: prev,
      total: page.total,
      offset: page.request.offset,
    ),
    OutgoingPage.of(item),
  );

  @override
  String toString() => 'Paged(${item.name}, $page)';
}

/// A stream of items of the [item] contract. Use it on a `GET` route with `ResponseSpec.stream`.
///
/// The engine chooses the form from `Accept`: NDJSON (the default), the sequence of each other `SequenceCodec`,
/// for example a CBOR sequence, or CSV. The engine checks each item with the [item] contract when it sends it.
///
/// An item can be a `Fail` or not agree with the contract, or the stream can give an error. Then the engine sends
/// one problem item, and the stream ends. The engine keeps the work of the request open until the stream ends.
///
/// ```dart
/// Reply.ok(StreamedPayload(OutgoingOrder.contract, orders.stream(filter)));
/// ```
final class StreamedPayload<T> extends Payload {
  /// Makes the payload of the [items], each one with the [item] contract.
  const StreamedPayload(this.item, this.items, {this.heartbeat = defaultHeartbeat});

  /// Makes the payload of the [values]. Each value is correct.
  StreamedPayload.values(this.item, Stream<T> values, {this.heartbeat = defaultHeartbeat})
    : items = values.map(Pass.new);

  /// The default time between two heartbeats: 15 seconds.
  static const defaultHeartbeat = Duration(seconds: 15);

  /// The contract of each item.
  final Contract<T> item;

  /// The items. A `Fail` ends the stream with a problem item.
  final Stream<Checked<T>> items;

  /// The maximum time with no bytes in a stream of Server-Sent Events.
  ///
  /// If no item comes in this time, the engine sends a comment line. Thus a proxy does not close the connection.
  /// The other forms of a stream have no comment, so they do not use it. `Duration.zero` sends no heartbeat.
  final Duration heartbeat;

  @override
  String toString() => 'StreamedPayload(${item.name})';
}

/// Makes a payload from a value of a contract.
extension ContractPayload<T> on Contract<T> {
  /// Returns the payload of [value] with this contract.
  Contracted<T> of(T value) => .new(value, this);
}
