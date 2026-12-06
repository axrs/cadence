/// An upload and its ticket.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'upload_id.dart';

/// The state of an upload.
enum UploadState {
  /// The ticket is open, or the app did not accept the bytes yet. A pending upload cannot be claimed.
  pending,

  /// The bytes are complete and accepted. The upload can be claimed.
  ready,

  /// The app rejected the bytes. The upload cannot be claimed.
  rejected,

  /// A request claimed the upload. It cannot be claimed again.
  claimed,
}

/// An upload: what the client said that it sends, who sends it, and its state.
final class Upload {
  /// Makes the upload.
  const Upload({
    required this.id,
    required this.purpose,
    required this.subject,
    required this.contentType,
    required this.size,
    required this.createdAt,
    required this.expiresAt,
    this.sha256,
    this.state = UploadState.pending,
    this.reason,
  });

  /// The id, for example `upl_` and 24 hexadecimal digits.
  final UploadId id;

  /// The name of the purpose, for example `product-image`.
  final String purpose;

  /// The subject of the identity that asked for the ticket. Only this subject can see or claim the upload.
  final String subject;

  /// The media type that the ticket fixes.
  final String contentType;

  /// The exact number of bytes that the ticket fixes.
  final int size;

  /// The SHA-256 of the bytes as lower-case hexadecimal digits, or `null` if the client did not give it.
  final String? sha256;

  /// The time of the ticket.
  final DateTime createdAt;

  /// The time after which an upload that is not claimed expires.
  final DateTime expiresAt;

  /// The state.
  final UploadState state;

  /// The reason of a rejection, or `null`.
  final String? reason;

  /// Gives a copy of this upload with the [state] and the [reason].
  Upload withState(UploadState state, {String? reason}) => .new(
    id: id,
    purpose: purpose,
    subject: subject,
    contentType: contentType,
    size: size,
    sha256: sha256,
    createdAt: createdAt,
    expiresAt: expiresAt,
    state: state,
    reason: reason,
  );

  /// The upload as Data, as `GET /uploads/{uploadId}` gives it.
  Map<String, Object?> toData() => {
    'uploadId': id,
    'purpose': purpose,
    'state': state.name,
    'contentType': contentType,
    'size': size,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'reason': ?reason,
  };
}

/// The record of an [Upload] in a store, as JSON.
///
/// The record is the `toData` of the upload, with the subject, the time of creation and the SHA-256.
abstract final class UploadJson {
  /// Gives the record of the [upload]. [fromRecord] reads it again.
  static Map<String, Object?> toRecord(Upload upload) => {
    ...upload.toData(),
    'subject': upload.subject,
    'createdAt': upload.createdAt.toUtc().toIso8601String(),
    'sha256': ?upload.sha256,
  };

  /// Reads a record that [toRecord] gave.
  ///
  /// If the record has a different shape, gives a `Fail` with `Unexpected`. This method does not throw.
  static Checked<Upload> fromRecord(Map<String, Object?> data) {
    try {
      return Pass(_read(data));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }
}

/// Reads the fields of a record.
///
/// If a field is not correct, throws a `FormatException`. `UploadJson.fromRecord` changes it to a `Fail`.
Upload _read(Map<String, Object?> data) => .new(
  id: UploadId(_field<String>('uploadId', data)),
  purpose: _field<String>('purpose', data),
  subject: _field<String>('subject', data),
  contentType: _field<String>('contentType', data),
  size: _field<int>('size', data),
  sha256: _field<String?>('sha256', data),
  createdAt: DateTime.parse(_field<String>('createdAt', data)),
  expiresAt: DateTime.parse(_field<String>('expiresAt', data)),
  state: UploadState.values.byName(_field<String>('state', data)),
  reason: _field<String?>('reason', data),
);

/// Gives the value of the [key] of the record [data] as a [T].
///
/// If the value is not a [T], throws a `FormatException`. `UploadJson.fromRecord` changes it to a `Fail`.
T _field<T>(String key, Map<String, Object?> data) => switch (data[key]) {
  final T value => value,
  _ => throw FormatException('The record of the upload has no $T at $key.'),
};

/// What the client needs to send the bytes of an upload: a URL, a method and the headers.
final class UploadTicket {
  /// Makes the ticket.
  const UploadTicket({
    required this.uploadId,
    required this.url,
    required this.expiresAt,
    required this.maxBytes,
    this.method = 'PUT',
    this.headers = const {},
  });

  /// The id of the upload.
  final UploadId uploadId;

  /// The URL that takes the bytes. It fixes the upload and expires at [expiresAt].
  final Uri url;

  /// The HTTP method of the request with the bytes.
  final String method;

  /// The headers that the request with the bytes must have.
  final Map<String, String> headers;

  /// The time after which the [url] does not take the bytes.
  final DateTime expiresAt;

  /// The number of bytes that the URL takes.
  final int maxBytes;

  /// The ticket as Data, as `POST /uploads` gives it.
  Map<String, Object?> toData() => {
    'uploadId': uploadId,
    'url': '$url',
    'method': method,
    'headers': headers,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'maxBytes': maxBytes,
  };
}
