/// The answer of the engine to the `Range` header of a download (RFC 9110, section 14).
library;

import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/byte_range.dart';
import '../http/encoded_body.dart';
import '../http/entity_tag.dart';
import '../http/http_date.dart';
import '../http/raw_request.dart';
import '../http/raw_response.dart';
import 'payload.dart';

/// The range that a request asks for.
sealed class RangeAsked {
  const RangeAsked();

  /// Gives the range of the `Range` header [text] for a body of [size] bytes.
  ///
  /// A header that is not correct gives [WholeBody], because the server must ignore it. A list of ranges also gives
  /// [WholeBody]. A range that starts after the body gives [RangeNotInBody].
  static RangeAsked parse(String? text, int size) {
    if (text == null) return const WholeBody();
    final match = _bytes.firstMatch(text);
    if (match == null) return const WholeBody();
    final (first, last) = (match[1]!, match[2]!);
    if (first.isEmpty) {
      if (last.isEmpty) return const WholeBody();
      final suffix = _number(last);
      if (suffix == 0 || size == 0) return const RangeNotInBody();
      return OneRange(ByteRange(suffix >= size ? 0 : size - suffix, size - 1));
    }
    final start = _number(first);
    final end = last.isEmpty ? size - 1 : _number(last);
    if (start >= size) return const RangeNotInBody();
    if (end < start) return const WholeBody();
    return OneRange(ByteRange(start, min(end, size - 1)));
  }

  static final _bytes = RegExp(r'^\s*bytes\s*=\s*(\d*)\s*-\s*(\d*)\s*$', caseSensitive: false);

  /// A number with more digits than this is larger than each body.
  static const _maxDigits = 15;

  /// Gives the value of the [digits]. A number that is too large gives a value larger than each body.
  static int _number(String digits) => digits.length > _maxDigits ? 1 << 52 : int.parse(digits);
}

/// No range: the response has the whole body.
final class WholeBody extends RangeAsked {
  /// Makes the answer.
  const WholeBody();
}

/// One range of the body: the response is a `206`.
final class OneRange extends RangeAsked {
  /// Makes the answer for the [range].
  const OneRange(this.range);

  /// The range, inside the body.
  final ByteRange range;
}

/// A range that is not in the body: the response is a `416`.
final class RangeNotInBody extends RangeAsked {
  /// Makes the answer.
  const RangeNotInBody();
}

/// Gives the [response] to the [request] with the answer to its `Range` header. This function does not throw.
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
/// If the [request] has `If-Range`, the range applies only if the value is the same strong `ETag`, or the same
/// date as `Last-Modified`. Else the response has the whole body. A failure of `RawPayload.readRange` gives a `Fail`.
Future<Checked<RawResponse>> answerRange(RawRequest request, RawResponse response, RawPayload payload) async {
  final body = response.body;
  final size = body.length;
  if (!payload.ranges || response.status != 200 || size == null) return Pass(response);
  var headers = response.headers;
  if (headers.contains('content-range')) return Pass(response);
  final etag = EntityTag.parse(headers.first('etag') ?? '');
  if (etag == null || etag.weak) return Pass(response);
  final accepted = headers.first('accept-ranges');
  if (accepted == null) headers = headers.set('accept-ranges', 'bytes');
  final whole = RawResponse(status: 200, headers: headers, body: body);
  if (request.method != HttpMethod.get || accepted?.trim().toLowerCase() == 'none') return Pass(whole);
  if (!_ifRangeMatches(request.header('if-range'), etag, headers.first('last-modified'))) return Pass(whole);
  switch (RangeAsked.parse(request.header('range'), size)) {
    case WholeBody():
      return Pass(whole);
    case RangeNotInBody():
      return Pass(RawResponse(status: 416, headers: headers.set('content-range', 'bytes */$size')));
    case OneRange(:final range):
      final Checked<EncodedBody> sliced = await _slice(body, range, payload.readRange);
      return switch (sliced) {
        Fail(:final issues) => Fail(issues),
        Pass(value: final part) => Pass(
          RawResponse(
            status: 206,
            headers: headers.set('content-range', 'bytes ${range.start}-${range.end}/$size'),
            body: part,
          ),
        ),
      };
  }
}

/// Whether the `If-Range` [value] lets the range apply: it is `null`, the same strong tag as [etag], or the same
/// date as [lastModified].
bool _ifRangeMatches(String? value, EntityTag etag, String? lastModified) {
  if (value == null) return true;
  final text = value.trim();
  if (text.startsWith('"') || text.startsWith('W/')) {
    final given = EntityTag.parse(text);
    return given != null && etag.strongMatch(given);
  }
  final date = parseHttpDate(text);
  final modified = lastModified == null ? null : parseHttpDate(lastModified);
  return date != null && modified != null && date == modified;
}

/// Gives the bytes of the [range] of the [body], with the content type and the content encoding of the [body].
///
/// A body of bytes gives a part of the list. A stream gives the bytes of [read], if there is one. Else the function
/// skips the bytes of the stream before the range, and stops the stream after the range. If [read] gives the bytes,
/// nothing listens to the stream of the [body].
Future<Checked<EncodedBody>> _slice(EncodedBody body, ByteRange range, RangeReader? read) async {
  EncodedBody of(Stream<List<int>> stream) => EncodedBody.stream(
    stream,
    contentType: body.contentType,
    contentEncoding: body.contentEncoding,
    fixesMediaType: body.fixesMediaType,
    length: range.length,
  );
  if (body.bytes case final bytes?) {
    return Pass(
      EncodedBody.bytes(
        bytes.sublist(range.start, range.end + 1),
        contentType: body.contentType,
        contentEncoding: body.contentEncoding,
        fixesMediaType: body.fixesMediaType,
      ),
    );
  }
  if (read != null) {
    return switch (await read(range)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final stream) => Pass(of(stream)),
    };
  }
  return Pass(of(_skip(body.stream!, range)));
}

/// Gives the bytes of the [range] of the [source].
Stream<List<int>> _skip(Stream<List<int>> source, ByteRange range) async* {
  var offset = 0;
  await for (final chunk in source) {
    final next = offset + chunk.length;
    if (next > range.start) {
      final from = max(range.start - offset, 0);
      final to = min(range.end + 1 - offset, chunk.length);
      if (from < to) yield chunk.sublist(from, to);
    }
    offset = next;
    // The `break` cancels the stream of the body, so the source stops.
    if (offset > range.end) break;
  }
}
