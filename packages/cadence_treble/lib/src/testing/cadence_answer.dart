/// Answers for treble's `MkWire` that a cadence server can give.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

/// Makes `MkAnswer` values with the shapes of a cadence server.
///
/// [of] encodes the body with the real outgoing contract. Thus a client test cannot use a body that the server
/// cannot give. [problem] makes the problem body of the server from issue kinds.
abstract final class CadenceAnswer {
  /// An answer with the [status] and the [value], encoded with the [contract] as JSON.
  ///
  /// If the contract cannot encode the value, the test fails.
  static MkAnswer of<T>(int status, Contract<T> contract, T value, {Map<String, Object> headers = const {}}) {
    final data = switch (contract.encode(value)) {
      Pass(:final value) => value,
      Fail(:final issues) => fail(
        'The contract ${contract.name} cannot encode $value: ${[for (final i in issues) i.code]}',
      ),
    };
    return MkAnswer(
      status: status,
      headers: treble.Headers.of({'content-type': 'application/json', ...headers}),
      body: utf8.encode(jsonEncode(data)),
    );
  }

  /// An answer with the [status] and the problem body of the [issues], as `application/problem+json`.
  ///
  /// The body is the body of the server: the public form of the issues, with the English messages. The codes of the
  /// framework are in the [namespace] of the API.
  static MkAnswer problem(
    int status,
    List<Issue> issues, {
    String? requestId,
    Map<String, Object> headers = const {},
    String namespace = Problem.defaultNamespace,
  }) {
    if (issues.isEmpty) fail('A problem needs at least one issue.');
    final data = Problem.toData(
      Issues.of(issues.first, issues.skip(1)),
      status: status,
      requestId: requestId,
      namespace: namespace,
    );
    return MkAnswer(
      status: status,
      headers: treble.Headers.of({'content-type': 'application/problem+json', ...headers}),
      body: utf8.encode(jsonEncode(data)),
    );
  }
}
