import 'package:cadence_cli/src/templates/deploy_policy.dart';
import 'package:test/test.dart';

/// The statements of the [policy], by their `Sid`.
Map<String, Map<String, Object?>> _bySid(Map<String, Object?> policy) => {
  for (final statement in (policy['Statement']! as List).cast<Map<String, Object?>>())
    statement['Sid']! as String: statement,
};

const _http = <String, Object?>{
  'functions': <Object?>[],
  'webSocketApis': <Object?>[],
  'queues': <Object?>[],
  'schedules': <Object?>[],
};

const _everything = <String, Object?>{
  'functions': <Object?>[],
  'webSocketApis': [
    {'endpoint': 'Chat'},
  ],
  'queues': [
    {'name': 'standard'},
  ],
  'schedules': [
    {'job': 'cadence.outbox_relay'},
  ],
};

void main() {
  test('an export with only HTTP routes needs the roles, the functions and the APIs', () {
    final policy = deployPolicyOf(_http, name: 'shop');
    expect(policy['Version'], '2012-10-17');
    expect(_bySid(policy).keys, [
      'CadenceRoles',
      'CadenceAttachLogs',
      'CadencePassRoles',
      'CadenceFunctions',
      'CadenceApis',
      'CadenceList',
      'CadenceLogGroups',
    ]);
    expect(_bySid(policy)['CadenceFunctions']!['Resource'], 'arn:aws:lambda:*:*:function:shop-*');
    expect(_bySid(policy)['CadencePassRoles']!['Condition'], {
      'StringEquals': {
        'iam:PassedToService': ['lambda.amazonaws.com'],
      },
    });
  });

  test('queues, schedules and sockets each add their statements', () {
    final statements = _bySid(deployPolicyOf(_everything, name: 'shop'));
    expect(
      statements.keys,
      containsAll([
        'CadenceQueues',
        'CadenceEventSourceMappings',
        'CadenceEventSourceMappingTags',
        'CadenceSchedules',
        'CadenceConnectionsTable',
      ]),
    );
    expect(statements['CadenceQueues']!['Resource'], 'arn:aws:sqs:*:*:shop-*');
    expect(statements['CadenceApis']!['Action'], contains('apigateway:TagResource'));
    expect(
      statements['CadenceList']!['Action'],
      containsAll(['tag:GetResources', 'sqs:ListQueues', 'scheduler:ListSchedules', 'dynamodb:ListTables']),
    );
    expect(statements['CadenceEventSourceMappingTags']!['Action'], contains('lambda:ListTags'));
    expect(statements['CadenceSchedules']!['Resource'], 'arn:aws:scheduler:*:*:schedule/default/shop-*');
    expect(statements['CadenceConnectionsTable']!['Resource'], 'arn:aws:dynamodb:*:*:table/shop-*');
    expect(
      (statements['CadencePassRoles']!['Condition']! as Map)['StringEquals'],
      {
        'iam:PassedToService': ['lambda.amazonaws.com', 'scheduler.amazonaws.com'],
      },
    );
  });

  test('an export with only HTTP routes lists no queues, schedules or tables', () {
    expect(_bySid(deployPolicyOf(_http))['CadenceList']!['Action'], [
      'tag:GetResources',
      'iam:ListRoles',
      'lambda:ListFunctions',
      'logs:DescribeLogGroups',
    ]);
  });

  test('with the wildcard option, each statement of named resources gives all the actions of its service', () {
    final exact = _bySid(deployPolicyOf(_everything, name: 'shop'));
    final short = _bySid(deployPolicyOf(_everything, name: 'shop', wildcard: true));
    expect(short.keys, exact.keys);
    expect(short['CadenceFunctions']!['Action'], ['lambda:*']);
    expect(short['CadenceQueues']!['Action'], ['sqs:*']);
    expect(short['CadenceConnectionsTable']!['Action'], ['dynamodb:*']);
    expect(short['CadenceApis']!['Action'], ['apigateway:*']);
    expect(short['CadenceFunctions']!['Resource'], exact['CadenceFunctions']!['Resource']);
    for (final sid in [
      'CadenceRoles',
      'CadenceAttachLogs',
      'CadencePassRoles',
      'CadenceEventSourceMappings',
      'CadenceList',
    ]) {
      expect(short[sid], exact[sid], reason: '$sid stays exact');
    }
  });

  test('without a name, the policy gives access to the resources with each name', () {
    final statements = _bySid(deployPolicyOf(_http));
    expect(statements['CadenceRoles']!['Resource'], 'arn:aws:iam::*:role/*-*');
    expect(statements.values.where((statement) => statement.containsKey('Condition')), hasLength(2));
  });
}
