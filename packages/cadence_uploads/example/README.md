# Example

Claim an upload in the handler of a request of the app:

<!-- sample: ../../../documentation/samples/lib/guides/uploads.dart#claim -->
```dart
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
      UploadId(incoming.uploadId),
      deps,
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
```

The samples package of the documentation runs this code. See [Uploads](../../../documentation/guides/uploads.md).
