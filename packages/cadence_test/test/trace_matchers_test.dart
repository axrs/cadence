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
    final recorder = TraceRecorder(requestId: 'req_1', clock: () => Duration.zero);
    notes(recorder);
    return recorder.finish(status: 200, terminalNode: Node.toContent);
  }

  group('visited', () {
    test('matches nodes in order, with other nodes between them', () {
      expect(found.trace, visited([Node.routeMatched, Node.fromContent, Node.handle, Node.toContent]));
      expect(found, visited([Node.isAuthorized, Node.handle]));
      expect(found.trace, visited([]));
    });

    test('nodes in a different order, or a node that the trace did not visit, do not match', () {
      expect(found.trace, isNot(visited([Node.handle, Node.fromContent])));
      expect(invalid.trace, isNot(visited([Node.fromContent, Node.handle])));
    });

    test('the message names the first node that is missing, and lists the visits', () {
      final message = mismatch(invalid.trace, visited([Node.fromContent, Node.handle]));
      expect(message, contains('a trace that visited [from_content, handle] in this order'));
      expect(message, contains('did not visit handle after the nodes before it'));
      expect(message, contains('from_content]'));
    });
  });

  group('haltedAt', () {
    test('matches the node that decided the status', () {
      expect(invalid.trace, haltedAt(Node.fromContent));
      expect(found, haltedAt(Node.toContent));
      expect(found.trace, isNot(haltedAt(Node.handle)));
    });

    test('the message shows the terminal node and the status', () {
      expect(mismatch(invalid.trace, haltedAt(Node.handle)), contains('halted at from_content with status 400'));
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

    test('matches a note by its key, and by its value if the test gives one', () {
      expect(trace, hasNote('auth.reason'));
      expect(trace, hasNote('auth.reason', 'expired'));
      expect(trace, hasNote('refund.approval', 'owner'));
      expect(trace, hasNote('refund.approval', startsWith('man')));
      expect(trace, hasNote('cache.key', isNull));
      expect(trace, isNot(hasNote('auth.reason', 'revoked')));
    });

    test('the message shows the values of the key, or the keys of the notes', () {
      expect(mismatch(trace, hasNote('auth.reason', 'revoked')), contains('has the note auth.reason with the values'));
      expect(mismatch(trace, hasNote('auth.scope')), contains('has no note auth.scope, only the notes {auth.reason'));
      expect(mismatch(noted((_) {}), hasNote('auth.scope')), contains('has no notes'));
    });
  });

  test('a value that is not a trace or a response does not match', () {
    expect(mismatch(3, haltedAt(Node.handle)), contains('is not a DecisionTrace or an MkResponse'));
  });
}
