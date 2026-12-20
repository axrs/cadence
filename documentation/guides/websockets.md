# WebSockets

Keep a socket open to a client, and send messages in both directions, each with a contract. A chat, live updates
and notifications use a socket.

## When to use it

| The task | Use |
|---|---|
| The client asks, and the server answers one time | A normal endpoint |
| The server sends many items for one read | A [streamed response or Server-Sent Events](streaming.md) |
| The server pushes messages at any time, and the client sends messages too | A socket |

A socket is not a second API. Read and change data with normal endpoints. Use the socket for what the server must
push: a line of a chat, a change that other users made, a notification. A handler of a normal request or a job can
send to an open socket.

## How it works

1. The client sends `GET` with `Upgrade: websocket`. The open goes through the whole decision diagram: the route,
   the authentication, the permissions, the rate limits and CORS apply. A refused open gets the normal problem
   response, and the socket does not open.
2. `onOpen` accepts the open with the data that the app keeps for the connection, or refuses it with a `Fail`. The
   engine answers `101` and stores a `SocketConnection` in the `ConnectionStore`.
3. Each message from the client is read with the `In` contract. `access` and then `onMessage` run, each message in
   its own unit of work. If `access` or `onMessage` gives a `Fail` or throws, the work rolls back. An exception goes
   to the log as an error, with the stack trace and the `callId`. The client gets the same id as the `requestId` of
   the problem. The handler keeps no state in memory between messages: the identity of the open and the data of
   `onOpen` come back from the store.
4. `ctx.effects.send` records a message to a connection. It goes out after the commit, with the `Out` contract. The
   JSON codec writes it, as it writes a response, so a timestamp, bytes and a decimal arrive as text. A message that
   the `Out` contract refuses, or that JSON cannot write, fails the work, and nothing goes out.
5. When the socket closes, `onClose` runs, and the engine removes the connection from the store.

## Setup

Declare the endpoint with the contracts of the messages:

<!-- sample: ../samples/lib/guides/websockets.dart#endpoint -->
```dart
/// The messages of the chat: a line from the client, and a line to the client.
const chatLines = SocketMessages<ChatLine, ChatLine>(incoming: ChatLine.contract, outgoing: ChatLine.contract);

/// `GET /rooms/:room/chat` opens a chat socket. The caller must be authenticated.
const openChat = Endpoint<String>.socket(
  '/rooms/:room/chat',
  name: 'OpenChat',
  incoming: RequestContract<String>(name: 'IncomingOpenChat', read: _readRoom),
  messages: chatLines,
  authentication: .required,
);
```

Write the handler. `onOpen` gives the data of the connection, `access` checks each message, and `onMessage`
answers:

<!-- sample: ../samples/lib/guides/websockets.dart#handler -->
```dart
/// Keeps the room of each open, refuses the room `staff` to a caller with no scope `staff`, and answers each
/// line.
final class ChatHandler extends SocketHandler<String, ChatLine, ChatLine> {
  /// Makes the handler.
  const ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId!, ChatLine('welcome to $incoming'));
    return Pass({'room': incoming});
  }

  @override
  Future<Checked<void>> access(ChatLine message, SocketContext ctx) async {
    final staffOnly = ctx.data['room'] == 'staff';
    if (staffOnly && !(ctx.identity?.scopes.contains('staff') ?? false)) {
      return Fail(Issues.single(const Forbidden(permission: 'staff')));
    }
    return Checked.ok;
  }

  @override
  Future<Checked<void>> onMessage(ChatLine message, SocketContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId, ChatLine('${ctx.identity?.subject}: ${message.text}'));
    return Checked.ok;
  }
}
```

Give the app a `ConnectionStore` and a `SocketSender`. On shelf, `cadence_server` and relic, the sender is
`LocalSockets`, and the server attaches each socket to it:

<!-- sample: ../samples/lib/guides/websockets.dart#app -->
```dart
App.build<Object?, Object?>(
  routes: [Route.of(openChat, (deps) => const ChatHandler())],
  root: null,
  work: const UnitOfWork.none(reason: 'the chat keeps no data'),
  authenticator: const ChatAuthenticator(),
  sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
);
```

Serve the app as usual, with `serveShelf`, `cadence_server` or relic. The server sends each upgrade request to the
engine, and needs no more setup. `cadence dev` serves the sockets too. A reload closes each open socket with `1001`,
because the socket uses the old app, so the client must open it again. The explorer of `cadence dev` does not show
the trace of an open.

## The checks of each message

The open checks the caller one time. A socket can stay open for hours, so `access` runs again before each
`onMessage`. It sees the message, the identity of the open and
the data of the connection. A `Fail` from `access` gets an `error` message, and the socket stays open.

The engine does not authenticate the caller again. A session that ended, or a token that expired, does not close an open
socket. The identity of a message has the subject, the issuer, the kind, the scopes, the tenant and the time of the
authentication of the open. It has no claims and no resolved user. If a message needs one, keep it in the data of
`onOpen`. To refuse the messages after the end of a session, keep the hash of the session, and find the session in
`access`:

<!-- sample: ../samples/lib/guides/websockets.dart#session -->
```dart
/// Refuses each message after the session of the open ended, for example after a sign-out on another device.
final class SessionChatHandler extends SocketHandler<String, ChatLine, ChatLine> {
  /// Makes the handler with the store of the sessions.
  const SessionChatHandler(this.sessions);

  /// The store of the sessions.
  final SessionStore sessions;

  @override
  Future<Checked<Map<String, Object?>>> onOpen(String incoming, RequestContext ctx) async =>
      Pass({'room': incoming, 'session': ctx.identity?.sessionHash});

  @override
  Future<Checked<void>> access(ChatLine message, SocketContext ctx) async {
    final hash = SessionHash('${ctx.data['session']}');
    return (await sessions.find(hash, now: ctx.clock.now())).andThen(
      (session) => session == null ? Fail(Issues.single(const AuthenticationRequired())) : Checked.ok,
    );
  }

  @override
  Future<Checked<void>> onMessage(ChatLine message, SocketContext ctx) async {
    ctx.effects.send(chatLines, ctx.connectionId, message);
    return Checked.ok;
  }
}
```

A message does not move the idle end of the session. If it must, call `sessions.touch` in place of `sessions.find`:
it gives `false` for a session that ended.

A message that the engine refuses gets an `error` message, with the same problem document as a response:

```json
{"type": "error", "problem": {"type": "...", "status": 422, "issues": [...]}}
```

## The work of each message

Each message and each close runs in its own unit of work, with the options of `Route.of(work:)` over
`App.build(workDefaults:)`. The work of a message is read-only only if one of them says so. If the work fails as a
concurrent update, the engine runs `access` and `onMessage` again, as it does for a request. Thus `onMessage` can run
more than one time, and its effects go out only after the commit.

A message and a close have the [request timeout](security.md#timeouts) of the endpoint: `Endpoint.timeouts`, or
`SecurityPolicy.limits.timeouts`, with a default of 30 seconds. On Lambda, the deadline of the invocation also applies.
After the timeout, the work rolls back, the client gets an `error` message with `504`, and the next message runs. The
engine cannot stop the handler. Give `ctx.timeLeft()` to each call to another system.

## Options

The limits are in `SecurityPolicy.limits.sockets`, a `SocketLimits`:

| Option | Type | Default | What it does |
|---|---|---|---|
| `messageBytes` | `int` | 64 KiB | The largest message. On a server, a larger message closes the socket with `1009`. On Lambda, it gets an `error` message with `413` |
| `messagesPerSecond` | `int` | 20 | More messages in one second close the socket with `1008` |
| `idle` | `Duration` | 10 minutes | A socket with no message for this time closes with `1001` |
| `ping` | `Duration` | 30 seconds | The time between two pings of the server |
| `connections` | `int?` | No limit | The open sockets of one process. One more open gets `503` with `Retry-After` |

Each open socket uses memory and a file descriptor, and `RequestLimits.inFlight` does not count it. So set
`connections` on a server that the internet can reach. To limit the opens of one caller, use `rateLimits` of the
endpoint.

On Lambda, only `messageBytes` applies, because API Gateway holds the sockets. Use the throttling of the stage of the
WebSocket API in place of `messagesPerSecond`. The start of the function writes a warning for a limit that does not
apply.

The JSON codec of the app reads each message, as it reads a JSON body. Thus its limits apply: the count of the
values, the keys of each object, the depth and the duplicate keys. The `ContractPolicy` of the app also applies to the
`In` contract.

## Issues and statuses

| Issue kind | Status | When |
|---|---|---|
| `UpgradeRequired` | `426` | A `GET` to a socket endpoint has no `Upgrade: websocket` |
| `AuthenticationRequired` | `401` | The open has no valid credential, and the endpoint needs one |
| `CrossSiteRequest` | `403` | The authenticator reads cookies, and a page of another site opens the socket |
| `Unavailable` | `503` | The process already has `connections` open sockets |
| `Malformed` | `400`, in an `error` message | The message is not JSON, or an object has a key two times |
| `TooLarge` | `422`, in an `error` message | The message has more values, or an object more keys, than the JSON codec reads |
| The issues of the `In` contract | `422`, in an `error` message | The message does not agree with the contract |
| `PayloadTooLarge` | `413`, in an `error` message | On Lambda, the message is larger than `messageBytes` |
| `DeadlineExceeded` | `504`, in an `error` message | The handler did not finish in the request timeout |
| The issues of `access` or `onMessage` | Their status, in an `error` message | The handler refuses the message |

A binary frame closes the socket with `1003`.

On a server, the adapter reads the head of each frame before the bytes of the frame. A message larger than
`messageBytes` closes the socket with `1009`, also in many frames, and the server does not keep its bytes. The open
does not agree to compression, so a small compressed frame cannot become a large message.

## Tests

`MkSocket` from `cadence_test` opens a socket in the engine, with no server. `send` waits for the commit and the
effects, and `messages` and `errors` give what the server sent:

<!-- sample: ../samples/test/websockets_test.dart#test -->
```dart
test('a line gets an answer, and a wrong line gets its issues', () async {
  final app = buildChatApp().valueOrNull!;
  final socket = await MkSocket.open(app, '/rooms/lobby/chat', headers: {'authorization': 'Bearer tok_ada'});
  expect(socket.messages, [
    {'text': 'welcome to lobby'},
  ]);

  await socket.send({'text': 'hello'});
  expect(socket.messages.last, {'text': 'ada: hello'});

  await socket.send({'words': 'hello'});
  expect(socket.errors.single['status'], 422);
});
```

A job or a normal handler that sends to `socket.id` reaches the same `MkSocket`.

## Limits

- On a server, `LocalSockets` holds the sockets of one process, and a send goes to a socket of the same process.
  There is no bus between the processes of a server.
- On AWS Lambda, an API Gateway WebSocket API holds the sockets, and the path parameters of the open come from the
  query. See [WebSockets on Lambda](../runtimes/lambda.md#websockets).
- dart_frog and `toShelf` cannot upgrade a socket. Through them, an open gets `501` with `NotImplemented`, and
  `onOpen` does not run.
- Text messages only, as JSON.
- The OpenAPI document gives the open endpoint, but not the messages. The AsyncAPI document of
  `cadence openapi --asyncapi` has the events of the outbox, not the messages of a socket.
