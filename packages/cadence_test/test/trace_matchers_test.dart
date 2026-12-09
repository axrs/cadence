import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';

/// The message of the failure when [item] does not match [matcher].
String mismatch(Object? item, Matcher matcher) {
  try {
    expect(item, matcher);
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('$item matches $matcher');
}

void main() {
  late MkResponse found;
  late MkResponse invalid;

  setUpAll(() async {
    found = await send(MkRequest.get('/products/prd_1'));
    invalid = await send(MkRequest.get('/products/nope'));
  });

  DecisionTrace noted(void Function(TraceRecorder recorder) notes) {
    final recorder = TraceRecorder(requestId: const RequestId('req_1'), clock: () => Duration.zero);
    notes(recorder);
    return recorder.finish(status: 200, terminalNode: .toContent);
  }

  group('visited', () {
    test('matches nodes in order, with other nodes between them', () {
      expect(found.trace, visited([.routeMatched, .fromContent, .handle, .toContent]));
      expect(found, visited([.isAuthorized, .handle]));
      expect(found.trace, visited([]));
    });

    test('nodes in a different order, or a node that the trace did not visit, do not match', () {
      expect(found.trace, isNot(visited([.handle, .fromContent])));
      expect(invalid.trace, isNot(visited([.fromContent, .handle])));
    });

    test('the message names the first node that is missing, and lists the visits', () {
      final message = mismatch(invalid.trace, visited([.fromContent, .handle]));
      expect(message, contains('a trace that visited [from_content, handle] in this order'));
      expect(message, contains('did not visit handle after the nodes before it'));
      expect(message, contains('from_content]'));
    });
  });

  group('haltedAt', () {
    test('matches the node that decided the status', () {
      expect(invalid.trace, haltedAt(.fromContent));
      expect(found, haltedAt(.toContent));
      expect(found.trace, isNot(haltedAt(.handle)));
    });

    test('the message shows the terminal node and the status', () {
      expect(mismatch(invalid.trace, haltedAt(.handle)), contains('halted at from_content with status 422'));
    });
  });

  group('hasNote', () {
    final trace = noted(
      (recorder) => recorder
        ..note('auth.reason', 'expired')
        ..note('refund.approval', 'manager')
        ..note('refund.approval', 'owner')
        ..note('cache.key', null),
    );

    for (final (name, matcher) in [
      ('its key', hasNote('auth.reason')),
      ('its key and its value', hasNote('auth.reason', 'expired')),
      ('one of the values of its key', hasNote('refund.approval', 'owner')),
      ('a matcher of its value', hasNote('refund.approval', startsWith('man'))),
      ('a null value', hasNote('cache.key', isNull)),
    ]) {
      test('matches a note by $name', () {
        expect(trace, matcher);
      });
    }

    test('does not match a note with another value', () {
      expect(trace, isNot(hasNote('auth.reason', 'revoked')));
    });

    test('the message shows the values of the key, or the keys of the notes', () {
      expect(mismatch(trace, hasNote('auth.reason', 'revoked')), contains('has the note auth.reason with the values'));
      expect(mismatch(trace, hasNote('auth.scope')), contains('has no note auth.scope, only the notes {auth.reason'));
      expect(mismatch(noted((_) {}), hasNote('auth.scope')), contains('has no notes'));
    });
  });

  test('a value that is not a trace or a response does not match', () {
    expect(mismatch(3, haltedAt(.handle)), contains('is not a DecisionTrace or an MkResponse'));
  });
}
