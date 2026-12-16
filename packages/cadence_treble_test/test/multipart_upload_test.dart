import 'package:cadence/cadence.dart' hide Headers;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

/// An avatar that a client sends, and that the app reads: an image file, a text and a list of tags.
typedef _Avatar = ({DataFile image, String alt, List<String> tags});

/// What the app reads from the body of an avatar.
typedef _Read = ({UploadedFile image, String alt, List<String> tags});

Checked<_Read> _readBody(ObjectReader f) {
  final image = f.required('image', const FileUpload(maxBytes: 1 << 20, types: {'image/png'}));
  final alt = f.required('alt', const TextRule(maxLength: 200));
  final tags = f.required('tags', const Many(TextRule(maxLength: 20), maxItems: 5));
  return f.build(() => (image: image.value, alt: alt.value, tags: tags.value));
}

/// The body of an avatar, as the client sends it.
ClientRequestParts _toRequest(_Avatar value) => ClientRequestParts(
  body: {'image': value.image, 'alt': value.alt, 'tags': value.tags},
);

/// The upload of an avatar. The client reads it as an `_Avatar`; the app reads it as a `_Read`.
final _upload = Endpoint<_Avatar>(
  name: 'UploadAvatar',
  method: HttpMethod.put,
  path: '/staff/me/avatar',
  incoming: RequestContract<_Avatar>(
    name: 'IncomingUploadAvatar',
    read: (r) => Fail(Issues.single(const Malformed('client only'))),
    toRequest: _toRequest,
    body: .required,
  ),
  authentication: .none,
  consumes: const {'multipart/form-data'},
  responses: const {204: ResponseSpec.empty()},
);

/// The same upload, as the app serves it.
const _served = Endpoint<_Read>(
  name: 'UploadAvatar',
  method: HttpMethod.put,
  path: '/staff/me/avatar',
  incoming: RequestContract<_Read>(name: 'IncomingUploadAvatar', read: _read, body: .required),
  authentication: .none,
  consumes: {'multipart/form-data'},
  responses: {204: ResponseSpec.empty()},
);

Checked<_Read> _read(RequestReader r) {
  final body = r.body(const ObjectRule(_readBody));
  return r.build(() => body.value);
}

/// Adds each avatar to the log, and gives a 204.
final class _Upload extends ActionHandler<_Read> {
  _Upload(this.log);

  final List<_Read> log;

  @override
  Future<Reply> handle(_Read incoming, RequestContext ctx) async {
    log.add(incoming);
    return const Reply.noContent();
  }
}

void main() {
  test('the client sends a file and fields as multipart, and the app reads the same values', () async {
    final log = <_Read>[];
    final app = MkApp<List<_Read>>(
      routes: const [Route<_Read, List<_Read>>.of(_served, _Upload.new)],
      deps: log,
      codecs: CodecRegistry(const [JsonCodec(), MultipartCodec()], fallback: const JsonCodec()),
    );
    final client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: app.wire),
    );
    final png = MkFile.png(width: 4, height: 4, filename: 'me.png');

    final result = await _upload(client, (
      image: DataFile.bytes(png.bytes, filename: png.filename, declaredType: png.type),
      alt: 'Me',
      tags: ['staff', 'admin'],
    ));

    expect(result.valueOrNull, isA<NoBody>());
    final (:image, :alt, :tags) = log.single;
    expect(
      [image.filename, image.declaredType, image.sniffedType, image.bytes],
      [
        'me.png',
        'image/png',
        'image/png',
        png.bytes,
      ],
    );
    expect(
      [alt, tags],
      [
        'Me',
        ['staff', 'admin'],
      ],
    );
  });
}
