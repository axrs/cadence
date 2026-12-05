/// The contracts and the endpoints of the ticket flow.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'upload.dart';
import 'upload_id.dart';
import 'upload_issues.dart';

/// The body of `POST /uploads`: what the client sends, and for what.
final class IncomingUploadRequest {
  /// Makes the request.
  const IncomingUploadRequest({required this.purpose, required this.contentType, required this.size, this.sha256});

  /// The name of the purpose, for example `product-image`.
  final String purpose;

  /// The media type of the bytes.
  final String contentType;

  /// The exact number of bytes.
  final int size;

  /// The SHA-256 of the bytes as 64 lower-case hexadecimal digits, or `null`.
  final String? sha256;

  /// The contract of the request.
  static const contract = RequestContract<IncomingUploadRequest>(
    name: 'IncomingUploadRequest',
    read: _read,
    body: .required,
  );

  static const _body = ObjectRule<IncomingUploadRequest>(_readBody);

  static Checked<IncomingUploadRequest> _read(RequestReader reader) {
    final body = reader.body(_body);
    return reader.build(() => body.value);
  }

  static Checked<IncomingUploadRequest> _readBody(ObjectReader reader) {
    final purpose = reader.required('purpose', const TextRule(minLength: 1, maxLength: 100));
    final contentType = reader.required('contentType', const TextRule(minLength: 3, maxLength: 255));
    final size = reader.required('size', const Integer(min: 1));
    final sha256 = reader.optional(
      'sha256',
      const TextRule(
        maxLength: 64,
        pattern: r'^[0-9a-f]{64}$',
        patternName: 'sha256',
        examples: ['e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'],
      ),
    );
    return reader.build(
      () => IncomingUploadRequest(
        purpose: purpose.value,
        contentType: contentType.value,
        size: size.value,
        sha256: sha256.value,
      ),
    );
  }
}

/// The contract of the path `/uploads/{uploadId}`: the id of the upload.
const uploadIdContract = RequestContract<String>(name: 'IncomingUploadId', read: _readUploadId);

Checked<String> _readUploadId(RequestReader reader) {
  final id = reader.path('uploadId', const TextRule(minLength: 1, maxLength: 100));
  return reader.build(() => id.value);
}

/// The outgoing contract of a ticket.
const outgoingUploadTicket = Contract<UploadTicket>(
  name: 'OutgoingUploadTicket',
  schema: ObjectRule(_readTicket),
  toData: _ticketData,
);

Object? _ticketData(UploadTicket ticket) => ticket.toData();

Checked<UploadTicket> _readTicket(ObjectReader reader) {
  final id = reader.required('uploadId', const TextRule());
  final url = reader.required('url', const TextRule.uri());
  final method = reader.required('method', const TextRule());
  final headers = reader.required('headers', const MapOf(TextRule()));
  final expiresAt = reader.required('expiresAt', const Timestamp());
  final maxBytes = reader.required('maxBytes', const Integer(min: 0));
  return reader.build(
    () => UploadTicket(
      uploadId: UploadId(id.value),
      url: Uri.parse(url.value),
      method: method.value,
      headers: headers.value,
      expiresAt: expiresAt.value,
      maxBytes: maxBytes.value,
    ),
  );
}

/// The outgoing contract of an upload.
const outgoingUpload = Contract<Upload>(name: 'OutgoingUpload', schema: ObjectRule(_readUpload), toData: _uploadData);

Object? _uploadData(Upload upload) => upload.toData();

/// Reads the wire form of an upload.
///
/// The wire form has no subject and no time of the ticket. A client does not need them.
Checked<Upload> _readUpload(ObjectReader reader) {
  final id = reader.required('uploadId', const TextRule());
  final purpose = reader.required('purpose', const TextRule());
  final state = reader.required('state', const Choice(UploadState.values));
  final contentType = reader.required('contentType', const TextRule());
  final size = reader.required('size', const Integer(min: 0));
  final expiresAt = reader.required('expiresAt', const Timestamp());
  final reason = reader.optional('reason', const TextRule());
  return reader.build(
    () => Upload(
      id: UploadId(id.value),
      purpose: purpose.value,
      subject: '',
      contentType: contentType.value,
      size: size.value,
      createdAt: expiresAt.value,
      expiresAt: expiresAt.value,
      state: state.value,
      reason: reason.value,
    ),
  );
}

/// `POST /uploads`: gives a ticket for a purpose.
const requestUpload = Endpoint.post(
  '/uploads',
  name: 'RequestUpload',
  incoming: IncomingUploadRequest.contract,
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'a second call gives a second ticket, and an unused ticket expires'),
  description: 'Give a ticket to upload the bytes of a file for a purpose.',
  responses: {
    201: ResponseSpec.of(outgoingUploadTicket, headers: {'location'}),
  },
  // The check of a purpose can give more kinds, for example `Forbidden`.
  issues: {FileTypeNotAllowed.info, Forbidden.info},
);

/// `GET /uploads/{uploadId}`: gives the state of an upload of the caller.
const getUpload = Endpoint.get(
  '/uploads/:uploadId',
  name: 'GetUpload',
  incoming: uploadIdContract,
  authentication: .required,
  description: 'Give the state of an upload.',
  responses: {
    200: ResponseSpec.of(outgoingUpload),
    404: ResponseSpec.problem(issues: {UploadNotFound.info}),
  },
  // A store that fails gives its own status, so a client can try again.
  issues: {UploadNotFound.info, UpstreamFailed.info, Unavailable.info},
);

/// `POST /uploads/{uploadId}/complete`: tells that the bytes are in the store.
const completeUpload = Endpoint.post(
  '/uploads/:uploadId/complete',
  name: 'CompleteUpload',
  incoming: uploadIdContract,
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'a second call gives the same state'),
  description: 'Tell that the bytes of an upload are in the store.',
  responses: {
    200: ResponseSpec.of(outgoingUpload),
    404: ResponseSpec.problem(issues: {UploadNotFound.info}),
  },
  // A store that fails gives its own status, so a client can try again.
  issues: {UploadNotFound.info, UploadNotReady.info, UpstreamFailed.info, Unavailable.info},
);
