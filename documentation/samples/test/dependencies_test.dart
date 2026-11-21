import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/dependencies.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  test('the configuration reads the texts of the environment, with the defaults', () {
    final config = NotesConfig.read({'CURSOR_KEY': 'k' * 32, 'PORT': '9090', 'HOME': '/home/ana'}).valueOrNull!;
    expect((config.port, config.cursorKey.length, config.databaseUrl), (9090, 32, null));
    expect(NotesConfig.read({'CURSOR_KEY': 'k' * 32}).valueOrNull!.port, 8080);
  });

  test('a bad environment gives each issue at once, at the name of the variable', () {
    final issues = (NotesConfig.read({'PORT': 'eighty', 'CURSOR_KEY': 'short'}) as Fail<Object?>).issues;
    expect(
      {for (final issue in issues) issue.at.pointer: issue.kind.code},
      {'/config/PORT': 'cadence.type_mismatch', '/config/CURSOR_KEY': 'cadence.too_small'},
    );
  });

  test('the server root and the tooling root build the same app', () async {
    final root = (await serverRoot({'CURSOR_KEY': 'k' * 32})).valueOrNull!;
    expect(buildConfiguredApp(root), isA<Pass<Object?>>());
    expect(buildConfiguredApp(toolingRoot()), isA<Pass<Object?>>());
    expect(await serverRoot({}), isA<Fail<Object?>>());
  });
}
// #enddocregion test
