import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_contracts/showcase_contracts.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

/// An app of the showcase with its own root and clock, so that a test can change the flags.
final class FlagRoutesTest {
  /// Makes the app.
  FlagRoutesTest() : clock = MkClock(DateTime.utc(2026)) {
    root = ShowcaseRoot(clock: clock);
    app = buildShowcaseApp(
      root,
      observability: const Observability(logs: LogPolicy(outputs: [])),
    ).valueOrNull!;
  }

  /// The clock of the flags.
  final MkClock clock;

  /// The root, with the remote service of the flags.
  late final ShowcaseRoot root;

  /// The app.
  late final App<ShowcaseRoot, ShowcaseRoot> app;

  /// Sends `GET` [path], and gives the status and the message.
  Future<(int, String?)> get(String path) async {
    final response = await app(
      RawRequest(
        method: .get,
        uri: Uri.parse(path),
        headers: Headers.of({'accept': 'application/json'}),
        body: RequestBody.empty(),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test', clientIp: '203.0.113.9'),
      ),
    );
    final body = jsonDecode(utf8.decode(response.body.bytes!));
    return (response.status, body is Map<String, Object?> ? body['message'] as String? : null);
  }

  /// Changes the flag [name] in the remote service, and waits for the refresh after the period.
  Future<void> change(String name, Object? value) async {
    root.flagService.set(name, value);
    clock.advance(ShowcaseFlagService.period);
    await root.flags.refresh();
  }
}

void main() {
  test('the flag showcase-beta turns GET /conventions/beta on and off', () async {
    final flags = FlagRoutesTest();
    final answers = [await flags.get('/conventions/beta')];
    await flags.change(ShowcaseFlags.beta.name, true);
    answers.add(await flags.get('/conventions/beta'));
    await flags.change(ShowcaseFlags.beta.name, false);
    answers.add(await flags.get('/conventions/beta'));
    expect(answers.map((answer) => answer.$1), [404, 200, 404]);
    expect(answers.map((answer) => answer.$2), contains('the beta is on'));
  });

  test('the flag warm-greeting selects the branch of the handler', () async {
    final flags = FlagRoutesTest();
    expect(await flags.get('/conventions/greeting'), (200, 'Hello'));
    await flags.change(ShowcaseFlags.warmGreeting.name, true);
    expect(await flags.get('/conventions/greeting'), (200, 'Kia ora, and welcome'));
  });

  test('the flags refresh in the background, and a failed refresh keeps the last values', () async {
    final flags = FlagRoutesTest();
    await flags.change(ShowcaseFlags.beta.name, true);
    flags.root.flagService
      ..set(ShowcaseFlags.beta.name, false)
      ..down = true;
    flags.clock.advance(ShowcaseFlagService.period);
    final statuses = [(await flags.get('/conventions/beta')).$1];
    await pumpEventQueue();
    statuses.add((await flags.get('/conventions/beta')).$1);
    flags.root.flagService.down = false;
    flags.clock.advance(ShowcaseFlagService.period);
    await flags.get('/conventions/beta');
    await pumpEventQueue();
    statuses.add((await flags.get('/conventions/beta')).$1);
    expect(statuses, [200, 200, 404]);
  });
}
