import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

IssueKind _kindOf(Checked<Object?> checked) => (checked as Fail).issues.single.kind;

void main() {
  final notFound = treble.StatusFailure(response: treble.DefaultResponse(status: 404), expected: '<200>');

  test('Ok gives Pass with the same value', () async {
    expect(const treble.Ok(7).checked(service: 'catalog').valueOrNull, 7);
    expect(
      (await Future<treble.Result<String>>.value(const treble.Ok('a')).checked(service: 'catalog')).valueOrNull,
      'a',
    );
  });

  for (final (failure, type, status) in <(treble.HttpFailure, Type, int)>[
    (const treble.TimeoutFailure('slow'), UpstreamTimedOut, 504),
    (const treble.CancelledFailure(), DeadlineExceeded, 504),
    (const treble.ConnectionFailure('refused'), UpstreamFailed, 502),
    (const treble.InsecureRequestFailure(), UpstreamFailed, 502),
    (notFound, UpstreamFailed, 502),
    (const treble.DecodeFailure('not JSON'), ContractViolation, 502),
    (const treble.InvalidRequestFailure('bad URI'), Unexpected, 500),
    (const treble.BodyTooLargeFailure(10), Unexpected, 500),
    (const treble.UnexpectedFailure('oops'), Unexpected, 500),
    (const treble.AuthFailure('no token'), Unexpected, 500),
  ]) {
    test('$failure gives $type, with the status $status', () {
      final checked = treble.Err<int>(failure).checked(service: 'payments');
      expect(_kindOf(checked).runtimeType, type);
      expect((checked as Fail).issues.status, status);
    });
  }

  test('the issue of a status names the service and the status of the service', () {
    final status = _kindOf(treble.Err<int>(notFound).checked(service: 'payments')) as UpstreamFailed;
    expect((status.service, status.upstreamStatus, status.cause), ('payments', 404, notFound));
    expect(status.params, {'service': 'payments', 'upstreamStatus': 404});
  });

  test('the issue of a timeout names the service', () {
    final timeout = _kindOf(const treble.Err<int>(treble.TimeoutFailure('slow')).checked(service: 'payments'));
    expect((timeout as UpstreamTimedOut).service, 'payments');
  });

  group('the issue of a body that does not decode', () {
    const decode = treble.Err<int>(treble.DecodeFailure('not JSON'));

    test('names the service as the contract, upstream', () {
      final violation = _kindOf(decode.checked(service: 'payments')) as ContractViolation;
      expect((violation.contract, violation.direction), ('payments', Direction.upstream));
    });

    test('names the contract of the caller, if there is one', () {
      final named = _kindOf(decode.checked(service: 'payments', contract: 'OutgoingCharge')) as ContractViolation;
      expect(named.contract, 'OutgoingCharge');
    });
  });

  for (final status in [429, 503]) {
    test('$status gives UpstreamUnavailable with the wait of Retry-After, and the status 503', () {
      final failure = treble.StatusFailure(
        response: treble.DefaultResponse(status: status, headers: treble.Headers.of({'retry-after': '20'})),
        expected: '<200>',
      );
      final checked = treble.Err<int>(failure).checked(service: 'payments');
      expect(_kindOf(checked).params, {'service': 'payments', 'retryAfter': 20});
      expect((checked as Fail).issues.status, 503);
    });
  }

  test('a future that throws gives Unexpected and does not throw', () async {
    final checked = await Future<treble.Result<int>>.error(StateError('broken')).checked(service: 'payments');
    expect((_kindOf(checked) as Unexpected).error, isA<StateError>());
  });
}
