/// The issue kinds of a claim of an upload.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'upload_id.dart';

/// No upload has the id, or the upload belongs to a different subject. Thus a client cannot probe the ids.
final class UploadNotFound extends DomainIssue {
  /// Makes the kind for the [uploadId].
  const UploadNotFound(this.uploadId);

  /// The public description of this kind.
  static const info = IssueInfo<UploadNotFound>('cadence.upload_not_found', status: 400);

  /// The id that the request gave.
  final UploadId uploadId;

  @override
  IssueInfo<UploadNotFound> get descriptor => info;

  @override
  Map<String, Object?> get params => {'uploadId': uploadId};
}

/// The upload is pending or rejected. A pending upload can become ready later.
final class UploadNotReady extends DomainIssue {
  /// Makes the kind for the [uploadId] in the [state].
  const UploadNotReady(this.uploadId, this.state);

  /// The public description of this kind.
  static const info = IssueInfo<UploadNotReady>('cadence.upload_not_ready', status: 409);

  /// The id of the upload.
  final UploadId uploadId;

  /// The name of the state, for example `pending`.
  final String state;

  @override
  IssueInfo<UploadNotReady> get descriptor => info;

  @override
  Map<String, Object?> get params => {'uploadId': uploadId, 'state': state};
}

/// A request claimed the upload before.
final class UploadAlreadyClaimed extends DomainIssue {
  /// Makes the kind for the [uploadId].
  const UploadAlreadyClaimed(this.uploadId);

  /// The public description of this kind.
  static const info = IssueInfo<UploadAlreadyClaimed>('cadence.upload_already_claimed', status: 409);

  /// The id of the upload.
  final UploadId uploadId;

  @override
  IssueInfo<UploadAlreadyClaimed> get descriptor => info;

  @override
  Map<String, Object?> get params => {'uploadId': uploadId};
}

/// The upload has a different purpose than the claim.
final class UploadPurposeMismatch extends DomainIssue {
  /// Makes the kind for the [expected] purpose and the purpose [received] of the upload.
  const UploadPurposeMismatch(this.expected, this.received);

  /// The public description of this kind.
  static const info = IssueInfo<UploadPurposeMismatch>('cadence.upload_purpose_mismatch', status: 400);

  /// The purpose of the claim.
  final String expected;

  /// The purpose of the upload.
  final String received;

  @override
  IssueInfo<UploadPurposeMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => {'expected': expected, 'received': received};
}
