import 'dart:convert';

import 'package:cadence/cadence.dart' hide Headers;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart' hide allAnswersUsed;
import 'package:treble/treble.dart' as treble;

import 'support/products.dart';

/// The incoming value of `CreateProduct`: a name in the body.
final class IncomingCreate {
  const IncomingCreate(this.name);
  final String name;

  static const _body = ObjectRule<IncomingCreate>(_readBody);

  static Checked<IncomingCreate> _readBody(ObjectReader f) {
    final name = f.required('name', const TextRule(minLength: 1));
    return f.build(() => IncomingCreate(name.value));
  }

  static Checked<IncomingCreate> _read(RequestReader r) {
    final body = r.body(_body);
    return r.build(() => body.value);
  }

  static ClientRequestParts _toRequest(IncomingCreate v) => ClientRequestParts(body: {'name': v.name});

  static const contract = RequestContract<IncomingCreate>(
    name: 'IncomingCreate',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );
}

/// The subject of an idempotency key: one shop for each test.
String _shop(RequestParts parts) => 'shop_1';

const _create = Endpoint<IncomingCreate>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingCreate.contract,
  authentication: .none,
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location'}),
  },
  idempotency: Idempotency.required(scope: IdempotencyScope.by(_shop, name: 'shop')),
);

final class _Get extends ActionHandler<IncomingProduct> {
  const _Get(this.names);
  final Map<String, String> names;

  @override
  Future<Reply> handle(IncomingProduct incoming, RequestContext ctx) async => switch (names[incoming.id]) {
    final name? => Reply.ok(OutgoingProduct.contract.of(OutgoingProduct(incoming.id, name))),
    null => Reply.reject(Issues.single(NotFound('product', id: incoming.id))),
  };
}

final class _Create extends ActionHandler<IncomingCreate> {
  const _Create(this.names);
  final Map<String, String> names;

  @override
  Future<Reply> handle(IncomingCreate incoming, RequestContext ctx) async {
    final id = 'prd_${names.length + 1}';
    names[id] = incoming.name;
    return Reply.created(
      OutgoingProduct.contract.of(OutgoingProduct(id, incoming.name)),
      location: Uri.parse('/products/$id'),
    );
  }
}

/// The messages of the socket of the test: text in each direction.
const _texts = SocketMessages<String, String>(
  incoming: Contract<String>(name: 'Text', schema: TextRule(), toData: _same),
  outgoing: Contract<String>(name: 'Text', schema: TextRule(), toData: _same),
);

Object? _same(String text) => text;

Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

const _live = Endpoint<int>.socket(
  '/live',
  name: 'Live',
  incoming: RequestContract<int>(name: 'IncomingLive', read: _readNothing),
  messages: _texts,
  authentication: .none,
);

/// A socket that keeps each message and sends nothing.
final class _Live extends SocketHandler<int, String, String> {
  const _Live();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(int incoming, RequestContext ctx) async => const Pass({});

  @override
  Future<Checked<void>> onMessage(String message, SocketContext ctx) async => Checked.ok;
}

void main() {
  late Map<String, String> names;
  late MkApp<Map<String, String>> app;
  late CadenceClient client;

  setUp(() {
    names = {'prd_1': 'Lamp'};
    app = MkApp(
      routes: [
        const Route<IncomingProduct, Map<String, String>>.of(getProduct, _Get.new),
        const Route<IncomingCreate, Map<String, String>>.of(_create, _Create.new),
      ],
      deps: names,
    );
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: app.wire),
    );
  });

  group('app.wire', () {
    test('the typed client reads the answer of the real handler', () async {
      final result = await getProduct(client, const IncomingProduct('prd_1'));
      final answered = result.valueOrNull! as Answered<Object?>;
      expect((answered.body as OutgoingProduct).name, 'Lamp');
      expect(answered.meta.requestId, 'req_1');
    });

    test('a problem of the engine comes back as typed issues', () async {
      final result = await getProduct(client, const IncomingProduct('prd_9'));
      final problem = result.valueOrNull! as ProblemResponse;
      expect(problem.status, 404);
      expect(problem.issues.firstOf<NotFound>()?.id, 'prd_9');
      expect(problem.meta.requestId, startsWith('req_'));
    });

    test('a write sends its body and a generated key, and a retry with the key replays the answer', () async {
      const key = 'key-0123456789abcdef';
      final first = await _create(client, const IncomingCreate('Desk'), idempotencyKey: key);
      final again = await _create(client, const IncomingCreate('Desk'), idempotencyKey: key);
      final created = first.valueOrNull! as Answered<Object?>;
      final replayed = again.valueOrNull! as Answered<Object?>;
      expect(created.meta.location, Uri.parse('https://shop.test/products/prd_2'));
      expect((created.meta.replayed, replayed.meta.replayed), (false, true));
      expect((replayed.body as OutgoingProduct).id, 'prd_2');
      expect(names, hasLength(2), reason: 'the handler ran one time');

      final generated = await _create(client, const IncomingCreate('Chair'));
      expect((generated.valueOrNull! as Answered<Object?>).status, 201);
    });

    test('an incoming value that the server refuses gives the issues at their pointers', () async {
      final result = await _create(client, const IncomingCreate(''));
      final problem = result.valueOrNull! as ProblemResponse;
      expect(problem.status, 422);
      expect(problem.issues.byField().keys, ['/body/name']);
      expect(problem.issues.firstOf<TooSmall>()?.bound.limit, 1);
    });
  });

  group('CadenceAnswer', () {
    late MkWire wire;

    setUp(() {
      wire = MkWire();
      client = CadenceClient(
        api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
        retry: const ClientRetry.none(),
      );
    });

    test('of encodes the body with the real contract', () async {
      wire.next(
        CadenceAnswer.of(
          200,
          OutgoingProduct.contract,
          const OutgoingProduct('prd_1', 'Lamp'),
          headers: {'etag': '"v1"'},
        ),
      );
      final answered = (await getProduct(client, const IncomingProduct('prd_1'))).valueOrNull! as Answered<Object?>;
      expect(((answered.body as OutgoingProduct).name, answered.meta.etag), ('Lamp', '"v1"'));
      expect(wire, allAnswersUsed);
    });

    test('of writes a timestamp, bytes and a decimal as text, as the server does', () {
      final answer = CadenceAnswer.of(200, _Sale.contract, const _Sale());
      expect(jsonDecode(utf8.decode(answer.body)), {
        'soldAt': '2026-12-13T09:30:00.000Z',
        'receipt': 'AQID',
        'price': '19.99',
      });
    });

    test('problem gives the body of the server, and the catalog gives the kinds back', () async {
      wire.next(
        CadenceAnswer.problem(409, [
          Issue(const Conflict(reason: 'sku_taken'), at: IssuePath.body / 'sku'),
        ], requestId: 'req_7'),
      );
      final problem = (await getProduct(client, const IncomingProduct('prd_1'))).valueOrNull! as ProblemResponse;
      expect((problem.status, problem.meta.requestId), (409, 'req_7'));
      expect(
        problem.issues.at('/body/sku').single.kind,
        isA<Conflict>().having((k) => k.reason, 'reason', 'sku_taken'),
      );
      expect(problem.data!['issues'], [containsPair('message', isA<String>())]);
    });

    test(
      'problem in a namespace gives the codes of the namespace, and a catalog of the namespace reads them',
      () async {
        client = CadenceClient(
          api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
          retry: const ClientRetry.none(),
          issues: IssueCatalog.standard(namespace: 'shop'),
        );
        wire.next(CadenceAnswer.problem(409, [Issue(const Conflict(reason: 'sku_taken'))], namespace: 'shop'));
        final problem = (await getProduct(client, const IncomingProduct('prd_1'))).valueOrNull! as ProblemResponse;
        expect(problem.data!['issues'], [containsPair('code', 'shop.conflict')]);
        expect(problem.issues.single.kind, isA<Conflict>());
      },
    );
  });

  test('the wire of MkApp.of serves the HTTP routes of an app with a socket endpoint', () async {
    final built = App.build<Map<String, String>, Map<String, String>>(
      routes: [
        const Route<IncomingProduct, Map<String, String>>.of(getProduct, _Get.new),
        Route.of(_live, (_) => const _Live()),
      ],
      root: names,
      sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
    );
    final socketApp = MkApp.of(built.valueOrNull!);
    final socketClient = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: socketApp.wire),
    );
    final answered = (await getProduct(socketClient, const IncomingProduct('prd_1'))).valueOrNull! as Answered<Object?>;
    expect((answered.body as OutgoingProduct).name, 'Lamp');
  });
}

/// A sale with a timestamp, bytes and a decimal.
final class _Sale {
  const _Sale();

  static const contract = Contract<_Sale>(name: 'Sale', schema: ObjectRule(_read), toData: _toData);

  static Checked<_Sale> _read(ObjectReader r) {
    r.required('soldAt', const Timestamp());
    r.required('receipt', const Bytes());
    r.required('price', const DecimalRule());
    return r.build(() => const _Sale());
  }

  static Object? _toData(_Sale sale) => {
    'soldAt': DataTimestamp(DateTime.utc(2026, 12, 13, 9, 30)),
    'receipt': DataBytes([1, 2, 3]),
    'price': DataDecimal(BigInt.from(1999), 2),
  };
}
