import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/recorded_namespace.dart';
import 'package:test/test.dart';

const _app = '''
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
''';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('cadence_namespace_'));
  tearDown(() => dir.delete(recursive: true));

  CadenceConfig config(String extra) => CadenceConfig.parse('$_app$extra').valueOrNull!;

  test('with no key and no record, the namespace is cadence', () async {
    expect(await namespaceOf(dir, config('')), 'cadence');
    expect(await namespaceOf(dir, null), 'cadence');
  });

  test('a build records the namespace, and a command that does not build reads it', () async {
    await recordNamespace(dir, 'shop');
    expect(File('${dir.path}/$namespaceRecordPath').readAsStringSync(), 'shop');
    expect(await namespaceOf(dir, config('')), 'shop');
  });

  test('the key of cadence.yaml comes before the record', () async {
    await recordNamespace(dir, 'shop');
    expect(await namespaceOf(dir, config('namespace: store\n')), 'store');
  });

  test('a record that is not a namespace gives cadence', () async {
    await recordNamespace(dir, 'Not A Name');
    expect(await namespaceOf(dir, null), 'cadence');
  });

  test('the runner records the namespace of its result', () async {
    const source = '''
import 'dart:io';

void main(List<String> arguments) => File(arguments.single).writeAsStringSync('{"namespace": "shop"}');
''';
    final result = await const DartAppRunner().run('namespace_probe', source, dir);
    expect(result.valueOrNull, {'namespace': 'shop'});
    expect(await namespaceOf(dir, null), 'shop');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
