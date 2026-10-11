# cadence_dart_frog

The dart_frog adapter for cadence. It serves a cadence app from a dart_frog project.

Status: **pre-release**.

```dart
// routes/_middleware.dart
Handler middleware(Handler handler) => handler.use(cadenceProvider(() => buildShopApp(localRoot())));
```

`cadenceProvider` builds the app at the first request, one time. Each request can read it with
`context.read<App<ShopRoot, ShopDeps>>()`, or with `context.read<ProvidedApp>()` when the types are not known.

If the build fails or throws, the server does not stop: each request gets `503` with a problem that shows no
detail, and the issues go to the standard error one time. Give `onFail` to send them somewhere else.

`cadence` and `dart_frog` both have a `RequestContext`. In a file that imports both, hide one of them:
`import 'package:cadence/cadence.dart' hide RequestContext;`.
