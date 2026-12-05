/// The conformance suite of the upload stores.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, setUp, tearDown, test;

import '../issue_matchers.dart';

/// An upload store in a conformance test.
abstract interface class UploadStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  UploadStore get store;

  /// Sends the [bytes] to the URL of the [ticket], as a client of the app does.
  ///
  /// A store with no real URL records that the bytes came.
  Future<void> send(UploadTicket ticket, List<int> bytes);

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// The suite checks these rules:
///
/// - `open` keeps the pending upload, and gives a ticket for its id and its size.
/// - The bytes that a client sends to the URL of the ticket are received.
/// - An unknown id and an unsafe id find nothing, and have no bytes.
/// - `save` replaces the upload.
/// - With an expected state, `save` keeps the upload only if the stored state is that state.
///
/// ```dart
/// runUploadStoreConformance('FakeUploadStore', () async => FakeUploadStoreUnderTest());
/// ```
void runUploadStoreConformance(String name, Future<UploadStoreUnderTest> Function() build) {
  group('$name upload store conformance', () {
    late UploadStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    UploadStoreUnderTest current() => underTest;

    _openTests(current);
    _findTests(current);
    _saveTests(current);
  });
}

/// Gives the store of the test that runs now.
typedef _Current = UploadStoreUnderTest Function();

/// The bytes that the suite sends. Their number is the size of each upload.
final List<int> _bytes = List.generate(30, (i) => i);

/// The upload with the [id] that the suite keeps, in the pending state.
Upload _upload(String id) => .new(
  id: UploadId(id),
  purpose: 'image',
  subject: 'ann',
  contentType: 'image/png',
  size: _bytes.length,
  createdAt: DateTime.utc(2026, 12, 9),
  expiresAt: DateTime.utc(2026, 12, 10),
);

/// Opens the upload with the [id] in the [store], or fails the test.
Future<UploadTicket> _open(UploadStore store, String id) async {
  final expiresAt = DateTime.now().toUtc().add(const Duration(minutes: 15));
  return switch (await store.open(_upload(id), expiresAt: expiresAt)) {
    Pass(:final value) => value,
    Fail(:final issues) => fail('open failed: $issues'),
  };
}

/// Describes the fields of an [upload] that a store keeps, or `none`.
String _describe(Upload? upload) => upload == null
    ? 'none'
    : [upload.id, upload.purpose, upload.subject, upload.contentType, upload.size, upload.state.name].join(' | ');

/// Checks `open` and the bytes of the ticket.
void _openTests(_Current current) {
  test('open keeps the pending upload, and gives a ticket for its id and its size', () async {
    final store = current().store;

    final ticket = await _open(store, 'upl_1');

    expect((ticket.uploadId, ticket.maxBytes), ('upl_1', _bytes.length));
    expect(_describe((await store.find(const UploadId('upl_1'))).valueOrNull), _describe(_upload('upl_1')));
    expect(await store.received(const UploadId('upl_1')), isPass(false));
  });

  test('the bytes that a client sends to the URL of the ticket are received', () async {
    final ticket = await _open(current().store, 'upl_2');

    await current().send(ticket, _bytes);

    expect(await current().store.received(const UploadId('upl_2')), isPass(true));
  });
}

/// Checks `find` and `received` for an id with no upload.
void _findTests(_Current current) {
  test('an unknown id finds nothing, and has no bytes', () async {
    final store = current().store;

    expect(await store.find(const UploadId('upl_none')), isPass(isNull));
    expect(await store.received(const UploadId('upl_none')), isPass(false));
  });

  test('an unsafe id finds nothing, and has no bytes', () async {
    final store = current().store;

    expect(await store.find(const UploadId('../records/x')), isPass(isNull));
    expect(await store.received(const UploadId('../records/x')), isPass(false));
  });
}

/// Checks `save`, with and with no expected state.
void _saveTests(_Current current) {
  test('save replaces the upload', () async {
    final store = current().store;
    await _open(store, 'upl_3');

    expect(await store.save(_upload('upl_3').withState(.ready)), isPass());

    expect((await store.find(const UploadId('upl_3'))).valueOrNull?.state, UploadState.ready);
  });

  test('save with an expected state keeps the upload only if the stored state is that state', () async {
    final store = current().store;
    final pending = _upload('upl_4');
    await _open(store, 'upl_4');

    expect(await store.save(pending.withState(.claimed), expected: .ready), isFail(hasIssue(code: 'cadence.conflict')));
    expect(await store.save(pending.withState(.ready), expected: .pending), isPass());

    expect((await store.find(const UploadId('upl_4'))).valueOrNull?.state, UploadState.ready);
  });
}
