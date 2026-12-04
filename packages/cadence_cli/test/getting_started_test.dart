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
  test(
    'each command of the first-service page works, and each response on the page is the real response',
    () async {
      final text = _page.readAsStringSync().replaceAll('\r\n', '\n');
      final directory = await Directory.systemTemp.createTemp('cadence_getting_started_');
      addTearDown(() => deleteFolder(directory));

      // cadence create my_notes --cadence-path <checkout>
      final out = StringBuffer();
      final created = await create(
        CreateOptions(name: 'my_notes', cadencePath: Directory('../..').absolute.path),
        directory: directory,
        out: out,
        err: out,
        offline: true,
        step: projectStep,
      );
      expect(created, exitOk, reason: '$out');
      final outputs = Map.fromEntries([for (final (label, block) in _marked(text, 'output')) MapEntry(label, block)]);
      expect('$out', contains(outputs['cadence create']!.trimRight()));

      // Each code block of the pages is in the file that cadence create wrote.
      final project = '${directory.path}/my_notes';
      final layout = _layout.readAsStringSync().replaceAll('\r\n', '\n');
      final templates = [..._marked(text, 'template'), ..._marked(layout, 'template')];
      expect(templates, hasLength(8));
      for (final (path, block) in templates) {
        final file = File('$project/$path').readAsStringSync().replaceAll('\r\n', '\n');
        expect(file, contains(block.trimRight()), reason: path);
      }

      // The table of the layout page has each file that cadence create wrote, and no other file.
      final table = layout.substring(layout.indexOf('<!-- files: my_notes -->')).split('\n\n')[0];
      final listed = {for (final match in RegExp(r'^\| `([^`]+)` \|', multiLine: true).allMatches(table)) match[1]!};
      final written = {
        for (final entity in Directory(project).listSync(recursive: true))
          if (entity is File) entity.path.substring(project.length + 1).replaceAll(r'\', '/'),
      }..removeWhere((path) => path.contains('.dart_tool/') || path == 'pubspec.lock');
      expect(listed, written);

      // cd my_notes/my_notes_service; cadence check; dart test
      final service = Directory('$project/my_notes_service');
      final checkOut = StringBuffer();
      expect(
        await runCli(['check'], directory: service, out: checkOut, err: checkOut),
        exitOk,
        reason: '$checkOut',
      );
      final routesOut = StringBuffer();
      expect(await runCli(['routes'], directory: service, out: routesOut, err: routesOut), exitOk);
      final routesBlock = {for (final (label, block) in _marked(layout, 'output')) label: block}['cadence routes'];
      expect('$routesOut', contains(routesBlock!.trimRight()));
      final tested = await projectStep(service.path, ['test']);
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');

      // cadence dev, on a free port in place of 8080.
      final config = CadenceConfig.parse(File('${service.path}/cadence.yaml').readAsStringSync()).valueOrNull!;
      final script = File('${service.path}/.dart_tool/cadence/dev.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
      final socket = await ServerSocket.bind('localhost', 0);
      final port = socket.port;
      await socket.close();
      final log = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: log, err: log, port: port);
      final running = server.run();
      final client = HttpClient();
      try {
        for (var wait = 0; !'$log'.contains('Explorer: '); wait++) {
          if (wait > 1200) fail('The server did not start:\n$log');
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect('$log', contains(outputs['cadence dev']!.replaceAll('8080', '$port').trimRight()));

        // Each curl of the page.
        final responses = _marked(text, 'response');
        expect(responses, hasLength(3));
        String? notFoundId;
        for (final (request, block) in responses) {
          final [method, path] = request.split(' ');
          final response = await (await client.open(method, 'localhost', port, path)).close();
          final body = jsonDecode(await response.transform(utf8.decoder).join());
          final [head, expected] = block.split('\n\n');
          final [statusLine, ...headers] = head.split('\n');
          expect(response.statusCode, int.parse(statusLine.split(' ')[1]), reason: request);
          expect('HTTP/1.1 ${response.statusCode} ${response.reasonPhrase}', statusLine, reason: request);
          for (final header in headers) {
            final colon = header.indexOf(':');
            expect(response.headers.value(header.substring(0, colon)), header.substring(colon + 1).trim());
          }
          final wanted = jsonDecode(expected);
          expect(_sameIds(body, wanted), wanted, reason: request);
          if (response.statusCode == 404) notFoundId = response.headers.value('x-request-id');
        }

        // The trace of the 404 stops at handle, and cadence dev writes its link.
        expect('$log', contains('GET /notes/nte_9 404: http://localhost:$port/_my_notes/traces/$notFoundId'));
        final trace = await (await client.get('localhost', port, '/_my_notes/api/traces/$notFoundId')).close();
        final traced = jsonDecode(await trace.transform(utf8.decoder).join()) as Map<String, Object?>;
        expect((traced['status'], traced['terminalNode']), (404, 'handle'));
      } finally {
        client.close(force: true);
        server.stop();
        await running;
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
