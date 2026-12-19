/// The IAM policy that a user needs to deploy the Terraform module of `cadence infra export`.
library;

/// The `name` and the `suffix` of the resources of the Terraform module. The suffix can be the empty text.
typedef ResourceNames = ({String name, String suffix});

/// The options of the policies: the [ResourceNames], the partition of AWS, and whether the policy to deploy gives all the
/// actions of each service.
typedef PolicyOptions = ({ResourceNames names, String partition, bool wildcard});

/// The options of the policies for the resources with each name in the standard partition.
const PolicyOptions defaultPolicyOptions = (names: (name: '*', suffix: ''), partition: 'aws', wildcard: false);

/// The partitions of AWS: the standard regions, the regions of China and the regions of GovCloud.
const awsPartitions = {'aws', 'aws-cn', 'aws-us-gov'};

/// The name of the file of the policy in the folder of the export.
const deployPolicyFile = 'deploy_policy.json';

/// The name of the file of the permissions boundary in the folder of the export.
const boundaryPolicyFile = 'boundary_policy.json';

/// Gives the IAM policy that lets a user apply and destroy the Terraform module for the [export].
///
/// The [name] is the variable `name` of the module: the prefix of each resource. The policy gives access only to the
/// resources with this prefix. If [name] is `*`, the policy gives access to the resources with each name. If you
/// give a [suffix], the variable `suffix` of the module, each resource name must also end with `-<suffix>`. The
/// region and the account are `*`. The ARNs have the [partition]. IAM accepts no `*` there.
///
/// The policy has a statement only for the parts that the [export] has:
///
/// - Each export: the role and the functions of Lambda, and the HTTP API.
/// - Queues: the SQS queues, and the event source mappings that connect them to the jobs function.
/// - Schedules: the schedules of EventBridge Scheduler, and their role.
/// - WebSocket APIs: the DynamoDB table of the connections.
///
/// The policy also lets the user tag each resource, read the tags, and list the resources, for example to find each
/// resource with `tag:GetResources`. It also lets the user delete the log groups that Lambda makes for the functions.
/// Terraform does not delete these log groups.
///
/// The user can make or change a role only if the role has the permissions boundary `<name>-boundary`, or
/// `<name>-boundary-<suffix>` with a [suffix]. Thus a
/// policy that the user puts on a role gives no more access than the boundary. Make the boundary from
/// [boundaryPolicyOf] before the first deploy. The policy does not let the user change the boundary.
///
/// If [wildcard] is `true`, each statement for resources with the prefix gives all the actions of its service, for
/// example `sqs:*`. The policy is then shorter, but it also gives actions that Terraform does not use. These
/// statements stay exact:
///
/// - The statements of the roles. With `iam:*`, a user can remove the boundary of a role.
/// - The statements of the APIs. With `apigateway:*`, a user can delete each API of the account.
/// - The statements for all resources (`*`). With `lambda:*`, a user can change each function of the account.
Map<String, Object?> deployPolicyOf(
  Map<String, Object?> export, {
  String name = '*',
  String suffix = '',
  String partition = 'aws',
  bool wildcard = false,
}) {
  final (parts, scope) = (_partsOf(export), _scopeOf(name, suffix));
  final statements = [
    ..._roleStatements(scope, _boundaryArn(name, suffix), parts),
    ..._functionStatements(scope),
    if (parts.queues) ..._queueStatements(scope),
    if (parts.schedules) _scheduleStatement(scope),
    if (parts.sockets) _tableStatement(scope),
    ..._apiStatements(name, suffix),
    _listStatement(parts),
    _logGroupStatement(scope),
  ];
  return _policyIn(partition, wildcard ? statements.map(_wildcard).toList() : statements);
}

/// Gives the policy with the [statements], with the [partition] in place of `aws` in each ARN.
Map<String, Object?> _policyIn(String partition, List<Map<String, Object?>> statements) => {
  'Version': '2012-10-17',
  'Statement': [for (final statement in statements) _partitioned(partition, statement)],
};

/// Gives the [value] of a policy with the [partition] in place of `aws` in each ARN.
T _partitioned<T extends Object?>(String partition, T value) =>
    switch (value) {
          final String text => text.replaceFirst(RegExp('^arn:aws:'), 'arn:$partition:'),
          final List<String> texts => [for (final text in texts) _partitioned(partition, text)],
          final Map<String, Object?> map => map.map((key, value) => MapEntry(key, _partitioned(partition, value))),
          _ => value,
        }
        as T;

/// Gives the pattern of the names of the resources: `<name>-*`, or `<name>-*-<suffix>` with a [suffix].
String _scopeOf(String name, String suffix) => suffix.isEmpty ? '$name-*' : '$name-*-$suffix';

/// Gives the ARN of the log groups of the functions with the names of [scope]. If [scope] ends with `*`, the ARN
/// also matches the streams of the groups. Else, gives the ARN of the groups and the ARN of their streams.
Object _logGroupsOf(String scope) {
  final groups = 'arn:aws:logs:*:*:log-group:/aws/lambda/$scope';
  return scope.endsWith('*') ? groups : [groups, '$groups:*'];
}

/// The parts of the export that need more permissions.
typedef _Parts = ({bool queues, bool schedules, bool sockets});

_Parts _partsOf(Map<String, Object?> export) => (
  queues: _hasItems(export['queues']),
  schedules: _hasItems(export['schedules']),
  sockets: _hasItems(export['webSocketApis']),
);

bool _hasItems(Object? value) => value is List && value.isNotEmpty;

Map<String, Object?> _statement(String sid, List<String> actions, Object resource, {Map<String, Object?>? when}) => {
  'Sid': sid,
  'Effect': 'Allow',
  'Action': actions,
  'Resource': resource,
  'Condition': ?when,
};

// The roles of the module: the role of the functions, and the role of the schedules if the export has schedules.
List<Map<String, Object?>> _roleStatements(String scope, String boundary, _Parts parts) {
  final roles = 'arn:aws:iam::*:role/$scope';
  final bounded = {
    'StringLike': {'iam:PermissionsBoundary': boundary},
  };
  return [
    _readRoleStatement(roles),
    _boundedRoleStatement(roles, bounded),
    _attachLogsStatement(roles, bounded),
    _passRoleStatement(roles, parts),
  ];
}

/// The ARN of the permissions boundary of the roles with the prefix [name] and the [suffix].
String _boundaryArn(String name, String suffix) =>
    'arn:aws:iam::*:policy/$name-boundary${suffix.isEmpty ? '' : '-$suffix'}';

// These actions do not change the access of a role. The trust policies of the module do not change. Thus the policy
// does not give `iam:UpdateAssumeRolePolicy`.
Map<String, Object?> _readRoleStatement(String roles) => _statement('CadenceRoles', const [
  'iam:GetRole',
  'iam:DeleteRole',
  'iam:TagRole',
  'iam:UntagRole',
  'iam:ListRoleTags',
  'iam:ListRolePolicies',
  'iam:ListAttachedRolePolicies',
  'iam:ListInstanceProfilesForRole',
  'iam:GetRolePolicy',
], roles);

// These actions change the access of a role. Each needs the permissions boundary on the role.
Map<String, Object?> _boundedRoleStatement(String roles, Map<String, Object?> bounded) => _statement(
  'CadenceBoundedRoles',
  const [
    'iam:CreateRole',
    'iam:PutRolePermissionsBoundary',
    'iam:PutRolePolicy',
    'iam:DeleteRolePolicy',
    'iam:DetachRolePolicy',
  ],
  roles,
  when: bounded,
);

Map<String, Object?> _attachLogsStatement(String roles, Map<String, Object?> bounded) => _statement(
  'CadenceAttachLogs',
  const ['iam:AttachRolePolicy'],
  roles,
  when: {
    'ArnEquals': {'iam:PolicyARN': 'arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole'},
    ...bounded,
  },
);

Map<String, Object?> _passRoleStatement(String roles, _Parts parts) => _statement(
  'CadencePassRoles',
  const ['iam:PassRole'],
  roles,
  when: {
    'StringEquals': {
      'iam:PassedToService': ['lambda.amazonaws.com', if (parts.schedules) 'scheduler.amazonaws.com'],
    },
  },
);

List<Map<String, Object?>> _functionStatements(String scope) => [
  _statement('CadenceFunctions', const [
    'lambda:CreateFunction',
    'lambda:DeleteFunction',
    'lambda:GetFunction',
    'lambda:GetFunctionConfiguration',
    'lambda:GetFunctionCodeSigningConfig',
    'lambda:GetFunctionConcurrency',
    'lambda:ListVersionsByFunction',
    'lambda:UpdateFunctionCode',
    'lambda:UpdateFunctionConfiguration',
    'lambda:AddPermission',
    'lambda:RemovePermission',
    'lambda:GetPolicy',
    'lambda:TagResource',
    'lambda:UntagResource',
    'lambda:ListTags',
  ], 'arn:aws:lambda:*:*:function:$scope'),
];

List<Map<String, Object?>> _queueStatements(String scope) => [
  _statement('CadenceQueues', const [
    'sqs:CreateQueue',
    'sqs:DeleteQueue',
    'sqs:GetQueueAttributes',
    'sqs:SetQueueAttributes',
    'sqs:GetQueueUrl',
    'sqs:ListQueueTags',
    'sqs:TagQueue',
    'sqs:UntagQueue',
  ], 'arn:aws:sqs:*:*:$scope'),
  ..._mappingStatements(scope),
];

// AWS gives an event source mapping a random id, so its ARN does not have the prefix of the names. Thus a change needs a
// function with the prefix. A read has no such condition: Terraform reads a mapping after the delete, and a mapping that
// does not exist has no function. With the condition, AWS refuses that read.
List<Map<String, Object?>> _mappingStatements(String scope) => [
  _statement(
    'CadenceEventSourceMappings',
    [
      for (final verb in const ['Create', 'Update', 'Delete']) 'lambda:${verb}EventSourceMapping',
    ],
    '*',
    when: {
      'ArnLike': {'lambda:FunctionArn': 'arn:aws:lambda:*:*:function:$scope'},
    },
  ),
  _statement('CadenceReadEventSourceMappings', const [
    'lambda:GetEventSourceMapping',
    'lambda:ListEventSourceMappings',
  ], '*'),
  _statement('CadenceEventSourceMappingTags', const [
    'lambda:ListTags',
    'lambda:TagResource',
    'lambda:UntagResource',
  ], 'arn:aws:lambda:*:*:event-source-mapping:*'),
];

Map<String, Object?> _scheduleStatement(String scope) => _statement('CadenceSchedules', const [
  'scheduler:CreateSchedule',
  'scheduler:GetSchedule',
  'scheduler:UpdateSchedule',
  'scheduler:DeleteSchedule',
], 'arn:aws:scheduler:*:*:schedule/default/$scope');

Map<String, Object?> _tableStatement(String scope) => _statement('CadenceConnectionsTable', const [
  'dynamodb:CreateTable',
  'dynamodb:DeleteTable',
  'dynamodb:DescribeTable',
  'dynamodb:DescribeTimeToLive',
  'dynamodb:UpdateTimeToLive',
  'dynamodb:DescribeContinuousBackups',
  'dynamodb:ListTagsOfResource',
  'dynamodb:TagResource',
  'dynamodb:UntagResource',
], 'arn:aws:dynamodb:*:*:table/$scope');

// API Gateway gives each API a random id, so an ARN does not have the prefix of the names. Thus the update and the delete
// of an API need an API with a name of the module. AWS has no such condition for the parts of an API: its routes, its
// integrations and its stages. API Gateway also checks `apigateway:TagResource` when it makes a stage with tags. The HTTP
// methods do not give that action.
List<Map<String, Object?>> _apiStatements(String name, String suffix) => [
  _statement(
    'CadenceApis',
    const ['apigateway:GET', 'apigateway:POST', 'apigateway:TagResource'],
    const [_apis, '$_apis/*', _apiTags],
  ),
  _statement(
    'CadenceApiParts',
    const ['apigateway:PUT', 'apigateway:PATCH', 'apigateway:DELETE'],
    const ['$_apis/*/*', _apiTags],
  ),
  _statement(
    'CadenceNamedApis',
    const ['apigateway:PATCH', 'apigateway:DELETE'],
    '$_apis/*',
    when: {
      'StringLike': {'apigateway:Resource/ApiName': _apiNames(name, suffix)},
    },
  ),
];

const _apis = 'arn:aws:apigateway:*::/apis';
const _apiTags = 'arn:aws:apigateway:*::/tags/*';

/// Gives the patterns of the names of the APIs: the HTTP API has the [name] with no part, and a WebSocket API has a part.
List<String> _apiNames(String name, String suffix) => [
  if (suffix.isEmpty) name else '$name-$suffix',
  _scopeOf(name, suffix),
];

// The list actions do not take a resource ARN. Thus the statement uses `*`. These actions only read.
Map<String, Object?> _listStatement(_Parts parts) => _statement('CadenceList', [
  'tag:GetResources',
  'iam:ListRoles',
  'lambda:ListFunctions',
  'logs:DescribeLogGroups',
  if (parts.queues) 'sqs:ListQueues',
  if (parts.schedules) 'scheduler:ListSchedules',
  if (parts.sockets) 'dynamodb:ListTables',
], '*');

Map<String, Object?> _logGroupStatement(String scope) => _statement('CadenceLogGroups', const [
  'logs:DeleteLogGroup',
  'logs:ListTagsForResource',
], _logGroupsOf(scope));

/// The statements that stay exact with the wildcard option: the statements of the roles and of the APIs.
const _exactStatements = {
  ...{'CadenceRoles', 'CadenceBoundedRoles', 'CadenceAttachLogs', 'CadencePassRoles'},
  ...{'CadenceApis', 'CadenceApiParts', 'CadenceNamedApis'},
};

/// Gives the [statement] with one action for each service, for example `sqs:*`. A statement of the roles, of the
/// APIs or of all resources (`*`) stays exact.
Map<String, Object?> _wildcard(Map<String, Object?> statement) {
  if (_exactStatements.contains(statement['Sid']) || statement['Resource'] == '*') return statement;
  final services = {for (final action in statement['Action']! as List<String>) action.split(':').first};
  return {
    ...statement,
    'Action': [for (final service in services) '$service:*'],
  };
}

/// Gives the permissions boundary of the roles of the Terraform module with the prefix [name] and the [suffix].
///
/// Make it as a managed policy with the name `<name>-boundary`, or `<name>-boundary-<suffix>` with a [suffix],
/// before the first deploy. Then give its ARN to the
/// variable `permissions_boundary` of the module. The boundary is the most access that a role of the module can get.
/// It lets the functions:
///
/// - write their logs, and use the queues and the table of the connections with the prefix;
/// - send messages to the clients of each WebSocket API, and start the functions with the prefix;
/// - read each secret, parameter and key. The ARNs of the secrets and the parameters are variables of the module.
///
/// If the functions use other resources, for example a table of the app, add them to the boundary too. The ARNs have the
/// [partition].
Map<String, Object?> boundaryPolicyOf({String name = '*', String suffix = '', String partition = 'aws'}) =>
    _policyIn(partition, _boundaryStatements(_scopeOf(name, suffix)));

List<Map<String, Object?>> _boundaryStatements(String scope) => [
  _statement('CadenceLogs', _logActions, _logGroupsOf(scope)),
  _statement('CadenceQueues', _queueActions, 'arn:aws:sqs:*:*:$scope'),
  _statement('CadenceConnections', _connectionActions, 'arn:aws:dynamodb:*:*:table/$scope'),
  _statement('CadenceSockets', const ['execute-api:ManageConnections'], 'arn:aws:execute-api:*:*:*'),
  _statement('CadenceInvoke', const ['lambda:InvokeFunction'], 'arn:aws:lambda:*:*:function:$scope'),
  _statement('CadenceConfig', _configActions, '*'),
];

const _logActions = ['logs:CreateLogGroup', 'logs:CreateLogStream', 'logs:PutLogEvents'];

const _queueActions = [
  'sqs:SendMessage',
  'sqs:ReceiveMessage',
  'sqs:DeleteMessage',
  'sqs:GetQueueAttributes',
  'sqs:ChangeMessageVisibility',
];

const _connectionActions = ['dynamodb:GetItem', 'dynamodb:PutItem', 'dynamodb:DeleteItem'];

const _configActions = [
  'secretsmanager:GetSecretValue',
  'ssm:GetParameter',
  'ssm:GetParameters',
  'ssm:GetParametersByPath',
  'kms:Decrypt',
];
