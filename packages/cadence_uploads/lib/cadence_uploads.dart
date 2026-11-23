/// Upload tickets for cadence: the purposes, the ticket flow and the upload stores.
///
/// - [Uploads]: the routes of the ticket flow, and the claim of an upload in a request of the app.
/// - [UploadPurpose] and [UploadPurposes]: what an upload can be for.
/// - [Upload], [UploadState] and [UploadTicket]: an upload and its ticket.
/// - [UploadStore]: keeps the uploads and makes the tickets. [LocalDiskUploadStore] is the store for development.
/// - [UploadNotFound], [UploadNotReady], [UploadAlreadyClaimed] and [UploadPurposeMismatch]: the issues of a claim.
///
/// The test helpers are in `package:cadence_uploads/testing.dart`.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_uploads.dart';

export 'src/local_disk_upload_store.dart';
export 'src/upload.dart';
export 'src/upload_contracts.dart';
export 'src/upload_id.dart';
export 'src/upload_issues.dart';
export 'src/upload_purpose.dart';
export 'src/upload_store.dart';
export 'src/uploads.dart';
