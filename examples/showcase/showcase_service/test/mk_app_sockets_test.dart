import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

/// The app of the showcase, with its socket endpoints. The log lines go nowhere.
App<ShowcaseRoot, ShowcaseRoot> _showcase() => buildShowcaseApp(
  ShowcaseRoot(),
  observability: const Observability(logs: LogPolicy(outputs: [])),
).valueOrNull!;

void main() {
  test('MkApp.of builds the showcase with its sockets', () {
    final app = _showcase();
    final test = MkApp.of(app);
    expect(test.app.connections, same(app.connections));
    expect(test.app.socketSender, same(app.socketSender));
  });

  test('MkApp.new builds the routes of the showcase with sockets', () {
    final app = _showcase();
    final test = MkApp<ShowcaseRoot>(
      routes: app.routes,
      deps: app.root,
      authenticator: app.authenticator,
      sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
    );
    expect(test.app.routes, hasLength(app.routes.length));
  });
}
