/// The answer of the engine to the `Range` header of a download (RFC 9110, section 14).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import '../http/byte_range.dart';
import '../http/encoded_body.dart';
import '../http/entity_tag.dart';
import '../http/headers.dart';
import '../http/http_date.dart';
import '../http/raw_request.dart';
import '../http/raw_response.dart';
import 'payload.dart';

part 'range_asked.dart';

/// Gives the [response] to the [request] with the answer to its `Range` header, and the note of the trace. This
/// function does not throw.
///
/// The [payload] is the payload of the reply. The function changes the [response] only if all these conditions are
/// true:
///
/// - `RawPayload.ranges` of the [payload] is `true`.
/// - The status of the [response] is `200`, and it has no `Content-Range`.
/// - The body has a length.
/// - The [response] has a strong `ETag`.
///
/// Then the [response] gets `Accept-Ranges: bytes`, also for `HEAD`. If the handler set `Accept-Ranges`, the
/// function keeps its value, and `none` sends the whole body. Only a `GET` request gets a range.
///
/// If the [request] has `If-Range`, the ranges apply only if the value is the same strong `ETag`, or the same
/// date as `Last-Modified`. Else the response has the whole body. Two or more ranges give a body of the type
/// `multipart/byteranges`. A body with a `Content-Encoding` gets only one range: a list gives the whole body.
///
/// The note is the text of the ranges, for example `bytes 0-1,4-5/10`, or `null` if the response has no range. A
/// failure of `RawPayload.readRange` gives a `Fail`.
Future<Checked<(RawResponse, String?)>> answerRange(
  RawRequest request,
  RawResponse response,
  RawPayload payload,
) async {
  final etag = _strongTag(payload, response);
  if (etag == null) return Pass((response, null));
  final headers = response.headers.contains('accept-ranges')
      ? response.headers
      : response.headers.set('accept-ranges', 'bytes');
  final whole = RawResponse(status: 200, headers: headers, body: response.body);
  if (!_rangeApplies(request, etag, headers)) return Pass((whole, null));
  final asked = RangeAsked.parse(response.body.length!, request.header('range'));
  return _ranged(whole, asked, etag: etag, read: payload.readRange);
}

/// Gives the strong `ETag` of a [response] that can have ranges, or `null`.
///
/// The [payload] must allow ranges. The [response] must be a `200` with a length, and with no `Content-Range`.
EntityTag? _strongTag(RawPayload payload, RawResponse response) {
  final headers = response.headers;
  if (!payload.ranges || response.status != 200 || response.body.length == null) return null;
  if (headers.contains('content-range')) return null;
  final etag = EntityTag.tryParse(headers.first('etag') ?? '');
  return etag == null || etag.weak ? null : etag;
}

/// Whether the `Range` of the [request] applies. These conditions must be true:
///
/// - The request is a `GET`.
/// - The [headers] of the response do not have `Accept-Ranges: none`.
/// - `If-Range` agrees with the [etag].
bool _rangeApplies(RawRequest request, EntityTag etag, Headers headers) {
  if (request.method != HttpMethod.get) return false;
  if (headers.first('accept-ranges')?.trim().toLowerCase() == 'none') return false;
  return _ifRangeMatches(request.header('if-range'), etag, headers.first('last-modified'));
}

/// Gives the response for the ranges that the request [asked] for, and the note of the trace.
///
/// The [whole] response has the whole body. A body with a `Content-Encoding` gets only one range.
Future<Checked<(RawResponse, String?)>> _ranged(
  RawResponse whole,
  RangeAsked asked, {
  required EntityTag etag,
  RangeReader? read,
}) async {
  final (headers, body, size) = (whole.headers, whole.body, whole.body.length!);
  switch (asked) {
    case WholeBody():
    case ManyRanges() when body.contentEncoding != null:
      return Pass((whole, null));
    case RangeNotInBody():
      final value = 'bytes */$size';
      return Pass((RawResponse(status: 416, headers: headers.set('content-range', value)), value));
    case OneRange(:final range):
      final value = 'bytes ${range.start}-${range.end}/$size';
      final part = await _slice(body, range, read);
      return part.map(
        (part) => (RawResponse(status: 206, headers: headers.set('content-range', value), body: part), value),
      );
    case ManyRanges(:final ranges):
      final note = 'bytes ${ranges.map((range) => '${range.start}-${range.end}').join(',')}/$size';
      final parts = await _multipart(body, ranges, etag: etag, read: read);
      return parts.map((parts) => (RawResponse(status: 206, headers: headers, body: parts), note));
  }
}

/// Whether the `If-Range` [value] lets the range apply: it is `null`, the same strong tag as [etag], or the same
/// date as [lastModified].
bool _ifRangeMatches(String? value, EntityTag etag, String? lastModified) {
  if (value == null) return true;
  final text = value.trim();
  if (text.startsWith('"') || text.startsWith('W/')) {
    final given = EntityTag.tryParse(text);
    return given != null && etag.strongMatch(given);
  }
  final date = tryParseHttpDate(text);
  final modified = lastModified == null ? null : tryParseHttpDate(lastModified);
  return date != null && modified != null && date == modified;
}

/// Gives the bytes of the [range] of the [body], with the content type and the content encoding of the [body].
///
/// A body of bytes gives a part of the list. A stream gives the bytes of [read], if there is one. Else the function
/// skips the bytes of the stream before the range, and stops the stream after the range. If [read] gives the bytes,
/// nothing listens to the stream of the [body].
Future<Checked<EncodedBody>> _slice(EncodedBody body, ByteRange range, RangeReader? read) async {
  if (body.bytes case final bytes?) return Pass(_withBytes(body, bytes.sublist(range.start, range.end + 1)));
  if (read == null) return Pass(_withStream(body, range, _skip(body.stream!, [range])));
  return (await read(range)).map((stream) => _withStream(body, range, stream));
}

/// Gives the [bytes] with the content type and the content encoding of the [body].
EncodedBody _withBytes(EncodedBody body, List<int> bytes) => .bytes(
  bytes,
  contentType: body.contentType,
  contentEncoding: body.contentEncoding,
  fixesMediaType: body.fixesMediaType,
);

/// Gives the [stream] of the [range], with the content type and the content encoding of the [body].
EncodedBody _withStream(EncodedBody body, ByteRange range, Stream<List<int>> stream) => .stream(
  stream,
  contentType: body.contentType,
  contentEncoding: body.contentEncoding,
  fixesMediaType: body.fixesMediaType,
  length: range.length,
);

/// Gives the body of the type `multipart/byteranges` with one part for each of the [ranges] (RFC 9110, section
/// 14.6). The length of the body is exact.
///
/// The boundary comes from the [etag] and the [ranges], so the same request gives the same bytes. A body of bytes
/// gives a list of bytes. A stream gives the bytes of [read], with one call for each part, if there is a [read].
/// Else the function reads the stream one time and skips the bytes between the parts.
Future<Checked<EncodedBody>> _multipart(
  EncodedBody body,
  List<ByteRange> ranges, {
  required EntityTag etag,
  RangeReader? read,
}) async {
  final parts = _Multipart(body, ranges, etag);
  if (body.bytes case final bytes?) {
    return Pass(
      .bytes(
        _joinedBytes(ranges, bytes, head: parts.head, tail: parts.tail),
        contentType: parts.type,
      ),
    );
  }
  if (read == null) return Pass(parts.of(_skip(body.stream!, ranges, head: parts.head, tail: parts.tail)));
  return (await _readAll(read, ranges)).map((streams) => parts.of(_joined(streams, parts.head, parts.tail)));
}

/// Gives the stream of each of the [ranges], with one call of [read] for each range.
Future<Checked<List<Stream<List<int>>>>> _readAll(RangeReader read, List<ByteRange> ranges) async {
  final parts = <Stream<List<int>>>[];
  for (final range in ranges) {
    switch (await read(range)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final stream):
        parts.add(stream);
    }
  }
  return Pass(parts);
}

/// The boundary and the heads of the parts of a `multipart/byteranges` body.
///
/// Each part has the `Content-Type` of the body, if it has one, and its `Content-Range`.
final class _Multipart {
  _Multipart(this.body, this.ranges, EntityTag etag)
    : boundary =
          'cadence-${sha256.convert(utf8.encode('$etag ${ranges.join(',')} ${body.length}')).toString().substring(0, 32)}';

  final EncodedBody body;
  final List<ByteRange> ranges;
  final String boundary;

  /// The bytes after the last part.
  late final List<int> tail = ascii.encode('\r\n--$boundary--\r\n');

  /// The media type of the body, with its boundary.
  String get type => 'multipart/byteranges; boundary=$boundary';

  /// The length of the body: the heads, the parts and the tail.
  late final int length =
      [for (var i = 0; i < ranges.length; i++) head(i).length + ranges[i].length].fold(0, (a, b) => a + b) +
      tail.length;

  /// Gives the head of the part at [index], or no bytes after the last part.
  List<int> head(int index) => switch (ranges.elementAtOrNull(index)) {
    null => const [],
    final range => ascii.encode(
      '${index == 0 ? '' : '\r\n'}--$boundary\r\n'
      '${body.contentType == null ? '' : 'Content-Type: ${body.contentType}\r\n'}'
      'Content-Range: bytes ${range.start}-${range.end}/${body.length}\r\n\r\n',
    ),
  };

  /// Gives the body for the bytes of the [stream].
  EncodedBody of(Stream<List<int>> stream) => .stream(stream, contentType: type, length: length);
}

/// Gives the bytes of a `multipart/byteranges` body: the [head] and the part of [bytes] for each of the [ranges],
/// then the [tail].
///
/// The builder does not copy each part again. Thus the body uses one byte of memory for each byte.
Uint8List _joinedBytes(
  List<ByteRange> ranges,
  List<int> bytes, {
  required List<int> Function(int index) head,
  required List<int> tail,
}) {
  final builder = BytesBuilder(copy: false);
  for (var i = 0; i < ranges.length; i++) {
    builder
      ..add(head(i))
      ..add(bytes.sublist(ranges[i].start, ranges[i].end + 1));
  }
  builder.add(tail);
  return builder.takeBytes();
}

/// Gives the [parts], each one after its [head], and then the [tail].
Stream<List<int>> _joined(List<Stream<List<int>>> parts, List<int> Function(int index) head, List<int> tail) async* {
  for (var i = 0; i < parts.length; i++) {
    yield head(i);
    yield* parts[i];
  }
  yield tail;
}

/// Gives no bytes before a part.
List<int> _noHead(int index) => const [];

/// Gives the bytes of the [ranges] of the [source], each one after its [head], and then the [tail].
///
/// The [ranges] are sorted, and they do not overlap. The function reads the [source] one time. After the last
/// range, it cancels the [source]. An empty [head] and [tail] give only the bytes of the ranges.
Stream<List<int>> _skip(
  Stream<List<int>> source,
  List<ByteRange> ranges, {
  List<int> Function(int index) head = _noHead,
  List<int> tail = const [],
}) async* {
  var offset = 0;
  var index = 0;
  var started = false;
  await for (final chunk in source) {
    final next = offset + chunk.length;
    for (final range in ranges.skip(index)) {
      if (range.start >= next) break;
      if (!started) {
        final bytes = head(index);
        if (bytes.isNotEmpty) yield bytes;
        started = true;
      }
      final from = max(range.start - offset, 0);
      final to = min(range.end + 1 - offset, chunk.length);
      if (from < to) yield chunk.sublist(from, to);
      if (range.end + 1 > next) break;
      index++;
      started = false;
    }
    offset = next;
    // The `break` cancels the stream of the body, so the source stops.
    if (index == ranges.length) break;
  }
  if (tail.isNotEmpty) yield tail;
}
