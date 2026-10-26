import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Sends `GET` [url] on a new connection, and gives the status and the body.
Future<(int, String)> _get(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
  }
}

void main() {
  test(
    'serveCadence serves the sample with two workers behind one port',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['test/server/serve_notes.dart'],
        environment: {'PORT': '0', 'WORKERS': '2'},
      );
      addTearDown(() async {
        process.kill();
        await process.exitCode.timeout(const Duration(seconds: 30), onTimeout: () => -1);
      });
      final lines = <String>[];
      final ready = Completer<void>();
      void read(String line) {
        lines.add(line);
        final workers = lines.where((line) => line.startsWith('Worker ') && line.contains(' listening on '));
        final listening = lines.any((line) => line.startsWith('Listening on '));
        if (!ready.isCompleted && listening && workers.length == 2) ready.complete();
      }

      process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(read);
      process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(read);
      await ready.future.timeout(const Duration(minutes: 2), onTimeout: () => fail(lines.join('\n')));
      final url = Uri.parse(lines.firstWhere((line) => line.startsWith('Listening on ')).substring(13));

      for (var i = 0; i < 4; i++) {
        expect(await _get(url.resolve('/notes/nte_1')), (200, '{"text":"Buy milk"}'));
      }
      expect((await _get(url.resolve('/notes/nte_9'))).$1, 404);
    },
  );
}
