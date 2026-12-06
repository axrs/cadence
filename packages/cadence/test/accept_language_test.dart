import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The German messages of the test. Only the title of `422` and the message of `Required` are German.
final class GermanMessages extends EnglishIssueMessages {
  const GermanMessages();

  @override
  String message(Issue issue) => issue.kind is Required ? 'Erforderlich' : super.message(issue);

  @override
  String title(int status) => status == 422 ? 'Die Anfrage kann nicht verarbeitet werden' : super.title(status);
}

Checked<String> readTitle(RequestReader r) {
  final body = r.body(
    ObjectRule((f) {
      final title = f.required('title', const TextRule());
      return f.build(() => title.value);
    }),
  );
  return r.build(() => body.value);
}

/// Answers `204`.
final class SaveHandler extends ActionHandler<String> {
  const SaveHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

App<String, String> app({Map<String, IssueMessages> languages = const {'de': GermanMessages()}}) =>
    App.build<String, String>(
      routes: [
        Route.of(
          const Endpoint<String>.post(
            '/notes',
            name: 'SaveNote',
            incoming: RequestContract<String>(name: 'IncomingSaveNote', read: readTitle, body: .required),
            authentication: .none,
            idempotency: Idempotency.notApplicable(reason: 'a test'),
            responses: {204: ResponseSpec.empty()},
          ),
          (_) => const SaveHandler(),
        ),
      ],
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      languages: Languages(others: languages),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;

Future<Handled> send({String? language, Object body = const {}, String path = '/notes', App<String, String>? to}) =>
    (to ?? app()).handle(
      RawRequest(
        method: HttpMethod.post,
        uri: Uri.parse(path),
        headers: Headers.of({'content-type': 'application/json', 'accept-language': ?language}),
        body: RequestBody.bytes(utf8.encode(jsonEncode(body))),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
    );

Map<String, Object?> problem(Handled handled) =>
    jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map<String, Object?>;

String message(Handled handled) => ((problem(handled)['issues']! as List).single as Map)['message']! as String;

void main() {
  group('chooseLanguage', () {
    const available = ['en', 'de', 'pt-BR'];

    test('chooses by quality, then by the order of the header', () {
      expect(chooseLanguage(available, 'en;q=0.5, de'), 'de');
      expect(chooseLanguage(available, 'de, en'), 'de');
      expect(chooseLanguage(available, 'fr, en;q=0.1'), 'en');
    });

    test('shortens a range, and a language range takes the first tag of the language', () {
      expect(chooseLanguage(available, 'de-CH'), 'de');
      expect(chooseLanguage(available, 'PT'), 'pt-BR');
      expect(chooseLanguage(available, 'pt-br'), 'pt-BR');
    });

    test('a long range is ignored', () {
      expect(chooseLanguage(['fr', 'en'], '${'a-' * 8000}a, fr'), 'fr');
    });

    test('the ranges after the first 32 are ignored', () {
      expect(chooseLanguage(['fr', 'en'], '${List.filled(32, 'xx').join(', ')}, fr'), isNull);
    });

    test('a range with the quality 0 excludes its tags, also for *', () {
      expect(chooseLanguage(['fr', 'en'], 'fr;q=0, *'), 'en');
      expect(chooseLanguage(['fr-CA', 'fr', 'de'], 'fr;q=0, *'), 'de');
      expect(chooseLanguage(['fr'], 'fr;q=0, *'), isNull);
      expect(chooseLanguage(['fr-CA', 'en'], 'fr-CA, fr;q=0'), isNull);
    });

    test('* takes the first tag, and the quality 0 is not acceptable', () {
      expect(chooseLanguage(available, 'fr, *'), 'en');
      expect(chooseLanguage(available, 'de;q=0, fr'), isNull);
    });

    test('no header, no range that agrees, and a header that is not valid give null', () {
      expect(chooseLanguage(available, null), isNull);
      expect(chooseLanguage(available, 'fr'), isNull);
      expect(chooseLanguage(available, ',;;=,'), isNull);
      expect(chooseLanguage(const [], 'de'), isNull);
    });
  });

  test('a problem uses the messages of the language of Accept-Language', () async {
    final handled = await send(language: 'de-CH, en;q=0.5');
    expect(handled.response.status, 422);
    expect(problem(handled)['title'], 'Die Anfrage kann nicht verarbeitet werden');
    expect(message(handled), 'Erforderlich');
  });

  test('a problem in a language gives Content-Language, and varies on Accept-Language', () async {
    final headers = (await send(language: 'de-CH, en;q=0.5')).response.headers;
    expect(headers.first('content-language'), 'de');
    expect(headers.values('vary'), contains('Accept-Language'));
  });

  test('a language that the app does not have gives the default messages, not a 406', () async {
    final handled = await send(language: 'fr');
    expect((handled.response.status, message(handled)), (422, 'Required'));
    expect(handled.response.headers.first('content-language'), 'en');
  });

  test('messages that throw give the English problem, with the status of the issue', () async {
    final handled = await send(
      language: 'de',
      to: app(languages: const {'de': _Throwing()}),
    );
    expect(handled.response.status, 422);
    expect(problem(handled)['title'], const EnglishIssueMessages().title(422));
    expect(message(handled), isNotEmpty);
  });

  test('a problem before the route also uses the language', () async {
    final handled = await send(language: 'de', path: '/nothing');
    expect(handled.response.status, 404);
    expect(handled.response.headers.first('content-language'), 'de');
  });

  test('a success has Vary: Accept-Language, and no Content-Language', () async {
    final handled = await send(language: 'de', body: {'title': 'Hallo'});
    expect(handled.response.status, 204);
    expect(handled.response.headers.values('vary'), contains('Accept-Language'));
    expect(handled.response.headers.first('content-language'), isNull);
  });

  test('the trace has has_accept_language and the note language', () async {
    final handled = await send(language: 'de', body: {'title': 'Hallo'});
    final steps = handled.trace.steps;
    expect(
      steps.whereType<NodeVisited>().singleWhere((step) => step.node == .hasAcceptLanguage).answer,
      Answer.yes,
    );
    expect(steps.whereType<NoteRecorded>().where((note) => note.key == 'language').single.value, 'de');
    final none = await send(body: {'title': 'Hallo'});
    expect(
      none.trace.steps.whereType<NodeVisited>().singleWhere((step) => step.node == .hasAcceptLanguage).answer,
      Answer.no,
    );
  });

  test('an app with no languages sends no Content-Language and no Vary for the language', () async {
    final handled = await send(
      language: 'de',
      to: app(languages: const {}),
    );
    expect(message(handled), 'Required');
    expect(handled.response.headers.first('content-language'), isNull);
    expect(handled.response.headers.values('vary'), isNot(contains('Accept-Language')));
  });
}

/// Messages that throw, as an entry of a translation with a wrong type.
final class _Throwing implements IssueMessages {
  const _Throwing();

  @override
  String message(Issue issue) => throw StateError('a wrong entry');

  @override
  String title(int status) => throw StateError('a wrong entry');
}
