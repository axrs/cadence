# Feature flags

Turn a feature on for some callers, or off in an incident, with no deploy. This page describes cadence 0.1, a
pre-release.

## When to use it

| Task | Use |
|---|---|
| Hide a new endpoint until it is ready | `Endpoint.flag`: if the flag is off, the endpoint answers `404` |
| Select a branch of a handler | `ctx.flags.isOn(flag)` or `ctx.flags.variant(flag)` |
| Read the flags of a remote service | Implement `FlagSource`, and give it to `RefreshedFlags` |
| Change a flag in a test | `MkFlags` of `cadence_test` |
| A percentage rollout | Not in cadence. A source can give it, because it gets the caller in `FlagContext` |

## Declare the flags

A flag is `const`, with a name and a fallback. The fallback is the value when the source does not know the flag.
The value is a `bool`, a `String`, an `int` or a `double`:

<!-- sample: ../samples/lib/guides/feature_flags.dart#flags -->
```dart
/// Turns the new search on. It is off by default.
static const newSearch = FeatureFlag('new-search', false, description: 'Turns GET /search on.');

/// The order of the results. The source can give `relevance`.
static const ranking = FeatureFlag('ranking', 'newest');
```

Put the flags in the contracts package, so that an endpoint can name them.

## Turn an endpoint off

Give `Endpoint.flag` a `bool` flag:

<!-- sample: ../samples/lib/guides/feature_flags.dart#endpoint -->
```dart
/// `GET /search`. If the flag `new-search` is off, the endpoint answers `404`.
static const search = Endpoint.get(
  '/search',
  name: 'Search',
  incoming: RequestContract(name: 'IncomingSearch', read: _readNothing),
  authentication: .none,
  responses: {200: ResponseSpec.of(Results.contract)},
  flag: newSearch,
);
```

The engine checks the flag at the node `is_feature_on`, after `is_authorized`. If the flag is off, the answer is
`404` with `cadence.not_found`, as for a route that is not there. The endpoint documents `NotFound`, and
`cadence routes` lists the route under "Routes behind a feature flag".

## Select a branch in a handler

`ctx.flags` has the flags of the request:

<!-- sample: ../samples/lib/guides/feature_flags.dart#handler -->
```dart
/// The handler of `GET /search`. The flag `ranking` selects the order of the results.
final class SearchHandler extends ActionHandler<int> {
  /// Makes the handler.
  const SearchHandler();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    final order = ctx.flags.variant(FeatureFlags.ranking);
    return Reply.ok(Results.contract.of(Results(order)));
  }
}
```

- `isOn(flag)` gives the value of a `bool` flag.
- `variant(flag)` gives the value of a flag of any type.
- A text from the source becomes the type of the fallback: `on`, `true`, `yes` and `1` are on, and `25` is an `int`.
- A value of an other type gives the fallback.

Each evaluation is the note `flag` in the trace, with the name, the value, and `fallback: true` if the source did
not give the value.

## Give a source

Give the source to `App.build(flags:)`. The engine reads one snapshot for each request, and the snapshot answers
with no I/O.

| Source | Use |
|---|---|
| `FlagSource.fixed({'new-search': true})` | Fixed values, for example from a configuration file |
| `FlagSource.environment(Platform.environment)` | The variables of the environment: `new-search` is `FLAG_NEW_SEARCH` |
| Your own `FlagSource` | A remote service. Implement `read()`, which gives `Checked<FlagSnapshot>` |
| `RefreshedFlags(source, every:)` | Keeps the last snapshot of a slow source, and reads it again in the background |

`cadence` imports no `dart:io`, so the root gives `Platform.environment`:

<!-- sample: ../samples/lib/guides/feature_flags.dart#source -->
```dart
/// Gives the source of the flags for the root: the variables of the environment, read again each 30 seconds.
///
/// `FLAG_NEW_SEARCH=on` turns the new search on.
static RefreshedFlags sourceOf(Map<String, String> environment, Logger logger) =>
    .new(FlagSource.environment(environment), every: const Duration(seconds: 30), logger: logger);
```

With `RefreshedFlags`, a request never waits for the remote service, except the first read. If the snapshot is
older than `every`, a read starts a refresh for the next requests. There is no timer, so it also operates on AWS
Lambda. Call `refresh()` in the root to read the flags before the first request.

## Failures

| Failure | Result |
|---|---|
| The source gives a `Fail` or throws | Each flag has its fallback, the request continues, and the log has the warning `flags.read_failed` |
| A refresh of `RefreshedFlags` fails | The last snapshot stays, and the log has the warning `flags.refresh_failed` |
| The source does not know a flag | The flag has its fallback |

A flag never makes a request fail. Thus give each flag the fallback that is safe in an incident.

## Tests

`MkFlags` is a source that a test changes between two requests. Set `failing` to `true` to test a source that is
not available:

<!-- sample: ../samples/test/feature_flags_test.dart#test -->
```dart
void main() {
  test('the flag new-search turns GET /search on', () async {
    final flags = MkFlags();
    final app = MkApp(routes: FeatureFlags.routes, dependencies: 'none', flags: flags);
    expect(await app.send(MkRequest.get('/search')), hasStatus(404));
    flags.set(FeatureFlags.newSearch, true);
    expect(await app.send(MkRequest.get('/search')), hasData({'order': 'newest'}));
  });

  test('the flag ranking selects the order, and the trace has each evaluation', () async {
    final flags = MkFlags({'new-search': true, 'ranking': 'relevance'});
    final app = MkApp(routes: FeatureFlags.routes, dependencies: 'none', flags: flags);
    final res = await app.send(MkRequest.get('/search'));
    expect(res, hasData({'order': 'relevance'}));
    expect(res.trace, hasNote('flag', {'name': 'ranking', 'value': 'relevance', 'fallback': false}));
  });
}
```

In a unit test of a handler, a `RequestContext` with no flags gives each flag its fallback.

## Limits

- cadence has no LaunchDarkly, Unleash or OpenFeature integration. Implement `FlagSource` for your service.
- There is no admin page for the flags.
- The OpenAPI document does not show the flags. An endpoint that a flag turns off is still in it.

