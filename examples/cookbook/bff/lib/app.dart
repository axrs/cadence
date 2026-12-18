/// The app and the roots of the recipe: a backend for a front end of the notes API.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'notes_api.dart';

/// The root of the app: the sessions, the notes API and the files of the front end. Make one for the process.
final class BffRoot {
  /// Makes the root.
  const BffRoot({required this.sessions, required this.notes, required this.frontEnd});

  /// The sessions of the browsers. The data of a session keeps the token of the notes API.
  final Sessions sessions;

  /// The notes API, with its client and its breaker.
  final Notes notes;

  /// The files of the front end.
  final FileSource frontEnd;
}

/// A sign-in with a name and a password.
typedef IncomingSignIn = ({String user, String password});

/// A new note.
typedef IncomingNote = ({String text});

Checked<void> _readNothing(RequestReader r) => r.build(() {});

Checked<IncomingSignIn> _readSignIn(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingSignIn>(_signInBody));
  return r.build(() => body.value);
}

Checked<IncomingSignIn> _signInBody(ObjectReader f) {
  final user = f.required('user', const TextRule(maxLength: 100));
  final password = f.required('password', const TextRule(maxLength: 200));
  return f.build(() => (user: user.value, password: password.value));
}

Checked<IncomingNote> _readNote(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingNote>(_noteBody));
  return r.build(() => body.value);
}

Checked<IncomingNote> _noteBody(ObjectReader f) {
  final text = f.required('text', const TextRule(minLength: 1, maxLength: 500));
  return f.build(() => (text: text.value));
}

Object? _list(List<String> notes) => notes;

/// The endpoints of the API of the front end.
abstract final class Bff {
  /// The notes of the caller.
  static const notesContract = Contract<List<String>>(name: 'Notes', schema: Many(TextRule()), toData: _list);

  /// The issues of a call to the notes API.
  static const upstream = {UpstreamFailed.info, UpstreamTimedOut.info, UpstreamUnavailable.info};

  /// `POST /api/sign-in`. Each sign-in makes a new session.
  static const signIn = Endpoint<IncomingSignIn>.post(
    '/api/sign-in',
    name: 'SignIn',
    incoming: RequestContract(name: 'IncomingSignIn', read: _readSignIn, body: .required),
    authentication: .optional,
    idempotency: Idempotency.notApplicable(reason: 'each sign-in makes a new session'),
    description: 'Sign in with a name and a password. The response sets the session cookie.',
    responses: {204: ResponseSpec.empty()},
    issues: {AuthenticationInvalid.info, ...upstream},
  );

  /// `POST /api/sign-out`.
  static const signOut = Endpoint<void>.post(
    '/api/sign-out',
    name: 'SignOut',
    incoming: RequestContract(name: 'IncomingSignOut', read: _readNothing),
    authentication: .optional,
    idempotency: Idempotency.notApplicable(reason: 'a second sign-out changes nothing'),
    description: 'Sign out. The response removes the session cookie.',
    responses: {204: ResponseSpec.empty()},
  );

  /// `GET /api/notes`. The notes of the caller, from the notes API.
  static const listNotes = Endpoint<void>.get(
    '/api/notes',
    name: 'ListNotes',
    incoming: RequestContract(name: 'IncomingListNotes', read: _readNothing),
    authentication: .required,
    description: 'The notes of the caller.',
    responses: {200: ResponseSpec.of(notesContract)},
    issues: upstream,
  );

  /// `POST /api/notes`. Adds a note through the notes API.
  static const addNote = Endpoint<IncomingNote>.post(
    '/api/notes',
    name: 'AddNote',
    incoming: RequestContract(name: 'IncomingNote', read: _readNote, body: .required),
    authentication: .required,
    idempotency: Idempotency.notApplicable(reason: 'the notes API keeps each note'),
    description: 'Add a note.',
    responses: {204: ResponseSpec.empty()},
    issues: upstream,
  );
}

// #docregion sign-in
/// Gets a token of the notes API for the user, then starts a session that keeps the token.
///
/// The browser gets only the cookie of the session. The token stays in the store.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async {
    final notes = root.notes;
    final answer = await notes(
      ctx,
      HttpMethod.post,
      '/tokens',
      (headers) => notes.api.token(incoming.user, incoming.password, headers),
      // A 401 is a wrong password, not a failure of the notes API. The breaker does not count it.
      accept: {401},
    );
    switch (answer) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(value: (status: 401, retryAfter: _, body: _)):
        return Reply.fail(const AuthenticationInvalid('password'));
      case Pass(value: (status: _, retryAfter: _, body: final token)):
        // An old session of the caller ends here, so the id of the cookie always changes.
        final started = await root.sessions.start(
          incoming.user,
          data: {'notesToken': token},
          replacing: ctx.identity,
        );
        return Reply.from(started, (started) => const Reply.noContent().cookie(started.cookie));
    }
  }
}

/// Ends the session in the store, and removes the cookie from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(await root.sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
// #enddocregion sign-in

// #docregion notes
/// Gives the token of the notes API in the session of the caller, or `null` if the caller has no session.
String? tokenOf(RequestContext ctx) => switch (ctx.identity?.sessionData['notesToken']) {
  final String token => token,
  _ => null,
};

/// Reads the notes of the caller from the notes API, with the token of the session.
final class ListNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ListNotesHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await root.notes(
      ctx,
      HttpMethod.get,
      '/notes',
      (headers) => root.notes.api.notes({...headers, 'authorization': 'Bearer $token'}),
    );
    return switch (answer) {
      Pass(value: (status: _, retryAfter: _, :final body)) => Reply.from(
        _notesIn(body),
        (notes) => Reply.ok(Bff.notesContract.of(notes)),
      ),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Reads the notes in the [body] of the notes API. If the body is not a list of texts, gives `UpstreamFailed` (502).
Checked<List<String>> _notesIn(String body) => const JsonCodec()
    .decode(utf8.encode(body))
    .andThen(const Many(TextRule()).parse)
    .mapIssues((issues) => Issues.single(UpstreamFailed('notes', cause: issues)));

/// Adds a note through the notes API, with the token of the session.
final class AddNoteHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler.
  const AddNoteHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await root.notes(
      ctx,
      HttpMethod.post,
      '/notes',
      (headers) => root.notes.api.addNote(incoming.text, {...headers, 'authorization': 'Bearer $token'}),
    );
    return Reply.from(answer, (_) => const Reply.noContent());
  }
}
// #enddocregion notes

// #docregion app
/// The routes of the backend: the API of the front end under `/api`, and the files of the front end at `/`.
///
/// A path with no file and no extension, for example `/notes/nte_1`, gets `index.html`. The HTML gets a
/// `Content-Security-Policy` that allows only the scripts, the styles and the calls of the backend.
List<Route<Object?, BffRoot>> bffRoutes(FileSource frontEnd) => [
  const Route<IncomingSignIn, BffRoot>.of(Bff.signIn, SignInHandler.new),
  const Route<void, BffRoot>.of(Bff.signOut, SignOutHandler.new),
  const Route<void, BffRoot>.of(Bff.listNotes, ListNotesHandler.new),
  const Route<IncomingNote, BffRoot>.of(Bff.addNote, AddNoteHandler.new),
  ...StaticFiles(
    '/',
    source: frontEnd,
    fallback: 'index.html',
    csp: "script-src 'self'; style-src 'self'; connect-src 'self'",
  ).routes<BffRoot>(),
];

/// Builds the app from the [root]. The function does no I/O.
///
/// The authenticator reads the session cookie. Thus the engine refuses each write from another site. The tooling
/// commands give another [auth].
Checked<SimpleApp<BffRoot>> buildBff(
  BffRoot root, {
  Authenticator<BffRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build(
  routes: bffRoutes(root.frontEnd),
  root: root,
  authenticator: auth ?? root.sessions.authenticator(),
  work: const UnitOfWork.none(reason: 'the sessions are in the store, and the notes are in the notes API'),
  security: security,
);
// #enddocregion app

/// A notes API for the tooling commands. The commands do not call it.
final class _NoNotesApi implements NotesApi {
  const _NoNotesApi();

  static const _none = (status: 503, retryAfter: null, body: '');

  @override
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers) async => _none;

  @override
  Future<NotesAnswer> notes(Map<String, String> headers) async => _none;

  @override
  Future<NotesAnswer> addNote(String text, Map<String, String> headers) async => _none;
}

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
BffRoot toolingRoot() => BffRoot(
  sessions: Sessions(store: InMemorySessionStore()),
  notes: Notes(const _NoNotesApi()),
  frontEnd: InMemoryFileSource.text(const {}),
);
