import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class Money {
  const Money(this.amount);
  final int amount;

  static const contract = Contract<Money>(name: 'Money', schema: ObjectRule(_read), toData: _toData);

  static Checked<Money> _read(ObjectReader f) {
    final amount = f.required('amount', const Integer(min: 0));
    return f.build(() => Money(amount()));
  }

  static Object? _toData(Money m) => {'amount': m.amount};
}

Respond respond(Reply reply) => reply as Respond;

void main() {
  group('Payload', () {
    test('contract.of gives a Contracted payload with the value and the contract', () {
      final payload = Money.contract.of(const Money(5));
      expect(payload.value.amount, 5);
      expect(payload.contract, same(Money.contract));
      expect(payload.toString(), 'Contracted(Money)');
    });

    test('the empty payload is one constant', () {
      expect(Payload.empty, same(const EmptyPayload()));
    });

    test('a raw payload keeps the body', () {
      const body = EncodedBody.bytes([1, 2], contentType: 'image/png');
      expect(const RawPayload(body).body, same(body));
      expect(const RawPayload(body).toString(), 'RawPayload(image/png)');
    });
  });

  group('Reply', () {
    final payload = Money.contract.of(const Money(5));
    final location = Uri.parse('/products/prd_1');

    test('ok is 200 with the payload and the headers', () {
      final reply = respond(Reply.ok(payload, headers: const Headers.empty().add('x-a', '1')));
      expect((reply.status, reply.payload), (200, payload));
      expect(reply.headers.first('x-a'), '1');
    });

    test('created is 201 with the location', () {
      final reply = respond(Reply.created(payload, location: location));
      expect(reply.status, 201);
      expect(reply.headers.first('location'), '/products/prd_1');
    });

    test('created replaces a location in the headers', () {
      final headers = const Headers.empty().add('location', '/old');
      final reply = respond(Reply.created(payload, location: location, headers: headers));
      expect(reply.headers.values('location'), ['/products/prd_1']);
    });

    test('accepted with no arguments is 202 with no body and no location', () {
      final reply = respond(Reply.accepted());
      expect((reply.status, reply.payload), (202, Payload.empty));
      expect(reply.headers.isEmpty, isTrue);
    });

    test('accepted with a monitor gives the location', () {
      final reply = respond(Reply.accepted(payload: payload, monitor: location));
      expect((reply.status, reply.payload), (202, payload));
      expect(reply.headers.first('location'), '/products/prd_1');
    });

    test('noContent, seeOther and multipleChoices', () {
      expect(respond(const Reply.noContent()).status, 204);
      expect(respond(const Reply.noContent()).payload, Payload.empty);
      final seeOther = respond(Reply.seeOther(location));
      expect((seeOther.status, seeOther.payload), (303, Payload.empty));
      expect(seeOther.headers.first('location'), '/products/prd_1');
      expect(respond(Reply.multipleChoices(payload)).status, 300);
    });

    test('reject keeps the issues, and the status comes from the issues', () {
      final issues = Issues.single(const NotFound('product'));
      final reply = Reply.reject(issues) as Reject;
      expect(reply.issues, same(issues));
      expect(reply.status, isNull);
      expect(reply.toString(), 'Reject(404, cadence.not_found)');
    });

    test('reject can give its own status', () {
      final reply = Reply.reject(Issues.single(const NotFound('product')), status: 410) as Reject;
      expect(reply.status, 410);
    });

    test('fail makes one issue with the arguments', () {
      final reply = Reply.fail(const Required(), at: IssuePath.body / 'name', source: IssueSource.body) as Reject;
      final issue = reply.issues.single;
      expect((issue.code, issue.at, issue.source), ('cadence.required', IssuePath.body / 'name', IssueSource.body));
    });

    test('from gives the reply of onPass for a Pass, and a Reject for a Fail', () {
      final pass = Reply.from(const Pass(Money(5)), (m) => Reply.ok(Money.contract.of(m)));
      expect(respond(pass).status, 200);
      final issues = Issues.single(const NotFound('product'));
      final fail = Reply.from(Fail<Money>(issues), (m) => Reply.ok(Money.contract.of(m)));
      expect((fail as Reject).issues, same(issues));
    });

    test('a switch on a reply is exhaustive', () {
      String describe(Reply reply) => switch (reply) {
        Respond(:final status) => 'respond $status',
        Reject() => 'reject',
      };
      expect(describe(const Reply.noContent()), 'respond 204');
      expect(describe(Reply.fail(const NotFound('product'))), 'reject');
    });
  });
}
