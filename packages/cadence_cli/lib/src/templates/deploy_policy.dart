/// The IAM policy that a user needs to deploy the Terraform module of `cadence infra export`.
library;

/// The name of the file of the policy in the folder of the export.
const deployPolicyFile = 'deploy_policy.json';

/// The name of the file of the permissions boundary in the folder of the export.
const boundaryPolicyFile = 'boundary_policy.json';

/// Gives the IAM policy that lets a user apply and destroy the Terraform module for the [export].
///
/// The [name] is the variable `name` of the module: the prefix of each resource. The policy gives access only to the
/// resources with this prefix. If [name] is `*`, the policy gives access to the resources with each name. The
/// region and the account are `*`.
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
/// The user can make or change a role only if the role has the permissions boundary `<name>-boundary`. Thus a
/// policy that the user puts on a role gives no more access than the boundary. Make the boundary from
/// [boundaryPolicyOf] before the first deploy. The policy does not let the user change the boundary.
///
/// If [wildcard] is `true`, each statement for resources with the prefix gives all the actions of its service, for
/// example `sqs:*`. The policy is then shorter, but it also gives actions that Terraform does not use. These
/// statements stay exact:
///
/// - The statements of the roles. With `iam:*`, a user can remove the boundary of a role.
/// - The statements for all resources (`*`). With `lambda:*`, a user can change each function of the account.
Map<String, Object?> deployPolicyOf(Map<String, Object?> export, {String name = '*', bool wildcard = false}) {
  final parts = _partsOf(export);
  final statements = [
    ..._roleStatements(name, parts),
    ..._functionStatements(name),
    if (parts.queues) ..._queueStatements(name),
    if (parts.schedules) _scheduleStatement(name),
    if (parts.sockets) _tableStatement(name),
    _apiStatement(),
    _listStatement(parts),
    _logGroupStatement(name),
  ];
  return {'Version': '2012-10-17', 'Statement': wildcard ? statements.map(_wildcard).toList() : statements};
}

/// The parts of the export that need more permissions.
typedef _Parts = ({bool queues, bool schedules, bool sockets});

_Parts _partsOf(Map<String, Object?> export) => (
  queues: _hasItems(export['queues']),
  schedules: _hasItems(export['schedules']),
  sockets: _hasItems(export['webSocketApis']),
);

bool _hasItems(Object? value) => value is List && value.isNotEmpty;

Map<String, Object?> _statement(String sid, List<String> actions, Object resource, [Map<String, Object?>? condition]) =>
    {
      'Sid': sid,
      'Effect': 'Allow',
      'Action': actions,
      'Resource': resource,
      'Condition': ?condition,
    };

// The roles of the module: the role of the functions, and the role of the schedules if the export has schedules.
List<Map<String, Object?>> _roleStatements(String name, _Parts parts) {
  final roles = 'arn:aws:iam::*:role/$name-*';
  final bounded = {
    'StringLike': {'iam:PermissionsBoundary': _boundaryArn(name)},
  };
  return [
    _readRoleStatement(roles),
    _boundedRoleStatement(roles, bounded),
    _attachLogsStatement(roles, bounded),
    _passRoleStatement(roles, parts),
  ];
}

/// The ARN of the permissions boundary of the roles with the prefix [name].
String _boundaryArn(String name) => 'arn:aws:iam::*:policy/$name-boundary';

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
  bounded,
);

Map<String, Object?> _attachLogsStatement(String roles, Map<String, Object?> bounded) => _statement(
  'CadenceAttachLogs',
  const ['iam:AttachRolePolicy'],
  roles,
  {
    'ArnEquals': {'iam:PolicyARN': 'arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole'},
    ...bounded,
  },
);

Map<String, Object?> _passRoleStatement(String roles, _Parts parts) => _statement(
  'CadencePassRoles',
  const ['iam:PassRole'],
  roles,
  {
    'StringEquals': {
      'iam:PassedToService': ['lambda.amazonaws.com', if (parts.schedules) 'scheduler.amazonaws.com'],
    },
  },
);

List<Map<String, Object?>> _functionStatements(String name) => [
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
  ], 'arn:aws:lambda:*:*:function:$name-*'),
];

// AWS gives an event source mapping a random id. Thus its statement cannot use the prefix of the names.
List<Map<String, Object?>> _queueStatements(String name) => [
  _statement('CadenceQueues', const [
    'sqs:CreateQueue',
    'sqs:DeleteQueue',
    'sqs:GetQueueAttributes',
    'sqs:SetQueueAttributes',
    'sqs:GetQueueUrl',
    'sqs:ListQueueTags',
    'sqs:TagQueue',
    'sqs:UntagQueue',
  ], 'arn:aws:sqs:*:*:$name-*'),
  _statement('CadenceEventSourceMappings', const [
    'lambda:CreateEventSourceMapping',
    'lambda:GetEventSourceMapping',
    'lambda:UpdateEventSourceMapping',
    'lambda:DeleteEventSourceMapping',
    'lambda:ListEventSourceMappings',
  ], '*'),
  _statement('CadenceEventSourceMappingTags', const [
    'lambda:ListTags',
    'lambda:TagResource',
    'lambda:UntagResource',
  ], 'arn:aws:lambda:*:*:event-source-mapping:*'),
];

Map<String, Object?> _scheduleStatement(String name) => _statement('CadenceSchedules', const [
  'scheduler:CreateSchedule',
  'scheduler:GetSchedule',
  'scheduler:UpdateSchedule',
  'scheduler:DeleteSchedule',
], 'arn:aws:scheduler:*:*:schedule/default/$name-*');

Map<String, Object?> _tableStatement(String name) => _statement('CadenceConnectionsTable', const [
  'dynamodb:CreateTable',
  'dynamodb:DeleteTable',
  'dynamodb:DescribeTable',
  'dynamodb:DescribeTimeToLive',
  'dynamodb:UpdateTimeToLive',
  'dynamodb:DescribeContinuousBackups',
  'dynamodb:ListTagsOfResource',
  'dynamodb:TagResource',
  'dynamodb:UntagResource',
], 'arn:aws:dynamodb:*:*:table/$name-*');

// API Gateway gives each API a random id. Thus the statement cannot use the prefix of the names. API Gateway also
// checks `apigateway:TagResource` when it makes a stage with tags. The HTTP methods do not give that action.
Map<String, Object?> _apiStatement() => _statement(
  'CadenceApis',
  const [
    'apigateway:GET',
    'apigateway:POST',
    'apigateway:PUT',
    'apigateway:PATCH',
    'apigateway:DELETE',
    'apigateway:TagResource',
  ],
  const ['arn:aws:apigateway:*::/apis', 'arn:aws:apigateway:*::/apis/*', 'arn:aws:apigateway:*::/tags/*'],
);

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

Map<String, Object?> _logGroupStatement(String name) => _statement('CadenceLogGroups', const [
  'logs:DeleteLogGroup',
  'logs:ListTagsForResource',
], 'arn:aws:logs:*:*:log-group:/aws/lambda/$name-*');

/// The statements that stay exact with the wildcard option: the statements of the roles.
const _exactStatements = {'CadenceRoles', 'CadenceBoundedRoles', 'CadenceAttachLogs', 'CadencePassRoles'};

/// Gives the [statement] with one action for each service, for example `sqs:*`. A statement of the roles or of all
/// resources (`*`) stays exact.
Map<String, Object?> _wildcard(Map<String, Object?> statement) {
  if (_exactStatements.contains(statement['Sid']) || statement['Resource'] == '*') return statement;
  final services = {for (final action in statement['Action']! as List<String>) action.split(':').first};
  return {
    ...statement,
    'Action': [for (final service in services) '$service:*'],
  };
}

/// Gives the permissions boundary of the roles of the Terraform module with the prefix [name].
///
/// Make it as a managed policy with the name `<name>-boundary` before the first deploy. Then give its ARN to the
/// variable `permissions_boundary` of the module. The boundary is the most access that a role of the module can get.
/// It lets the functions:
///
/// - write their logs, and use the queues and the table of the connections with the prefix;
/// - send messages to the clients of each WebSocket API, and start the functions with the prefix;
/// - read each secret, parameter and key. The ARNs of the secrets and the parameters are variables of the module.
///
/// If the functions use other resources, for example a table of the app, add them to the boundary too.
Map<String, Object?> boundaryPolicyOf({String name = '*'}) => {
  'Version': '2012-10-17',
  'Statement': [
    _statement('CadenceLogs', _logActions, 'arn:aws:logs:*:*:log-group:/aws/lambda/$name-*'),
    _statement('CadenceQueues', _queueActions, 'arn:aws:sqs:*:*:$name-*'),
    _statement('CadenceConnections', _connectionActions, 'arn:aws:dynamodb:*:*:table/$name-*'),
    _statement('CadenceSockets', const ['execute-api:ManageConnections'], 'arn:aws:execute-api:*:*:*'),
    _statement('CadenceInvoke', const ['lambda:InvokeFunction'], 'arn:aws:lambda:*:*:function:$name-*'),
    _statement('CadenceConfig', _configActions, '*'),
  ],
};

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
