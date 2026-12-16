/// The sample of an upload from the Dart client.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

// #docregion upload
/// A photo of a note, as the client sends it.
typedef NotePhoto = ({String noteId, List<int> bytes, String filename, String caption});

/// The upload of a photo. The endpoint consumes `multipart/form-data`, so the client sends a multipart body.
final uploadPhoto = Endpoint<NotePhoto>.put(
  '/notes/:noteId/photo',
  name: 'UploadNotePhoto',
  incoming: RequestContract<NotePhoto>(
    name: 'IncomingNotePhoto',
    read: (r) => Fail(Issues.single(const Malformed('client only'))),
    toRequest: (photo) => ClientRequestParts(
      path: {'noteId': photo.noteId},
      body: {
        'photo': DataFile.bytes(photo.bytes, filename: photo.filename, declaredType: 'image/jpeg'),
        'caption': photo.caption,
      },
    ),
    body: .required,
  ),
  authentication: .none,
  consumes: const {'multipart/form-data'},
  responses: const {204: ResponseSpec.empty()},
);

/// Sends the [photo] through the [client]. The file is a file part, and the caption is a text part.
Future<treble.Result<EndpointResponse>> sendPhoto(CadenceClient client, NotePhoto photo) => uploadPhoto(client, photo);
// #enddocregion upload
