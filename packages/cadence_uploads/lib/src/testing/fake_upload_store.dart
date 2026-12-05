/// An upload store in memory, for tests.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../upload.dart';
import '../upload_id.dart';
import '../upload_store.dart';

/// An `UploadStore` in memory. A test drives the state of each upload.
///
/// - [complete] tells that the bytes of an upload came. Then `POST /uploads/{uploadId}/complete` makes it ready.
/// - [markReady] makes an upload ready at once, for a test of a claim.
/// - [reject] makes an upload rejected, as the check of the app does.
///
/// ```dart
/// final store = FakeUploadStore();
/// store.add(Upload(…), state: UploadState.ready);
/// expect(await uploads.claim('upl_1', deps, purpose: 'image', subject: 'ann'), isPass());
/// ```
final class FakeUploadStore implements UploadStore {
  /// Makes an empty store. The URL of each ticket starts with [baseUri]. [baseUrl] is the old name of [baseUri].
  FakeUploadStore({Uri? baseUri, @Deprecated('Use baseUri. This name goes away in a later version.') Uri? baseUrl})
    : baseUri = baseUri ?? baseUrl ?? Uri.parse('https://uploads.mk.test');

  /// The start of the URL of each ticket.
  final Uri baseUri;

  /// The old name of [baseUri].
  @Deprecated('Use baseUri. This name goes away in a later version.')
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  Uri get baseUrl => baseUri;

  final _uploads = <String, Upload>{};
  final _received = <String>{};

  /// Each upload by its id.
  Map<String, Upload> get uploads => .unmodifiable(_uploads);

  /// The upload with the [uploadId], or `null`.
  Upload? operator [](UploadId uploadId) => _uploads[uploadId];

  /// Adds the [upload] with the [state]. If [received] is `true`, the store has its bytes.
  void add(Upload upload, {UploadState? state, bool received = false}) {
    _uploads[upload.id] = state == null ? upload : upload.withState(state);
    if (received) _received.add(upload.id);
  }

  /// Tells that the bytes of the upload [uploadId] came.
  void complete(UploadId uploadId) => _received.add(uploadId);

  /// Makes the upload [uploadId] ready, with its bytes. If there is no such upload, does nothing.
  void markReady(UploadId uploadId) => _set(uploadId, .ready);

  /// Makes the upload [uploadId] rejected with the [reason]. If there is no such upload, does nothing.
  void reject(UploadId uploadId, String reason) => _set(uploadId, .rejected, reason: reason);

  void _set(UploadId uploadId, UploadState state, {String? reason}) {
    final upload = _uploads[uploadId];
    if (upload == null) return;
    _uploads[uploadId] = upload.withState(state, reason: reason);
    _received.add(uploadId);
  }

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) async {
    _uploads[upload.id] = upload;
    return Pass(
      UploadTicket(
        uploadId: upload.id,
        url: baseUri.replace(path: '/pending/${upload.id}'),
        headers: {'content-type': upload.contentType},
        expiresAt: expiresAt,
        maxBytes: upload.size,
      ),
    );
  }

  @override
  Future<Checked<Upload?>> find(UploadId uploadId) async => Pass(_uploads[uploadId]);

  @override
  Future<Checked<bool>> received(UploadId uploadId) async => Pass(_received.contains(uploadId));

  @override
  Future<Checked<void>> save(Upload upload, {UploadState? expected}) async {
    if (expected != null && _uploads[upload.id]?.state != expected) {
      return Fail(Issues.single(const Conflict(reason: 'upload_state')));
    }
    _uploads[upload.id] = upload;
    return Checked.ok;
  }
}
