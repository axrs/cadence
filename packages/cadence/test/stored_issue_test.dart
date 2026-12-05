import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A kind with the params that a test gives.
final class Stocked extends DomainIssue {
  const Stocked(this.params);

  @override
  final Map<String, Object?> params;

  @override
  IssueInfo<Stocked> get descriptor => const .new('shop.stocked', status: 409);
}

EffectEnvelope envelope(String id) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'ProductCreated',
  data: {'id': id},
  eager: false,
  requestId: RequestId('req_$id'),
  endpoint: 'CreateProduct',
  recordedAt: DateTime.utc(2026, 12, 13),
);

/// The fields of each issue that a store keeps.
List<List<Object?>> fieldsOf(Issues? issues) => [
  for (final issue in issues!) [issue.code, issue.kind.status, issue.params, issue.visibility],
];

void main() {
  group('StoredIssue', () {
    test('gives each issue as a JSON object, and reads the object again', () {
      final issues = Issues.of(
        Issue(const NotFound('note', id: 'nte_1')),
        rest: [Issue(Unexpected(StateError('no route')))],
      );
      final json = StoredIssue.toJson(issues);
      expect(json, [
        {
          'code': 'cadence.not_found',
          'status': 404,
          'params': const NotFound('note', id: 'nte_1').params,
          'internal': false,
        },
        {'code': 'cadence.unexpected', 'status': 500, 'params': isA<Map<String, Object?>>(), 'internal': true},
      ]);
      final read = StoredIssue.fromJson(jsonDecode(jsonEncode(json)));
      expect(read!.map((issue) => issue.kind), everyElement(isA<StoredIssue>()));
      expect(fieldsOf(read), fieldsOf(issues));
    });

    test('changes the params into plain JSON values, and drops params that are not Data', () {
      final json = StoredIssue.toJson(
        Issues.of(
          Issue(Stocked({'at': DataTimestamp(DateTime.utc(2026, 12, 13))})),
          rest: [
            Issue(const Stocked({'shelf': Object()})),
          ],
        ),
      );
      expect(json.map((issue) => issue['params']), [
        {'at': '2026-12-13T00:00:00.000Z'},
        <String, Object?>{},
      ]);
    });

    test('reads the stored form of the earlier stores of AWS, SQL and SQLite', () {
      const stored =
          '[{"code":"cadence.not_found","status":404,"params":{"resource":"note","id":"nte_1"},"internal":false},'
          '{"code":"cadence.unexpected","status":500,"params":{},"internal":true}]';
      expect(fieldsOf(StoredIssue.fromJson(jsonDecode(stored))), [
        [
          'cadence.not_found',
          404,
          {'resource': 'note', 'id': 'nte_1'},
          Visibility.public,
        ],
        ['cadence.unexpected', 500, <String, Object?>{}, Visibility.internal],
      ]);
    });

    test('reads an object without params or visibility as a public issue without params', () {
      final read = StoredIssue.fromJson([
        {'code': 'shop.stocked', 'status': 409},
        {'code': 'shop.stocked', 'status': 409, 'params': 'text', 'internal': 'yes'},
      ]);
      expect(fieldsOf(read), [
        ['shop.stocked', 409, <String, Object?>{}, Visibility.public],
        ['shop.stocked', 409, <String, Object?>{}, Visibility.public],
      ]);
    });

    test('gives null for a value that has no issue, and skips an object that is not an issue', () {
      expect(StoredIssue.fromJson(null), isNull);
      expect(StoredIssue.fromJson('text'), isNull);
      expect(StoredIssue.fromJson(<Object?>[]), isNull);
      expect(
        StoredIssue.fromJson([
          {'code': 'shop.stocked'},
          {'status': 409},
          'text',
        ]),
        isNull,
      );
      expect(
        StoredIssue.fromJson([
          {'code': 1, 'status': 409},
          {'code': 'shop.stocked', 'status': 409},
        ])!.map((issue) => issue.code),
        ['shop.stocked'],
      );
    });
  });

  group('OutboxStore.appendEach', () {
    final duplicate = isFail(hasIssue(code: 'cadence.conflict', params: {'reason': 'duplicate_effect'}));

    test('adds each envelope in sequence', () async {
      final added = <String>[];
      final result = await OutboxStore.appendEach([envelope('a'), envelope('b')], (envelope) async {
        added.add(envelope.effectId);
        return const Pass(true);
      });
      expect(result, isPass());
      expect(added, ['a', 'b']);
    });

    test('refuses two envelopes with one effect id, and adds none', () async {
      var calls = 0;
      final result = await OutboxStore.appendEach([envelope('a'), envelope('a')], (envelope) async {
        calls++;
        return const Pass(true);
      });
      expect(result, duplicate);
      expect(calls, 0);
    });

    test('gives a duplicate if an entry is already there, and stops', () async {
      final added = <String>[];
      final result = await OutboxStore.appendEach([envelope('a'), envelope('b')], (envelope) async {
        added.add(envelope.effectId);
        return const Pass(false);
      });
      expect(result, duplicate);
      expect(added, ['a']);
    });

    test('gives the Fail of the store, and stops', () async {
      final added = <String>[];
      final result = await OutboxStore.appendEach([envelope('a'), envelope('b')], (envelope) async {
        added.add(envelope.effectId);
        return Fail(Issues.single(const Unavailable()));
      });
      expect(result, isFail(hasIssue(code: Unavailable.info.code)));
      expect(added, ['a']);
    });
  });

  group('OutboxStore.hasDuplicateIds', () {
    test('is true if two envelopes have one effect id', () {
      expect(OutboxStore.hasDuplicateIds([envelope('a'), envelope('b'), envelope('a')]), isTrue);
    });

    test('is false if each effect id is different', () {
      expect(OutboxStore.hasDuplicateIds([envelope('a'), envelope('b')]), isFalse);
    });

    test('is false for no envelopes', () {
      expect(OutboxStore.hasDuplicateIds(const []), isFalse);
    });
  });

  test('the conflict reasons of the stores keep their text', () {
    expect(
      [
        UnitOfWork.concurrentUpdate,
        JobStore.claimLost,
        OutboxStore.claimLost,
        OutboxStore.duplicateEffect,
        SessionStore.sessionExists,
        OperationStore.operationExists,
        OperationStore.operationFinished,
      ].map((kind) => kind.reason),
      [
        'concurrent_update',
        'claim_lost',
        'claim_lost',
        'duplicate_effect',
        'session_exists',
        'operation_exists',
        'operation_finished',
      ],
    );
  });
}
