import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:test/test.dart';

Upload upload(String id) => Upload(
  id: id,
  purpose: 'image',
  subject: 'ann',
  contentType: 'image/png',
  size: 4,
  createdAt: DateTime.utc(2026, 12, 9),
  expiresAt: DateTime.utc(2026, 12, 10),
);

void main() {
  test('open keeps the upload and gives a ticket that is not real', () async {
    final store = MkUploadStore();
    final ticket = (await store.open(upload('upl_1'), expiresAt: DateTime.utc(2026, 12, 9, 1))).valueOrNull!;
    expect(ticket.url.host, 'uploads.mk.test');
    expect(ticket.maxBytes, 4);
    expect(await store.find('upl_1'), isPass(isNotNull));
    expect(await store.received('upl_1'), isPass(false));
  });

  test('a test drives the state of each upload', () async {
    final store = MkUploadStore()
      ..add(upload('upl_1'))
      ..add(upload('upl_2'))
      ..add(upload('upl_3'), state: UploadState.ready, received: true);
    store
      ..complete('upl_1')
      ..markReady('upl_2')
      ..reject('upl_3', 'not an image')
      ..markReady('upl_none');
    expect(await store.received('upl_1'), isPass(true));
    expect(store['upl_1']!.state, UploadState.pending);
    expect(store['upl_2']!.state, UploadState.ready);
    expect(store['upl_3']!.state, UploadState.rejected);
    expect(store['upl_3']!.reason, 'not an image');
    expect(store.uploads.keys, ['upl_1', 'upl_2', 'upl_3']);
  });
}
