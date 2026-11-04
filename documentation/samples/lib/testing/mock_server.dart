/// The samples of the guide to the mock server for front-end teams.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A note that the front end shows.
typedef MockNote = ({String id, String text});

/// The contract, the endpoints and the app of the samples.
abstract final class MockServer {
  /// The contract of a note.
  static const note = Contract<MockNote>(name: 'MockNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<MockNote> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1, maxLength: 20, examples: ['nte_1']));
    final text = f.required('text', const TextRule(minLength: 1, maxLength: 200));
    return f.build(() => (id: id.value, text: text.value));
  }

  static Map<String, Object?> _toData(MockNote value) => {'id': value.id, 'text': value.text};

  static Checked<String> _readId(RequestReader r) {
    final id = r.path('noteId', const TextRule(minLength: 1, maxLength: 20));
    return r.build(() => id.value);
  }

  // #docregion endpoint
  /// `GET /notes/:noteId`, with two named examples of the `200`.
  static const getNote = Endpoint.get(
    '/notes/:noteId',
    name: 'GetNote',
    incoming: RequestContract(name: 'IncomingGetNote', read: _readId),
    authentication: .none,
    responses: {
      200: ResponseSpec.of(
        note,
        examples: {
          'short': {'id': 'nte_1', 'text': 'Buy milk'},
          'long': {'id': 'nte_2', 'text': 'Call the bank about the card, then send the form to the office.'},
        },
      ),
    },
    issues: {NotFound.info},
  );
  // #enddocregion endpoint

  /// The real handler. The mock does not call it.
  static ApiHandler<String> real(Object? _) => throw StateError('The real handler is not ready.');

  /// Builds the real app. The handler is not ready, but the endpoint is.
  static Checked<App<Object?, Object?>> build() => App.build(
    routes: const [Route<String, Object?>.of(getNote, real)],
    root: null,
    observability: const Observability(logs: LogPolicy(outputs: [])),
  );
}
