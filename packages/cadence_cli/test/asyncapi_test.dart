import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/asyncapi.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// The Data of the description of an event with a personal actor.
final _viewed = const SchemaDescription(
  'object',
  name: 'ProductViewed',
  constraints: {
    'required': ['productId', 'actor'],
  },
  children: {
    'productId': SchemaDescription('string'),
    'actor': SchemaDescription('string', constraints: {'personal': true}),
  },
).toData();

final _created = const SchemaDescription(
  'object',
  name: 'ProductCreated',
  children: {'productId': SchemaDescription('string')},
).toData();

FakeAppRunner _export({String? namespace}) => FakeAppRunner(
  Pass({
    'issues': const <Object?>[],
    'namespace': ?namespace,
    'versions': {'1': <String, Object?>{}, '2': <String, Object?>{}},
    'events': [
      {'name': 'ProductViewed', 'delivery': 'afterCommit', 'analytics': true, 'schema': _viewed},
      {'name': 'ProductCreated', 'delivery': 'outbox', 'analytics': false, 'schema': _created},
    ],
  }),
);

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  test('with the namespace of the app, the keys of each message have the namespace', () async {
    expect(await cli(const ['openapi', '--asyncapi'], _export(namespace: 'shop')), exitOk, reason: '$err');
    final text = out.toString();
    expect(text, allOf(contains('"x-shop-delivery"'), contains('"x-shop-analytics"')));
    expect(text, isNot(contains('x-cadence')));
  });

  test('the export runner gives the namespace of the app', () async {
    final runner = _export();
    await cli(const ['openapi', '--asyncapi'], runner);
    expect(runner.runs.single.$2, contains("'namespace': app.namespace"));
  });

  test('the export runner gives the outbox and analytics routes as events', () async {
    final runner = _export();
    await cli(const ['openapi', '--asyncapi'], runner);
    final (_, source) = runner.runs.single;
    expect(source, contains('route.describe() ?? route.describeAnalytics()'));
    expect(source, contains("'delivery': route.delivery.name"));
  });

  group('--asyncapi', () {
    late Map<String, Object?> document;
    late Map<String, Object?> components;
    setUp(() async {
      expect(await cli(const ['openapi', '--asyncapi'], _export()), exitOk, reason: '$err');
      document = jsonDecode(out.toString()) as Map<String, Object?>;
      components = document['components']! as Map<String, Object?>;
    });

    test('writes one AsyncAPI 3.0 document with a channel for each event', () {
      expect(document['asyncapi'], '3.0.0');
      expect(document['info'], {'title': 'shop_service', 'version': '2'});
      expect((document['channels']! as Map).keys, ['ProductCreated', 'ProductViewed']);
    });

    test('writes an operation for each event', () {
      expect((document['operations']! as Map)['sendProductViewed'], {
        'action': 'send',
        'channel': {r'$ref': '#/channels/ProductViewed'},
        'messages': [
          {r'$ref': '#/channels/ProductViewed/messages/ProductViewed'},
        ],
      });
    });

    test('writes a message for each event, with its delivery and its analytics', () {
      final message = (components['messages']! as Map)['ProductViewed'] as Map;
      expect(message['payload'], {r'$ref': '#/components/schemas/ProductViewed'});
      expect((message['x-cadence-delivery'], message['x-cadence-analytics']), ('afterCommit', true));
    });

    test('writes the schema of each event, with the personal fields', () {
      final schema = (components['schemas']! as Map)['ProductViewed'] as Map;
      expect(jsonEncode(schema), contains('"personal":true'));
    });
  });

  test('--asyncapi with --version and --out writes the document of that version to the file', () async {
    final file = '${dir.path}/asyncapi.json';
    expect(await cli(['openapi', '--asyncapi', '--api-version', '1', '--out', file], _export()), exitOk);
    final document = jsonDecode(await File(file).readAsString()) as Map<String, Object?>;
    expect((document['info']! as Map)['version'], '1');
    expect(out.toString(), contains('Wrote $file'));
  });

  test('the topic of a route of EffectRoute.publish is the address of its channel', () async {
    final runner = _export();
    await cli(const ['openapi', '--asyncapi'], runner);
    expect(runner.runs.single.$2, contains("'topic': ?route.topic"));
    final document = asyncApiDocument(
      [
        {'name': 'ProductCreated', 'delivery': 'outbox', 'topic': 'shop-events', 'schema': _created},
        {'name': 'ProductViewed', 'delivery': 'afterCommit', 'analytics': true, 'schema': _viewed},
      ],
      title: 'shop',
      version: '1',
    );
    final channels = document['channels']! as Map<String, Object?>;
    expect((channels['ProductCreated']! as Map)['address'], 'shop-events');
    expect((channels['ProductViewed']! as Map)['address'], 'ProductViewed');
  });

  test('an app with no events gives a document with no channels', () {
    final document = asyncApiDocument(const [], title: 'shop', version: '1');
    expect(document['channels'], isEmpty);
    expect(document['components'], {'messages': <String, Object?>{}, 'schemas': <String, Object?>{}});
  });
}
