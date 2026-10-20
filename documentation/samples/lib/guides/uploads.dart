/// The samples of the guide to uploads and upload tickets.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

/// The dependencies: the upload store, and the avatar of each user by subject.
typedef ProfileDeps = ({UploadStore uploads, Map<String, String> avatars});

// #docregion purposes
/// The purposes of the uploads. A purpose says which files a client can upload, and how large.
const purposes = UploadPurposes({
  'avatar': UploadPurpose(types: {'image/png', 'image/jpeg'}, maxBytes: 2 * 1024 * 1024),
  // The app checks the content of a held upload, then calls `uploads.accept` or `uploads.reject`.
  'evidence': UploadPurpose(types: {'image/*', 'application/pdf'}, maxBytes: 10 * 1024 * 1024, hold: true),
});

/// The ticket flow: `POST /uploads`, `GET /uploads/:uploadId` and `POST /uploads/:uploadId/complete`.
final uploads = Uploads<ProfileDeps>(store: (deps) => deps.uploads, purposes: purposes);
// #enddocregion purposes

/// A request that names an upload.
typedef IncomingSetAvatar = ({String uploadId});

Checked<IncomingSetAvatar> _readSetAvatar(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingSetAvatar>(_setAvatar));
  return r.build(() => body());
}

Checked<IncomingSetAvatar> _setAvatar(ObjectReader f) {
  final uploadId = f.required('uploadId', const TextRule(minLength: 1, maxLength: 100));
  return f.build(() => (uploadId: uploadId()));
}

/// `POST /me/avatar`: uses a ready upload as the avatar of the caller.
const setAvatar = Endpoint<IncomingSetAvatar>.post(
  '/me/avatar',
  name: 'SetAvatar',
  incoming: RequestContract(name: 'IncomingSetAvatar', read: _readSetAvatar, body: BodyRule.required),
  authentication: Authentication.required,
  idempotency: Idempotency.notApplicable(reason: 'a second claim of the upload gives 409'),
  responses: {204: ResponseSpec.empty()},
  issues: {UploadNotFound.info, UploadNotReady.info, UploadAlreadyClaimed.info, UploadPurposeMismatch.info},
);

// #docregion claim
/// Claims the upload for the avatar. The claim checks the owner, the state and the purpose of the upload.
final class SetAvatarHandler extends ActionHandler<IncomingSetAvatar> {
  /// Makes the handler.
  const SetAvatarHandler(this.deps);

  /// The dependencies of the request.
  final ProfileDeps deps;

  @override
  Future<Reply> handle(IncomingSetAvatar incoming, RequestContext ctx) async {
    final subject = ctx.identity!.subject;
    final claimed = await uploads.claim(
      deps,
      incoming.uploadId,
      purpose: 'avatar',
      subject: subject,
      at: IssuePath.body / 'uploadId',
    );
    return Reply.from(claimed, (upload) {
      deps.avatars[subject] = upload.id;
      return const Reply.noContent();
    });
  }
}
// #enddocregion claim

/// The routes of the profile, with the routes of the ticket flow.
final profileRoutes = <Route<Object?, ProfileDeps>>[
  ...uploads.routes,
  const Route<IncomingSetAvatar, ProfileDeps>.of(setAvatar, SetAvatarHandler.new),
];

// #docregion local
/// Makes the upload store of a server with no cloud storage, in the directory that the operator chooses.
///
/// The store makes the directory. Only the user of the process can open its files. The [secret] signs the URLs
/// of the tickets: give 32 random bytes or more.
Future<Checked<LocalDiskUploadStore>> localUploads(Map<String, String> environment, List<int> secret) =>
    LocalDiskUploadStore.create(
      directory: environment['PROFILE_UPLOAD_DIR'] ?? '.cadence/uploads',
      secret: secret,
      baseUrl: Uri.parse(environment['PUBLIC_URL'] ?? 'http://localhost:8080'),
    );
// #enddocregion local
