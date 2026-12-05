import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

import 'scenarios.dart';

/// The file of the golden responses, relative to the package.
const goldenPath = 'test/golden/scenarios.json';

/// If this environment variable is `1`, the runner writes the golden responses, and does not compare them.
const updateVariable = 'SHOWCASE_UPDATE_GOLDENS';

/// The response headers that no scenario compares: the id of the request, and the time.
const _ignored = {'x-request-id', 'date'};

/// Runs each scenario through the adapter of [makeAdapter], and compares each response with its golden response.
///
/// One new app serves the scenarios of the run, in sequence. If [decodesPath] is `true`, the runtime decodes the
/// path before the app, and the runner skips each scenario with `Scenario.keepsEscapes`.
void runShowcaseScenarios(String runtime, AdapterUnderTest Function() makeAdapter, {bool decodesPath = false}) {
  final update = Platform.environment[updateVariable] == '1';
  final goldens = <String, Object?>{};
  late AdapterUnderTest adapter;
  group('the showcase scenarios on $runtime', () {
    setUpAll(() async {
      adapter = makeAdapter();
      final app = buildShowcaseApp(
        ShowcaseRoot(),
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      );
      await adapter.start(app.valueOrNull!);
      if (!update) goldens.addAll((jsonDecode(File(goldenPath).readAsStringSync()) as Map).cast<String, Object?>());
    });
    tearDownAll(() async {
      await adapter.stop();
      if (update) {
        final sorted = {for (final scenario in showcaseScenarios) scenario.name: goldens[scenario.name]};
        File(goldenPath).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(sorted)}\n');
      }
    });

    for (final scenario in showcaseScenarios) {
      final skip = decodesPath && scenario.keepsEscapes
          ? '$runtime decodes the path, so the escapes do not stay'
          : null;
      test(skip: skip, scenario.name, () async {
        final expected = update ? null : (goldens[scenario.name] as List?);
        if (!update && expected == null) fail('The scenario has no golden response. Set $updateVariable=1.');
        final snapshots = <Object?>[];
        for (final (index, step) in scenario.steps.indexed) {
          final want = expected == null ? null : _without(expected[index], adapter.transportHeaders);
          var got = await _snapshot(adapter, step);
          if (update && step.eventually) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            got = await _snapshot(adapter, step);
          }
          for (var i = 0; !update && step.eventually && i < 100 && jsonEncode(got) != jsonEncode(want); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            got = await _snapshot(adapter, step);
          }
          snapshots.add(got);
        }
        if (update) {
          goldens[scenario.name] = snapshots;
        } else {
          expect(snapshots, [
            for (final step in expected!) _without(step, adapter.transportHeaders),
          ], reason: '$runtime: ${scenario.name}');
        }
      });
    }
  });
}

/// Sends the [step], and gives its response as Data that the golden file can hold.
Future<Map<String, Object?>> _snapshot(AdapterUnderTest adapter, ScenarioStep step) async {
  if (step.eventually) await Future<void>.delayed(const Duration(milliseconds: 20));
  final response = await adapter.send(
    RawRequest(
      method: step.method,
      uri: Uri.parse(step.path),
      headers: Headers.of({'accept': 'application/json', ...step.headers}),
      body: step.body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(step.body!)),
      meta: const RequestMeta(requestId: RequestId('scenario'), source: 'test'),
    ),
  );
  final headers = <String, List<String>>{};
  for (final MapEntry(key: name, :value) in response.headers.entries) {
    final key = name.toLowerCase();
    if (_ignored.contains(key) || adapter.transportHeaders.contains(key)) continue;
    if (key == 'content-type' || key == 'content-encoding' || key == 'content-length') continue;
    (headers[key] ??= []).add(_normal(value));
  }
  var bytes = response.body.bytes ?? await response.body.stream!.fold<List<int>>([], (all, part) => all..addAll(part));
  if (response.body.contentEncoding == 'gzip') bytes = gzip.decode(bytes);
  return {
    'status': response.status,
    'headers': {for (final name in headers.keys.toList()..sort()) name: headers[name]},
    'contentType': response.body.contentType,
    'contentEncoding': response.body.contentEncoding,
    'body': _bodyOf(bytes, response.body.contentType),
  };
}

/// Gives the [bytes] as Data, by their [contentType].
Object? _bodyOf(List<int> bytes, String? contentType) {
  if (bytes.isEmpty) return null;
  final type = contentType?.split(';').first.trim() ?? '';
  final data = switch (type) {
    'application/json' || 'application/problem+json' => jsonDecode(utf8.decode(bytes)),
    'application/x-ndjson' => [for (final line in const LineSplitter().convert(utf8.decode(bytes))) jsonDecode(line)],
    'application/cbor' || 'application/problem+cbor' => {
      'cbor': '${const CborCodec().decode(Uint8List.fromList(bytes)).valueOrNull}',
    },
    _ when type.startsWith('text/') => utf8.decode(bytes),
    _ => {'base64': base64.encode(bytes)},
  };
  return jsonDecode(_normal(jsonEncode(data)));
}

/// Changes each value in [text] that differs between two runs or two runtimes: a signed cursor, the id of a
/// request, the id of an upload, and a time.
String _normal(String text) => text
    .replaceAll(RegExp(r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'), '<cursor>')
    .replaceAll(RegExp(r'"requestId":"[^"]*"'), '"requestId":"<request>"')
    .replaceAll(RegExp(r'upl_[A-Za-z0-9]+'), '<upload>')
    .replaceAll(RegExp(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z'), '<time>');

/// Gives the golden [step] without the response headers in [names]. The transport of a runtime adds these headers,
/// so the snapshot of that runtime does not have them.
Object? _without(Object? step, Set<String> names) => switch (step) {
  {'headers': final Map<String, Object?> headers} => {
    ...step as Map<String, Object?>,
    'headers': {
      for (final MapEntry(:key, :value) in headers.entries)
        if (!names.contains(key)) key: value,
    },
  },
  _ => step,
};
