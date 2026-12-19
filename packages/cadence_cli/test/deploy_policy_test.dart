import 'dart:convert';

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
      'CadenceBoundedRoles',
      'CadenceAttachLogs',
      'CadencePassRoles',
      'CadenceFunctions',
      'CadenceApis',
      'CadenceApiParts',
      'CadenceNamedApis',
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
        'CadenceReadEventSourceMappings',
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
    expect(short['CadenceFunctions']!['Resource'], exact['CadenceFunctions']!['Resource']);
    for (final sid in [
      'CadenceRoles',
      'CadenceBoundedRoles',
      'CadenceAttachLogs',
      'CadencePassRoles',
      'CadenceApis',
      'CadenceApiParts',
      'CadenceNamedApis',
      'CadenceEventSourceMappings',
      'CadenceList',
    ]) {
      expect(short[sid], exact[sid], reason: '$sid stays exact');
    }
  });

  test('without a name, the policy gives access to the resources with each name', () {
    final statements = _bySid(deployPolicyOf(_http));
    expect(statements['CadenceRoles']!['Resource'], 'arn:aws:iam::*:role/*-*');
    expect(statements.values.where((statement) => statement.containsKey('Condition')), hasLength(4));
    expect(
      (statements['CadenceBoundedRoles']!['Condition']! as Map)['StringLike'],
      {'iam:PermissionsBoundary': 'arn:aws:iam::*:policy/*-boundary'},
    );
  });

  test('each action that changes the access of a role needs the permissions boundary', () {
    final statements = _bySid(deployPolicyOf(_everything, name: 'shop'));
    const boundary = {'iam:PermissionsBoundary': 'arn:aws:iam::*:policy/shop-boundary'};
    expect(statements['CadenceBoundedRoles']!['Action'], containsAll(['iam:CreateRole', 'iam:PutRolePolicy']));
    expect((statements['CadenceBoundedRoles']!['Condition']! as Map)['StringLike'], boundary);
    expect((statements['CadenceAttachLogs']!['Condition']! as Map)['StringLike'], boundary);
    final free = [
      for (final statement in statements.values)
        if (!(statement['Condition'] as Map? ?? {}).containsKey('StringLike')) ...statement['Action']! as List<String>,
    ];
    for (final action in [
      'iam:CreateRole',
      'iam:PutRolePolicy',
      'iam:AttachRolePolicy',
      'iam:UpdateAssumeRolePolicy',
      'iam:DeleteRolePermissionsBoundary',
      'iam:CreatePolicyVersion',
    ]) {
      expect(free, isNot(contains(action)), reason: action);
    }
  });

  test('a change of an event source mapping needs a function of the module, and a read does not', () {
    final statements = _bySid(deployPolicyOf(_everything, name: 'shop'));
    expect(statements['CadenceEventSourceMappings']!['Condition'], {
      'ArnLike': {'lambda:FunctionArn': 'arn:aws:lambda:*:*:function:shop-*'},
    });
    expect(statements['CadenceReadEventSourceMappings']!['Action'], [
      'lambda:GetEventSourceMapping',
      'lambda:ListEventSourceMappings',
    ]);
  });

  test('the update and the delete of an API need a name of the module', () {
    final statements = _bySid(deployPolicyOf(_everything, name: 'shop', suffix: 'dev'));
    expect(statements['CadenceNamedApis']!['Condition'], {
      'StringLike': {
        'apigateway:Resource/ApiName': ['shop-dev', 'shop-*-dev'],
      },
    });
    for (final statement in statements.values.where((statement) => !statement.containsKey('Condition'))) {
      final changes = {'apigateway:PUT', 'apigateway:PATCH', 'apigateway:DELETE'}.intersection({
        ...statement['Action']! as List<String>,
      });
      final resources = statement['Resource'];
      if (changes.isNotEmpty) expect(resources, isNot(contains('arn:aws:apigateway:*::/apis/*')));
    }
  });

  test('with a suffix, each name of the policies ends with the suffix', () {
    final policy = jsonEncode(deployPolicyOf(_everything, name: 'shop', suffix: 'dev'));
    final names = RegExp(r'shop-[^"]*').allMatches(policy).map((match) => match[0]!).toSet();
    expect(names, contains('shop-*-dev'));
    expect(names, contains('shop-boundary-dev'));
    expect(names.where((name) => !name.endsWith('-dev') && !name.endsWith('-dev:*')), isEmpty);
    expect(policy, contains('log-group:/aws/lambda/shop-*-dev:*'));
    final boundary = _bySid(boundaryPolicyOf(name: 'shop', suffix: 'dev'));
    expect(boundary['CadenceQueues']!['Resource'], 'arn:aws:sqs:*:*:shop-*-dev');
    expect(boundary['CadenceInvoke']!['Resource'], 'arn:aws:lambda:*:*:function:shop-*-dev');
  });

  test('the boundary gives the roles only the resources with the prefix, and the configuration', () {
    final statements = _bySid(boundaryPolicyOf(name: 'shop'));
    expect(statements['CadenceLogs']!['Resource'], 'arn:aws:logs:*:*:log-group:/aws/lambda/shop-*');
    expect(statements['CadenceQueues']!['Resource'], 'arn:aws:sqs:*:*:shop-*');
    expect(statements['CadenceConnections']!['Resource'], 'arn:aws:dynamodb:*:*:table/shop-*');
    expect(statements['CadenceInvoke']!['Resource'], 'arn:aws:lambda:*:*:function:shop-*');
    final actions = [for (final statement in statements.values) ...statement['Action']! as List<String>];
    expect(actions.where((action) => action.startsWith('iam:') || action.endsWith('*')), isEmpty);
  });
}
