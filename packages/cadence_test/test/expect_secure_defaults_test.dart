import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

Checked<String> _readNote(RequestReader r) {
  final body = r.body(
    ObjectRule((f) {
      final text = f.required('text', const TextRule());
      return f.build(() => text.value);
    }),
  );
  return r.build(() => body.value);
}

const _note = Contract<String>(name: 'OutgoingNote', schema: TextRule(), toData: _same);

Object? _same(String text) => text;

const _getNote = Endpoint<String>.get(
  '/notes/:id',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
  authentication: .required,
  responses: {200: ResponseSpec.of(_note)},
);

const _saveNote = Endpoint<String>.post(
  '/notes',
  name: 'SaveNote',
  incoming: RequestContract<String>(name: 'IncomingSaveNote', read: _readNote, body: .required),
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {200: ResponseSpec.of(_note)},
);

const _publicNote = Endpoint<String>.get(
  '/public/:id',
  name: 'GetPublicNote',
  incoming: RequestContract<String>(name: 'IncomingGetPublicNote', read: _readId),
  authentication: .none,
  responses: {200: ResponseSpec.of(_note)},
);

/// Gives `200` with the incoming text. If [cache] is set, the reply has it as `Cache-Control`.
final class _NoteHandler extends ActionHandler<String> {
  const _NoteHandler({this.cache});

  final String? cache;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.ok(_note.of(incoming), headers: Headers.of({'cache-control': ?cache}));
}

/// Adds `Server` to each response.
final class _AddServer<R> implements Interceptor<R> {
  const _AddServer();

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final response = await next(exchange);
    return RawResponse(
      status: response.status,
      headers: response.headers.add('server', 'cadence-test'),
      body: response.body,
    );
  }
}

const _cors = Cors.allow(origins: {'https://app.example'});

MkApp<String> _app({
  SecurityPolicy security = const SecurityPolicy.strict(cors: _cors),
  String? cache,
  List<Interceptor<String>> interceptors = const [],
}) => MkApp<String>(
  routes: [
    Route<String, String>.of(_getNote, (_) => _NoteHandler(cache: cache)),
    Route<String, String>.of(_saveNote, (_) => const _NoteHandler()),
  ],
  deps: 'deps',
  authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
  security: security,
  interceptors: interceptors,
);

MkApp<String> _loose() => _app(
  security: const SecurityPolicy.relaxed(
    environment: .local,
    cors: Cors.allow(origins: {'*'}),
  ),
);

MkRequest _caller(MkRequest request) => request.bearer('t');

/// The message of the failure that [check] gives.
Future<String> _failure(Future<void> Function() check) async {
  try {
    await check();
  } on TestFailure catch (failure) {
    return failure.message!;
  }
  fail('the check did not fail');
}

void main() {
  publicDocsTests();

  test('an app with the strict policy passes', () async {
    await expectSecureDefaults(_app(), authenticate: _caller);
  });

  test('the engine keeps the headers and no-store, also if an interceptor or a handler changes them', () async {
    await expectSecureDefaults(
      _app(cache: 'public, max-age=60', interceptors: const [_AddServer()]),
      authenticate: _caller,
    );
  });

  test('a relaxed policy and CORS for each origin give one failure for each rule and route', () async {
    final message = await _failure(() => expectSecureDefaults(_loose(), authenticate: _caller));
    expect(message, contains('4 failure(s)'));
    expect(message, contains('cors at GetNote: the origin https://not-allowed.invalid is not allowed'));
    expect(message, contains('internalErrors at GetNote: the 500 shows more than cadence.internal'));
    expect(message, contains('If a failure is on purpose'));
  });

  test('allow removes a failure for a route, and * removes it for each route', () async {
    final message = await _failure(
      () => expectSecureDefaults(
        _loose(),
        authenticate: _caller,
        allow: const {
          .cors: {'*'},
          .internalErrors: {'GetNote'},
        },
      ),
    );
    expect(message, contains('1 failure(s)'));
    expect(message, contains('internalErrors at SaveNote'));
    await expectSecureDefaults(
      _loose(),
      authenticate: _caller,
      allow: const {
        .cors: {'*'},
        .internalErrors: {'*'},
      },
    );
  });

  test('a route with no authentication is not checked for no-store, because no caller is authenticated', () async {
    final app = MkApp<String>(
      routes: [Route<String, String>.of(_publicNote, (_) => const _NoteHandler())],
      deps: 'deps',
      authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    );
    await expectSecureDefaults(app, authenticate: _caller);
  });

  test('with no authenticate, a body route that requires authentication is not checked for limits', () async {
    await expectSecureDefaults(_app());
  });

  MkApp<String> open() => _app(
    security: const SecurityPolicy.strict(
      cors: _cors,
      limits: RequestLimits.standard(allowDotSegments: true),
    ),
  );

  test('RequestLimits.allowDotSegments fails dotSegments on each route', () async {
    final message = await _failure(() => expectSecureDefaults(open(), authenticate: _caller));
    expect(message, contains('4 failure(s)'));
    expect(
      message,
      contains(
        'dotSegments at GetNote: the path /notes/... gave 200 at to_content, not 400 at has_dot_segments. '
        'RequestLimits.allowDotSegments is true',
      ),
    );
    expect(message, contains('dotSegments at SaveNote: the path /notes/..%5Cx gave'));
  });

  test('allow of dotSegments removes the failures of RequestLimits.allowDotSegments', () async {
    await expectSecureDefaults(
      open(),
      authenticate: _caller,
      allow: const {
        .dotSegments: {'*'},
      },
    );
  });

  test('a route with Route.allowDotSegments is not checked for dotSegments', () async {
    final app = MkApp<String>(
      routes: [
        Route<String, String>.of(_publicNote, (_) => const _NoteHandler(), allowDotSegments: true),
        Route<String, String>.of(_getNote, (_) => const _NoteHandler()),
      ],
      deps: 'deps',
      authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    );
    await expectSecureDefaults(app, authenticate: _caller);
  });
}

MkApp<String> _docs({
  SecurityPolicy security = const SecurityPolicy.strict(),
  Authentication authentication = .none,
}) {
  final api = [Route<Object?, String>.of(_publicNote, (_) => const _NoteHandler())];
  return MkApp<String>(
    routes: [
      ...api,
      ...openApiRoutes(
        api,
        title: 'notes',
        authentication: authentication,
        ui: const OpenApiUi.redoc('https://cdn.example/redoc.js'),
      ),
    ],
    deps: 'deps',
    authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    security: security,
  );
}

void publicDocsTests() {
  test(
    'in production, a public OpenAPI document and its page fail publicDocs, and the HTML page keeps headers',
    () async {
      final message = await _failure(() => expectSecureDefaults(_docs()));
      expect(message, contains('2 failure(s)'));
      expect(message, contains('publicDocs at GetOpenApiDocument: each caller can read the OpenAPI document'));
      expect(message, contains('publicDocs at GetOpenApiViewer'));
      expect(message, isNot(contains('headers at')));
    },
  );

  test('allow, an authentication, or a local environment passes publicDocs', () async {
    await expectSecureDefaults(
      _docs(),
      allow: const {
        .publicDocs: {openApiDocumentEndpoint, openApiViewerEndpoint},
      },
    );
    await expectSecureDefaults(_docs(authentication: .required), authenticate: _caller);
    await expectSecureDefaults(
      _docs(security: const SecurityPolicy.relaxed(environment: .local)),
      allow: const {
        .internalErrors: {'*'},
      },
    );
  });
}
