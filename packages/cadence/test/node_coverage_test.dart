import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

/// The state of the tests of one node of the decision diagram.
sealed class Coverage {
  const Coverage();
}

/// A test file in `test/` sends requests through `MkApp` that stop at the node, or that go through the node.
final class Covered extends Coverage {
  const Covered(this.test);

  /// The name of the test file, for example `system_nodes_test.dart`.
  final String test;
}

/// The engine visits the node, but the node does not have its `MkApp` test yet. A later [piece] adds it.
final class Awaiting extends Coverage {
  const Awaiting(this.piece);
  final int piece;
}

/// The engine does not visit the node yet. The [ticket] adds the node.
final class Pending extends Coverage {
  const Pending(this.ticket);
  final String ticket;
}

/// One row for each `Node`, in the sequence of the enum.
const coverage = <Node, Coverage>{
  Node.isServiceAvailable: Covered('system_nodes_test.dart'),
  Node.isUriTooLong: Covered('system_nodes_test.dart'),
  Node.areHeadersTooLarge: Covered('system_nodes_test.dart'),
  Node.resolveVersion: Covered('resolve_version_test.dart'),
  Node.isMethodImplemented: Covered('system_nodes_test.dart'),
  Node.routeMatched: Covered('system_nodes_test.dart'),
  Node.isRateLimited: Covered('rate_limit_nodes_test.dart'),
  Node.isMethodAllowed: Covered('system_nodes_test.dart'),
  Node.hasDotSegments: Covered('dot_segments_test.dart'),
  Node.isOverloaded: Covered('load_shedding_test.dart'),
  Node.isMethodOptions: Covered('system_nodes_test.dart'),
  Node.isMethodTrace: Covered('system_nodes_test.dart'),
  Node.intercepted: Covered('system_nodes_test.dart'),
  Node.isCrossSiteWrite: Covered('cross_site_test.dart'),
  Node.isAuthorized: Covered('request_nodes_test.dart'),
  Node.isFeatureOn: Covered('feature_flags_test.dart'),
  Node.isContentTooLarge: Covered('request_nodes_test.dart'),
  Node.isContentTypeAccepted: Covered('request_nodes_test.dart'),
  Node.fromContent: Covered('request_nodes_test.dart'),
  Node.isPreconditionRequired: Covered('request_nodes_test.dart'),
  Node.isForbidden: Covered('request_nodes_test.dart'),
  Node.isPaid: Covered('request_nodes_test.dart'),
  Node.hasAccept: Covered('request_nodes_test.dart'),
  Node.acceptMatches: Covered('request_nodes_test.dart'),
  Node.checkIdempotency: Covered('idempotency_node_test.dart'),
  Node.hasAcceptLanguage: Covered('accept_language_test.dart'),
  Node.hasAcceptEncoding: Covered('compression_interceptor_test.dart'),
  Node.missing: Covered('retrieve_test.dart'),
  Node.movedPermanently: Covered('retrieve_test.dart'),
  Node.movedTemporarily: Covered('retrieve_test.dart'),
  Node.gonePermanently: Covered('retrieve_test.dart'),
  Node.hasIfMatch: Covered('preconditions_test.dart'),
  Node.hasIfUnmodifiedSince: Covered('preconditions_test.dart'),
  Node.hasIfNoneMatch: Covered('preconditions_test.dart'),
  Node.hasIfModifiedSince: Covered('preconditions_test.dart'),
  Node.handle: Covered('request_nodes_test.dart'),
  Node.handleMissing: Covered('retrieve_test.dart'),
  Node.handleFound: Covered('retrieve_test.dart'),
  Node.isDone: Covered('response_nodes_test.dart'),
  Node.seeOther: Covered('response_nodes_test.dart'),
  Node.hasMultipleChoices: Covered('response_nodes_test.dart'),
  Node.toContent: Covered('request_nodes_test.dart'),
  Node.settle: Covered('request_nodes_test.dart'),
  Node.safetyNet: Covered('request_nodes_test.dart'),
};

void main() {
  test('the table has one row for each Node, in the sequence of the enum', () {
    final missing = [
      for (final node in Node.values)
        if (!coverage.containsKey(node)) node.wireName,
    ];
    expect(missing, isEmpty, reason: 'Add a row to the coverage table for each new Node.');
    expect(coverage.keys, Node.values);
  });

  // The function `_check` declares a test for each node.
  // ignore: avoid-empty-test-groups
  group('node coverage', () {
    for (final MapEntry(key: node, value: state) in coverage.entries) {
      final name = '${node.phase.name} ${node.wireName}';
      switch (state) {
        case Covered(:final test):
          _check(name, () => expect(File('test/$test').existsSync(), isTrue, reason: 'test/$test is not there'));
        case Awaiting(:final piece):
          _check(name, null, skip: 'awaiting its MkApp test: step $piece');
        case Pending(:final ticket):
          _check(name, null, skip: ticket == 'none' ? 'pending: no ticket yet' : 'pending: $ticket');
      }
    }
  });
}

void _check(String name, void Function()? body, {String? skip}) => test(name, body ?? () {}, skip: skip);
