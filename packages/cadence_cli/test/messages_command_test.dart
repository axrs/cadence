import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/messages_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_messages_');
    out = StringBuffer();
    err = StringBuffer();
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, [Map<String, Object?>? result]) => runCli(
    arguments,
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(
      Pass(
        result ??
            {
              'issues': <Object?>[],
              'kinds': {'shop.sku_taken': 409, 'shop.out_of_stock': 422},
            },
      ),
    ),
  );

  Map<String, Object?> written([String path = messagesFilePath]) =>
      jsonDecode(File('${dir.path}/$path').readAsStringSync()) as Map<String, Object?>;

  group('messages init', () {
    late Map<String, Object?> file;
    setUp(() async {
      expect(await cli(['messages', 'init']), exitOk, reason: '$err');
      file = written();
    });

    test('writes each key of cadence', () {
      expect(file['required'], 'Required');
      expect(file['payloadTooLarge'], {'one': 'Must be at most {n} byte', 'other': 'Must be at most {n} bytes'});
      expect(file['title404'], 'The resource was not found');
    });

    test('writes the title of the status of each domain kind', () {
      expect(file['shop'], {
        'sku_taken': 'The request conflicts with the current state',
        'out_of_stock': 'The request cannot be processed',
      });
      expect('$out', contains('2 domain kind(s)'));
    });

    test('tells the options of slang that the file needs', () {
      expect('$out', contains('namespaces: true and string_interpolation: braces'));
    });
  });

  test('does not write a file that exists, except with --force', () async {
    final file = File('${dir.path}/$messagesFilePath');
    await file.parent.create(recursive: true);
    await file.writeAsString('{}');
    expect(await cli(['messages', 'init']), exitProblem);
    expect('$err', contains('Give --force'));
    expect(file.readAsStringSync(), '{}');
    expect(await cli(['messages', 'init', '--force']), exitOk);
    expect(written(), containsPair('required', 'Required'));
  });

  test('writes to the path of --out', () async {
    expect(await cli(['messages', 'init', '--out', 'i18n/errors_en.i18n.json']), exitOk);
    expect(written('i18n/errors_en.i18n.json'), containsPair('required', 'Required'));
  });

  test('writes to an absolute path of --out, and to a path with # or ?', () async {
    final absolute = File('${dir.path}${Platform.pathSeparator}abs#1.json').absolute.path;
    expect(await cli(['messages', 'init', '--out', absolute]), exitOk, reason: '$err');
    expect(written('abs#1.json'), containsPair('required', 'Required'));
  });

  test('refuses a code of a domain kind that is the same as a key of cadence', () async {
    final result = {
      'issues': <Object?>[],
      'kinds': {'required': 400},
    };
    expect(await cli(['messages', 'init'], result), exitProblem);
    expect('$err', contains('The code required is the same as a key'));
    expect(File('${dir.path}/$messagesFilePath').existsSync(), isFalse);
  });

  test('refuses a code that ends with a plural form, which check would read as a plural', () async {
    final result = {
      'issues': <Object?>[],
      'kinds': {'cart.other': 409, 'stock.few': 422, 'stock.many': 422},
    };
    expect(await cli(['messages', 'init'], result), exitProblem);
    expect('$err', allOf(contains('cart.other ends with the plural form "other"'), contains('stock.many')));
    expect(File('${dir.path}/$messagesFilePath').existsSync(), isFalse);
  });

  test('writes no file if the app does not build', () async {
    final result = {
      'issues': [
        {'code': 'cadence.required', 'pointer': '/settings/work', 'message': 'work: required'},
      ],
    };
    expect(await cli(['messages', 'init'], result), exitProblem);
    expect('$err', contains('so there is no file'));
  });

  test('writes the domain kinds of the example shop', tags: 'e2e', () async {
    final service = shopDirectory.absolute;
    final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
    const path = '.dart_tool/cadence/messages_test_en.i18n.json';
    final file = File('${service.path}/$path');
    addTearDown(() async {
      if (file.existsSync()) await file.delete();
    });
    final code = await messagesInit(
      config,
      directory: service,
      runner: const DartAppRunner(),
      out: out,
      err: err,
      path: path,
      force: true,
    );
    expect((code, '$err'), (exitOk, ''));
    final entries = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(entries['required'], 'Required');
    expect(entries['shop'], isA<Map<String, Object?>>().having((map) => map.keys, 'keys', isNotEmpty));
  });

  group('messages check', () {
    Future<void> file(String locale, Map<String, Object?> entries) async {
      final file = File('${dir.path}/lib/i18n/cadence_$locale.i18n.json');
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(entries));
    }

    Future<Map<String, Object?>> full() async {
      expect(await cli(['messages', 'init']), exitOk);
      out.clear();
      return jsonDecode(File('${dir.path}/$messagesFilePath').readAsStringSync()) as Map<String, Object?>;
    }

    test('each message has an entry in each locale', () async {
      final english = await full();
      await file('en-pirate', english);
      expect(await cli(['messages', 'check']), exitOk, reason: '$out$err');
      expect('$out', contains('en: each of the'));
      expect('$out', contains('en-pirate: each message of en has an entry.'));
    });

    test('lists the keys that another locale does not give, and gives 1', () async {
      await full();
      await file('en-pirate', {
        'required': 'Ye must give it',
        'payloadTooLarge': {'one': 'Arr, {n} byte', 'other': 'Arr, {n} bytes'},
        'shop': {'sku_taken': 'That SKU be taken'},
      });
      expect(await cli(['messages', 'check']), exitProblem);
      expect('$out', allOf(contains('en-pirate: '), contains('fall back to en:'), contains('  - notFound\n')));
      expect(
        '$out',
        isNot(anyOf(contains('  - required\n'), contains('  - payloadTooLarge\n'), contains('  - shop.sku_taken\n'))),
      );
    });

    test('lists the messages with no entry in the base file, and the keys that no message uses', () async {
      final english = await full()
        ..remove('required')
        ..['retired(rich)'] = 'Old';
      (english['shop']! as Map<String, Object?>).remove('out_of_stock');
      await file('en', english);
      expect(await cli(['messages', 'check']), exitProblem);
      expect('$out', contains('en: 2 message(s) have no entry'));
      expect('$out', contains('  - required\n'));
      expect('$out', contains('  - shop.out_of_stock\n'));
      expect('$out', contains('en: 1 key(s) that no message uses:\n  - retired\n'));
    });

    test('reads another folder and another base locale', () async {
      final english = await full();
      final german = File('${dir.path}/i18n/cadence_de.i18n.json');
      await german.parent.create(recursive: true);
      await german.writeAsString(jsonEncode(english));
      expect(await cli(['messages', 'check', '--dir', 'i18n', '--base', 'de']), exitOk, reason: '$out$err');
      expect('$out', contains('de: each of the'));
    });

    test('reads an absolute folder', () async {
      final english = await full();
      final file = File('${dir.path}/other/cadence_en.i18n.json');
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(english));
      expect(await cli(['messages', 'check', '--dir', file.parent.absolute.path]), exitOk, reason: '$out$err');
    });

    test('needs a base file', () async {
      expect(await cli(['messages', 'check']), exitProblem);
      expect('$err', contains('There is no file lib/i18n/cadence_en.i18n.json'));
    });

    test('a file that is not JSON gives 1', () async {
      final bad = File('${dir.path}/lib/i18n/cadence_en.i18n.json');
      await bad.parent.create(recursive: true);
      await bad.writeAsString('{');
      expect(await cli(['messages', 'check']), exitProblem);
      expect('$err', contains('is not JSON'));
    });

    test('takes no --force, and --dir needs a value', () async {
      expect(await cli(['messages', 'check', '--force']), exitUsage);
      expect(await cli(['messages', 'check', '--dir']), exitUsage);
    });
  });

  test('needs init, and --out needs a value', () async {
    expect(await cli(['messages']), exitUsage);
    expect(await cli(['messages', 'init', '--out']), exitUsage);
    expect(await cli(['messages', 'init', '--json']), exitUsage);
  });
}
