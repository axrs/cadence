@Tags(['e2e'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/app_runner.dart';
import 'package:cadence_cli/src/create_command.dart';
import 'package:cadence_cli/src/dev_server.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';
import 'support/test_pub_cache.dart';

/// The first-service page of the documentation.
final _page = File('../../documentation/getting-started/first-service.md');

/// The project-layout page of the documentation.
final _layout = File('../../documentation/getting-started/project-layout.md');

/// The text of the first-service page, with Unix line ends.
final _text = _page.readAsStringSync().replaceAll('\r\n', '\n');

/// The text of the project-layout page, with Unix line ends.
final _layoutText = _layout.readAsStringSync().replaceAll('\r\n', '\n');

/// The outputs of the commands on the two pages, by the command.
final _outputs = Map.fromEntries(
  [..._marked(_text, 'output'), ..._marked(_layoutText, 'output')].map((pair) => MapEntry(pair.$1, pair.$2)),
);

/// Gives each block of [text] after the mark `<!-- kind: label -->`, as the label and the text of the block.
List<(String, String)> _marked(String text, String kind) => [
  for (final match in RegExp('<!-- $kind: (.+?) -->\n+```[a-z]*\n(.*?)```', dotAll: true).allMatches(text))
    (match[1]!, match[2]!),
];

/// Gives [value] with each `requestId` of a map changed to the `requestId` of [like].
Object? _sameIds(Object? value, Object? like) => switch ((value, like)) {
  (final Map<String, Object?> map, final Map<String, Object?> other) => {
    for (final MapEntry(:key, value: item) in map.entries)
      key: key == 'requestId' && other.containsKey(key) ? other[key] : _sameIds(item, other[key]),
  },
  (final List<Object?> list, final List<Object?> other) when list.length == other.length => [
    for (var i = 0; i < list.length; i++) _sameIds(list[i], other[i]),
  ],
  _ => value,
};

void main() {
  group('the first-service page', timeout: const Timeout(Duration(minutes: 5)), () {
    late Directory directory;
    late String project;
    late Directory service;
    final created = StringBuffer();
    late int createdCode;

    // cadence create my_notes --cadence-path <checkout>
    setUpAll(() async {
      directory = await Directory.systemTemp.createTemp('cadence_getting_started_');
      createdCode = await create(
        CreateOptions(name: 'my_notes', cadencePath: Directory('../..').absolute.path),
        directory: directory,
        out: created,
        err: created,
        offline: true,
        step: projectStep,
      );
      project = '${directory.path}/my_notes';
      service = Directory('$project/my_notes_service');
    });
    tearDownAll(() => deleteFolder(directory));

    test('cadence create writes the output on the page', () {
      expect(createdCode, exitOk, reason: '$created');
      expect('$created', contains(_outputs['cadence create']!.trimRight()));
    });

    final templates = [..._marked(_text, 'template'), ..._marked(_layoutText, 'template')];

    test('the pages have 8 code blocks of the files of the project', () {
      expect(templates, hasLength(8));
    });

    for (final (path, block) in templates) {
      test('the code block of $path is in the file that cadence create wrote', () {
        final file = File('$project/$path').readAsStringSync().replaceAll('\r\n', '\n');
        expect(file, contains(block.trimRight()));
      });
    }

    // The test runs before the commands below, which write more files.
    test('the table of the layout page has each file that cadence create wrote, and no other file', () {
      expect(_listedFiles(), _writtenFiles(project));
    });

    // cd my_notes/my_notes_service; cadence check; cadence routes; dart test
    test('cadence check passes', () async {
      final checkOut = StringBuffer();
      expect(
        await runCli(['check'], directory: service, out: checkOut, err: checkOut),
        exitOk,
        reason: '$checkOut',
      );
    });

    test('cadence routes writes the output on the layout page', () async {
      final routesOut = StringBuffer();
      expect(await runCli(['routes'], directory: service, out: routesOut, err: routesOut), exitOk);
      expect('$routesOut', contains(_outputs['cadence routes']!.trimRight()));
    });

    test('the tests of the project pass', () async {
      final tested = await projectStep(service.path, ['test']);
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
    });

    // cadence dev, on a free port in place of 8080.
    group('with cadence dev', () {
      late int port;
      final log = StringBuffer();
      late DevServer server;
      late Future<int> running;
      late HttpClient client;
      setUpAll(() async {
        (server, port) = await _startDev(service, log);
        running = server.run();
        client = HttpClient();
        for (var wait = 0; !'$log'.contains('Explorer: '); wait++) {
          if (wait > 1200) fail('The server did not start:\n$log');
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      tearDownAll(() async {
        client.close(force: true);
        server.stop();
        await running;
      });

      test('cadence dev writes the output on the page', () {
        expect('$log', contains(_outputs['cadence dev']!.replaceAll('8080', '$port').trimRight()));
      });

      final responses = _marked(_text, 'response');

      test('the page has 3 responses', () {
        expect(responses, hasLength(3));
      });

      for (final (request, block) in responses) {
        test('the response of $request on the page is the real response', () async {
          await _expectResponse(client, port, request, block);
        });
      }

      test('the trace of the 404 stops at handle, and cadence dev writes its link', () async {
        final notFound = await (await client.get('localhost', port, '/notes/nte_9')).close();
        await notFound.drain<void>();
        final id = notFound.headers.value('x-request-id');
        expect('$log', contains('GET /notes/nte_9 404: http://localhost:$port/_my_notes/traces/$id'));
        final trace = await (await client.get('localhost', port, '/_my_notes/api/traces/$id')).close();
        final traced = jsonDecode(await trace.transform(utf8.decoder).join()) as Map<String, Object?>;
        expect((traced['status'], traced['terminalNode']), (404, 'handle'));
      });
    });
  });
}

/// Gives the files that the table of the layout page lists.
Set<String> _listedFiles() {
  final table = _layoutText.substring(_layoutText.indexOf('<!-- files: my_notes -->')).split('\n\n')[0];
  return RegExp(r'^\| `([^`]+)` \|', multiLine: true).allMatches(table).map((match) => match[1]!).toSet();
}

/// Gives the files of the [project], with no file of `.dart_tool` and no `pubspec.lock`.
Set<String> _writtenFiles(String project) => Directory(project)
    .listSync(recursive: true)
    .whereType<File>()
    .map((file) => file.path.substring(project.length + 1).replaceAll(r'\', '/'))
    .where((path) => !path.contains('.dart_tool/') && path != 'pubspec.lock')
    .toSet();

/// Writes the dev runner of the [service], and makes a dev server on a free port. Gives the server and the port.
Future<(DevServer, int)> _startDev(Directory service, StringBuffer log) async {
  final config = parseCadenceConfig(File('${service.path}/cadence.yaml').readAsStringSync()).valueOrNull!;
  final script = File('${service.path}/.dart_tool/cadence/dev.dart');
  await script.parent.create(recursive: true);
  await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
  final socket = await ServerSocket.bind('localhost', 0);
  final port = socket.port;
  await socket.close();
  return (DevServer(script, service, dart: Platform.resolvedExecutable, out: log, err: log, port: port), port);
}

/// Sends the [request] of the page to the dev server, and expects the status, the headers and the body of [block].
Future<void> _expectResponse(HttpClient client, int port, String request, String block) async {
  final [method, path] = request.split(' ');
  final response = await (await client.open(method, 'localhost', port, path)).close();
  final body = jsonDecode(await response.transform(utf8.decoder).join());
  final [head, expected] = block.split('\n\n');
  final [statusLine, ...headers] = head.split('\n');
  expect(response.statusCode, int.parse(statusLine.split(' ')[1]));
  expect('HTTP/1.1 ${response.statusCode} ${response.reasonPhrase}', statusLine);
  for (final header in headers) {
    final colon = header.indexOf(':');
    expect(response.headers.value(header.substring(0, colon)), header.substring(colon + 1).trim());
  }
  final wanted = jsonDecode(expected);
  expect(_sameIds(body, wanted), wanted);
}
