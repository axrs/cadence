import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/uploads.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:test/test.dart';

Upload upload(String id) => Upload(
  id: UploadId(id),
  purpose: 'image',
  subject: 'ann',
  contentType: 'image/png',
  size: 4,
  createdAt: DateTime.utc(2026, 12, 9),
  expiresAt: DateTime.utc(2026, 12, 10),
);

/// A `FakeUploadStore` in the conformance suite. A send records that the bytes came.
final class FakeUploadStoreUnderTest implements UploadStoreUnderTest {
  @override
  final FakeUploadStore store = FakeUploadStore();

  @override
  Future<void> send(UploadTicket ticket, List<int> bytes) async => store.complete(ticket.uploadId);

  @override
  Future<void> close() async {}
}

void main() {
  runUploadStoreConformance('FakeUploadStore', () async => FakeUploadStoreUnderTest());

  test('open gives a ticket that is not real', () async {
    final store = FakeUploadStore();
    final ticket = (await store.open(upload('upl_1'), expiresAt: DateTime.utc(2026, 12, 9, 1))).valueOrNull!;
    expect(ticket.url.host, 'uploads.mk.test');
  });

  group('a test drives the state of each upload', () {
    late FakeUploadStore store;
    setUp(() {
      store = FakeUploadStore()
        ..add(upload('upl_1'))
        ..add(upload('upl_2'))
        ..add(upload('upl_3'), state: .ready, received: true);
      store
        ..complete(const UploadId('upl_1'))
        ..markReady(const UploadId('upl_2'))
        ..reject(const UploadId('upl_3'), 'not an image')
        ..markReady(const UploadId('upl_none'));
    });

    test('complete gives the bytes, and the upload stays pending', () async {
      expect(await store.received(const UploadId('upl_1')), isPass(true));
      expect(store[const UploadId('upl_1')]!.state, UploadState.pending);
    });

    test('markReady makes an upload ready, and adds no unknown upload', () {
      expect(store[const UploadId('upl_2')]!.state, UploadState.ready);
      expect(store.uploads.keys, ['upl_1', 'upl_2', 'upl_3']);
    });

    test('reject keeps the reason', () {
      expect(store[const UploadId('upl_3')]!.state, UploadState.rejected);
      expect(store[const UploadId('upl_3')]!.reason, 'not an image');
    });
  });
}
