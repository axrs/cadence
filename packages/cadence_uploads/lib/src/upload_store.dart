/// The interface of an upload store.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'upload.dart';
import 'upload_id.dart';

/// Keeps the uploads and their bytes, and makes the tickets.
///
/// A store keeps each `Upload` by its id. The bytes go to the store through the URL of the ticket, not through the
/// app. No method throws: a failure is a `Fail`, for example with `Unavailable`.
abstract interface class UploadStore {
  /// Keeps the new pending [upload], and gives its ticket. The URL of the ticket expires at [expiresAt].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt});

  /// Gives the upload with the [uploadId], or `null` if there is none.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<Upload?>> find(UploadId uploadId);

  /// Gives whether all bytes of the upload [uploadId] are in the store, and agree with the ticket.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<bool>> received(UploadId uploadId);

  /// Keeps the [upload] in place of the upload with the same id, for example with a new state.
  ///
  /// If [expected] is not `null`, the store keeps the [upload] only if the stored upload has the state [expected].
  /// Else it gives a `Fail` with `Conflict`. The check and the write are one step, so two requests at the same time
  /// cannot both change the same state.
  Future<Checked<void>> save(Upload upload, {UploadState? expected});
}
