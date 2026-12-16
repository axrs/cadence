import 'package:cadence_doc_samples/clients/upload.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

void main() {
  test('the client sends the photo and the caption as a multipart body', () async {
    final wire = MkWire()..next(MkAnswer(status: 204));
    final client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://notes.test'), wire: wire),
    );

    final result = await sendPhoto(client, (noteId: 'n1', bytes: [1, 2], filename: 'desk.jpg', caption: 'My desk'));

    expect(result.valueOrNull, isA<NoBody>());
    final query = wire.take().valueOrNull!;
    expect(query.uri.path, '/notes/n1/photo');
    expect(query.headers.first('content-type'), startsWith('multipart/form-data; boundary='));
    expect(query.text.valueOrNull, contains('name="photo"; filename="desk.jpg"\r\ncontent-type: image/jpeg'));
    expect(query.text.valueOrNull, contains('name="caption"\r\n\r\nMy desk'));
  });
}
