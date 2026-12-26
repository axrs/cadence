/// The CDK and Terraform templates of `cadence infra export`. Each template reads `cadence.infra.json` next to it.
library;

/// The name of the JSON export next to a template.
const infraJsonFile = 'cadence.infra.json';

/// The CDK construct (TypeScript) of `cadence infra export --format cdk`.
const cdkTemplate = r'''
// The `cadence infra export` command wrote this file. Do not change it. Run the command again to write it again.
//
// The construct reads cadence.infra.json next to this file, and makes:
// - one Lambda function for each function of `lambda.functions` in cadence.yaml, with CADENCE_SERVE=http;
// - one HTTP API, with a route for each route key, and the authorizer on each route that requires authentication;
// - for each job queue, an SQS queue, a dead-letter queue and an event source on the jobs function;
// - for each scheduled job, an EventBridge Scheduler schedule that invokes the jobs function (CADENCE_SERVE=jobs);
// - for each socket endpoint, a WebSocket API with the routes $connect, $default and $disconnect to its function,
//   a stage, and a DynamoDB table of the connections. The function of the socket gets CADENCE_SOCKET_ENDPOINT, the
//   callback URL in AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI, the table in CADENCE_CONNECTIONS_TABLE, and the
//   permission to send. With one WebSocket API, each function and the jobs function can also send to its sockets;
// - with `disableExecuteApiEndpoint`, no default address (execute-api) of the HTTP API and of each WebSocket API.
//   Then give the callback URL of each WebSocket API on its custom domain in `socketCallbackUrls`;
// - for each secret of Secrets Manager and each path of SSM Parameter Store in the props, an environment variable
//   and the permission to read it, on each function.
//
// Each resource that takes tags gets the tag env = <env>. With `name`, a queue is <name>-<queue>, or
// <name>-<queue>-<suffix> with `suffix`.
import * as fs from 'fs';
import * as path from 'path';
import { Duration, RemovalPolicy, Stack, Tags } from 'aws-cdk-lib';
import * as apigw from 'aws-cdk-lib/aws-apigatewayv2';
import * as integrations from 'aws-cdk-lib/aws-apigatewayv2-integrations';
import * as dynamodb from 'aws-cdk-lib/aws-dynamodb';
import * as iam from 'aws-cdk-lib/aws-iam';
import * as kms from 'aws-cdk-lib/aws-kms';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import * as sources from 'aws-cdk-lib/aws-lambda-event-sources';
import * as scheduler from 'aws-cdk-lib/aws-scheduler';
import * as secretsmanager from 'aws-cdk-lib/aws-secretsmanager';
import * as sqs from 'aws-cdk-lib/aws-sqs';
import { Construct } from 'constructs';

export interface CadenceInfraProps {
  /** The code of each function: a folder or a zip with the `bootstrap` binary for Linux arm64. */
  readonly code: lambda.Code;
  /** The authorizer of the routes that require authentication. Without it, the app authenticates each request. */
  readonly authorizer?: apigw.IHttpRouteAuthorizer;
  /** The memory of each function in MB. The default is 256. */
  readonly memorySize?: number;
  /** The timeout of each HTTP function. The default is 29 seconds, the limit of the HTTP API. */
  readonly timeout?: Duration;
  /** More environment variables of each function. */
  readonly environment?: Record<string, string>;
  /** The path of the export. The default is cadence.infra.json next to this file. */
  readonly exportFile?: string;
  /** The environment of the deploy, for example `prod`. Each resource that takes tags gets the tag `env`. */
  readonly env: string;
  /** The prefix of the queue names, for example `shop`. `cadence job --env` finds the queues by it. */
  readonly name?: string;
  /** The text at the end of the queue names, for example `dev`: `<name>-<queue>-<suffix>`. It needs `name`. */
  readonly suffix?: string;
  /**
   * The secrets of Secrets Manager that the app reads at the start, with `SecretsManagerSource`: the name of an
   * environment variable => the secret. Each function gets the variable with the ARN, and can read the secret.
   */
  readonly secrets?: Record<string, secretsmanager.ISecret>;
  /**
   * The paths of SSM Parameter Store that the app reads at the start, with `ParameterStoreSource`: the name of an
   * environment variable => a path, for example `/shop/prod`. Each function gets the variable with the path, and
   * can read each parameter of the path.
   */
  readonly parameters?: Record<string, string>;
  /** The KMS keys of the SecureString parameters, if they are not the AWS managed key `aws/ssm`. */
  readonly parameterKeys?: kms.IKey[];
  /** The name of the stage of each WebSocket API. The default is `live`. */
  readonly socketStage?: string;
  /**
   * If `true`, the HTTP API and each WebSocket API refuse the requests to their default address (execute-api).
   * The default is `false`. Set it only after the custom domains operate. Without them, no client can connect.
   */
  readonly disableExecuteApiEndpoint?: boolean;
  /**
   * The callback URL of a WebSocket API, by the name of its socket endpoint, for example
   * `{ Chat: 'https://live.example.com' }`. The default is the default address of the API, with its stage. Give the
   * custom domain of the API, and its mapping key if it has one, when `disableExecuteApiEndpoint` is `true`.
   */
  readonly socketCallbackUrls?: Record<string, string>;
}

interface Route { endpoint: string; method: string; path: string; routeKey: string; authentication: string; scopes: string[]; versioned: boolean; }
// SQS takes only letters, digits, `-` and `_` in the name of a queue, so `cadence.outbox` is `cadence-outbox`.
// The command `cadence job` uses the same names.
const sqsName = (queue: string): string => queue.replace(/[^A-Za-z0-9_-]/g, '-');
interface WebSocketApi {
  endpoint: string;
  routeSelectionExpression: string;
  routes: { routeKey: string; function: string }[];
  environment: Record<string, string>;
}
interface Export {
  functions: { name: string; routes: Route[] }[];
  webSocketApis?: WebSocketApi[];
  queues: { name: string; concurrency: number | null; visibilityTimeoutSeconds: number | null; maxReceiveCount: number | null }[];
  schedules: { job: string; queue: string; zone: string; expressions: string[] | null }[];
}

export class CadenceInfra extends Construct {
  readonly api: apigw.HttpApi;
  readonly functions: Record<string, lambda.Function> = {};
  readonly queues: Record<string, sqs.Queue> = {};
  readonly jobs?: lambda.Function;
  readonly sockets: Record<string, apigw.WebSocketApi> = {};
  readonly connections?: dynamodb.Table;

  constructor(scope: Construct, id: string, props: CadenceInfraProps) {
    super(scope, id);
    Tags.of(this).add('env', props.env);
    const end = props.suffix ? `-${props.suffix}` : '';
    const file = props.exportFile ?? path.join(__dirname, 'cadence.infra.json');
    const infra = JSON.parse(fs.readFileSync(file, 'utf8')) as Export;
    for (const schedule of infra.schedules) {
      if (!schedule.expressions) throw new Error(`EventBridge Scheduler cannot express the schedule of ${schedule.job}.`);
    }
    const config: Record<string, string> = { ...props.parameters };
    for (const [name, secret] of Object.entries(props.secrets ?? {})) config[name] = secret.secretArn;
    const parameterArns = Object.values(props.parameters ?? {}).flatMap((value) => {
      const name = value.replace(/^\/+|\/+$/g, '');
      // The path itself is the resource of GetParametersByPath. The parameters of the path are under it.
      return [name, `${name}/*`].map((resourceName) =>
        Stack.of(this).formatArn({ service: 'ssm', resource: 'parameter', resourceName }),
      );
    });
    const grantConfig = (fn: lambda.Function) => {
      for (const secret of Object.values(props.secrets ?? {})) secret.grantRead(fn);
      if (parameterArns.length > 0) {
        fn.addToRolePolicy(new iam.PolicyStatement({
          actions: ['ssm:GetParametersByPath', 'ssm:GetParameters', 'ssm:GetParameter'],
          resources: parameterArns,
        }));
      }
      for (const key of props.parameterKeys ?? []) key.grantDecrypt(fn);
    };
    const common = {
      runtime: lambda.Runtime.PROVIDED_AL2023,
      architecture: lambda.Architecture.ARM_64,
      handler: 'bootstrap',
      code: props.code,
      memorySize: props.memorySize ?? 256,
    };
    const jobsTimeout = Math.min(900, Math.max(30, ...infra.queues.map((queue) => queue.visibilityTimeoutSeconds ?? 0)));
    if (infra.queues.length > 0 || infra.schedules.length > 0) {
      this.jobs = new lambda.Function(this, 'Jobs', {
        ...common,
        timeout: Duration.seconds(jobsTimeout),
        environment: { ...props.environment, ...config, CADENCE_SERVE: 'jobs' },
      });
      grantConfig(this.jobs);
    }
    for (const queue of infra.queues) {
      const dead = new sqs.Queue(this, `${queue.name}-dead`, {
        queueName: props.name ? `${props.name}-${sqsName(queue.name)}-dead${end}` : undefined,
        retentionPeriod: Duration.days(14),
      });
      const made = new sqs.Queue(this, `${queue.name}-queue`, {
        queueName: props.name ? `${props.name}-${sqsName(queue.name)}${end}` : undefined,
        visibilityTimeout: Duration.seconds(Math.max(jobsTimeout, queue.visibilityTimeoutSeconds ?? 0)),
        deadLetterQueue: { queue: dead, maxReceiveCount: queue.maxReceiveCount ?? 3 },
      });
      this.queues[queue.name] = made;
      // The event source accepts a maximum concurrency from 2 to 1000.
      const maxConcurrency = Math.min(1000, Math.max(2, queue.concurrency ?? 2));
      this.jobs!.addEventSource(new sources.SqsEventSource(made, { reportBatchItemFailures: true, maxConcurrency }));
    }
    const queueUrls = Object.fromEntries(
      Object.entries(this.queues).map(([name, queue]) => [`CADENCE_QUEUE_URL_${name.toUpperCase().replace(/[^A-Z0-9]/g, '_')}`, queue.queueUrl]),
    );
    const disableExecuteApiEndpoint = props.disableExecuteApiEndpoint ?? false;
    this.api = new apigw.HttpApi(this, 'Api', { disableExecuteApiEndpoint });
    for (const fn of infra.functions) {
      const made = new lambda.Function(this, `${fn.name}-function`, {
        ...common,
        timeout: props.timeout ?? Duration.seconds(29),
        environment: { ...props.environment, ...config, ...queueUrls, CADENCE_SERVE: 'http', CADENCE_FUNCTION: fn.name },
      });
      grantConfig(made);
      this.functions[fn.name] = made;
      for (const queue of Object.values(this.queues)) queue.grantSendMessages(made);
      const integration = new integrations.HttpLambdaIntegration(`${fn.name}-integration`, made);
      for (const route of fn.routes) {
        const secured = route.authentication === 'required' && props.authorizer !== undefined;
        new apigw.HttpRoute(this, `${route.endpoint}${route.versioned ? '-versioned' : ''}-route`, {
          httpApi: this.api,
          routeKey: apigw.HttpRouteKey.with(route.path, route.method as apigw.HttpMethod),
          integration,
          authorizer: secured ? props.authorizer : undefined,
          authorizationScopes: secured && route.scopes.length > 0 ? route.scopes : undefined,
        });
      }
    }
    const sockets = infra.webSocketApis ?? [];
    for (const endpoint of Object.keys(props.socketCallbackUrls ?? {})) {
      if (!sockets.some((socket) => socket.endpoint === endpoint)) {
        throw new Error(`socketCallbackUrls has ${endpoint}, which is not a socket endpoint of the export.`);
      }
    }
    if (sockets.length > 0) {
      this.connections = new dynamodb.Table(this, 'Connections', {
        partitionKey: { name: 'pk', type: dynamodb.AttributeType.STRING },
        billingMode: dynamodb.BillingMode.PAY_PER_REQUEST,
        timeToLiveAttribute: 'ttl',
        // The table keeps only the open sockets. Thus a delete of the stack also deletes the table.
        removalPolicy: RemovalPolicy.DESTROY,
      });
    }
    const stageName = props.socketStage ?? 'live';
    const senders = [...Object.values(this.functions), ...(this.jobs ? [this.jobs] : [])];
    for (const socket of sockets) {
      const fn = this.functions[socket.routes[0].function];
      const integration = new integrations.WebSocketLambdaIntegration(`${socket.endpoint}-socket-integration`, fn);
      const made = new apigw.WebSocketApi(this, `${socket.endpoint}-socket`, {
        routeSelectionExpression: socket.routeSelectionExpression,
        connectRouteOptions: { integration },
        defaultRouteOptions: { integration },
        disconnectRouteOptions: { integration },
      });
      new apigw.WebSocketStage(this, `${socket.endpoint}-stage`, { webSocketApi: made, stageName, autoDeploy: true });
      this.sockets[socket.endpoint] = made;
      // The property is on the resource of CloudFormation. Thus the template does not need a new version of CDK.
      (made.node.defaultChild as apigw.CfnApi).disableExecuteApiEndpoint = disableExecuteApiEndpoint;
      const defaultUrl = `https://${made.apiId}.execute-api.${Stack.of(this).region}.${Stack.of(this).urlSuffix}/${stageName}`;
      const callbackUrl = props.socketCallbackUrls?.[socket.endpoint] ?? defaultUrl;
      // With one WebSocket API, each function can send to its sockets. Else only the function of the socket can.
      for (const sender of sockets.length === 1 ? senders : [fn]) {
        sender.addEnvironment('AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI', callbackUrl);
        sender.addEnvironment('CADENCE_CONNECTIONS_TABLE', this.connections!.tableName);
        made.grantManageConnections(sender);
        this.connections!.grantReadWriteData(sender);
      }
      for (const [name, value] of Object.entries(socket.environment)) fn.addEnvironment(name, value);
    }
    if (this.jobs) {
      for (const queue of Object.values(this.queues)) queue.grantSendMessages(this.jobs);
      this.jobs.addEnvironment('CADENCE_QUEUES', Object.keys(this.queues).join(','));
      for (const [name, url] of Object.entries(queueUrls)) this.jobs.addEnvironment(name, url);
    }
    if (infra.schedules.length > 0) {
      const role = new iam.Role(this, 'SchedulerRole', { assumedBy: new iam.ServicePrincipal('scheduler.amazonaws.com') });
      this.jobs!.grantInvoke(role);
      for (const schedule of infra.schedules) {
        schedule.expressions!.forEach((expression, index) => {
          new scheduler.CfnSchedule(this, `${schedule.job}-schedule-${index}`, {
            flexibleTimeWindow: { mode: 'OFF' },
            scheduleExpression: expression,
            scheduleExpressionTimezone: schedule.zone,
            target: {
              arn: this.jobs!.functionArn,
              roleArn: role.roleArn,
              input: JSON.stringify({ source: 'cadence.scheduler', job: schedule.job, scheduledFor: '<aws.scheduler.scheduled-time>' }),
            },
          });
        });
      }
    }
  }
}
''';

/// The Terraform module of `cadence infra export --format terraform`.
const terraformTemplate = r'''
# The `cadence infra export` command wrote this file. Do not change it. Run the command again to write it again.
#
# The module reads cadence.infra.json next to this file, and makes:
# - one Lambda function for each function of `lambda.functions` in cadence.yaml, with CADENCE_SERVE=http;
# - one HTTP API, with a route for each route key, and the authorizer on each route that requires authentication;
# - for each job queue, an SQS queue, a dead-letter queue and an event source on the jobs function;
# - for each scheduled job, an EventBridge Scheduler schedule that invokes the jobs function (CADENCE_SERVE=jobs);
# - for each socket endpoint, a WebSocket API with the routes $connect, $default and $disconnect to its function,
#   a stage, and a DynamoDB table of the connections. The function of the socket gets CADENCE_SOCKET_ENDPOINT, the
#   callback URL in AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI and the table in CADENCE_CONNECTIONS_TABLE. With one
#   WebSocket API, each function and the jobs function also get the callback URL and the table;
# - with the variable `disable_execute_api_endpoint`, no default address (execute-api) of the HTTP API and of each
#   WebSocket API. Then give the callback URL of each WebSocket API on its custom domain in `socket_callback_urls`;
# - for each secret of Secrets Manager and each path of SSM Parameter Store in the variables, an environment variable
#   and the permission to read it, on each function.
#
# The variable `tags` and the tag env = <env> go on each resource that takes tags: the roles, the functions, the APIs
# and their stages, the queues, the event sources and the table. The schedules of EventBridge Scheduler do not take
# tags.
# Each resource has the name <name>-<part>, for example <name>-lambda. With the variable `suffix`, each name is
# <name>-<part>-<suffix>, and the HTTP API is <name>-<suffix>.
#
# The file deploy_policy.json next to this file gives the IAM policy to apply and destroy the module. That policy makes
# a role only with the permissions boundary of boundary_policy.json. Make the boundary as the managed policy
# <name>-boundary, or <name>-boundary-<suffix>, and give its ARN to the variable `permissions_boundary`.

terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 5.80" }
  }
}

variable "name" {
  description = "The prefix of the name of each resource."
  type        = string
}

variable "env" {
  description = "The environment of the deploy, for example prod. Each resource that takes tags gets the tag env."
  type        = string
}

variable "suffix" {
  description = "The text at the end of the name of each resource, for example dev. The default is no suffix."
  type        = string
  default     = ""
}

variable "lambda_zip" {
  description = "The zip with the bootstrap binary for Linux arm64."
  type        = string
}

variable "authorizer_id" {
  description = "The authorizer of the routes that require authentication. Without it, the app authenticates each request."
  type        = string
  default     = null
}

variable "authorization_type" {
  description = "The type of the authorizer: JWT or CUSTOM."
  type        = string
  default     = "JWT"
}

variable "memory_size" {
  description = "The memory of each function in MB."
  type        = number
  default     = 256
}

variable "timeout" {
  description = "The timeout of each HTTP function in seconds. The limit of the HTTP API is 29."
  type        = number
  default     = 29
}

variable "environment" {
  description = "More environment variables of each function."
  type        = map(string)
  default     = {}
}

variable "secrets" {
  description = "The secrets of Secrets Manager that the app reads at the start: the name of an environment variable => the ARN of the secret. Each function gets the variable, and can read the secret."
  type        = map(string)
  default     = {}
}

variable "parameters" {
  description = "The paths of SSM Parameter Store that the app reads at the start: the name of an environment variable => a path, for example /shop/prod. Each function gets the variable, and can read each parameter of the path."
  type        = map(string)
  default     = {}
}

variable "socket_stage" {
  description = "The name of the stage of each WebSocket API."
  type        = string
  default     = "live"
}

variable "disable_execute_api_endpoint" {
  description = "If true, the HTTP API and each WebSocket API refuse the requests to their default address (execute-api). Set it only after the custom domains operate. Without them, no client can connect."
  type        = bool
  default     = false
}

variable "socket_callback_urls" {
  description = "The callback URL of a WebSocket API, by the name of its socket endpoint, for example { Chat = \"https://live.example.com\" }. The default is the default address of the API, with its stage. Give the custom domain of the API, and its mapping key if it has one, when disable_execute_api_endpoint is true."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for url in values(var.socket_callback_urls) : startswith(url, "https://")])
    error_message = "Each callback URL must start with https://."
  }
}

variable "kms_key_arns" {
  description = "The KMS keys of the secrets and the SecureString parameters, if they are not the AWS managed keys."
  type        = list(string)
  default     = []
}

variable "permissions_boundary" {
  description = "The ARN of the permissions boundary of each role. The policy of deploy_policy.json needs <name>-boundary or <name>-boundary-<suffix>."
  type        = string
  default     = null
}

variable "tags" {
  description = "The tags of each resource that takes tags, for example { project = \"shop\", owner = \"team-a\" }."
  type        = map(string)
  default     = {}
}

locals {
  suffix       = var.suffix == "" ? "" : "-${var.suffix}"
  tags         = merge(var.tags, { env = var.env })
  infra        = jsondecode(file("${path.module}/cadence.infra.json"))
  functions    = { for fn in local.infra.functions : fn.name => fn }
  routes       = { for route in flatten([for fn in local.infra.functions : [for route in fn.routes : merge(route, { function = fn.name })]]) : route.versioned ? "${route.endpoint} versioned" : route.endpoint => route }
  queues       = { for queue in local.infra.queues : queue.name => queue }
  has_jobs     = length(local.infra.queues) + length(local.infra.schedules) > 0
  jobs_timeout = min(900, max(concat([30], [for queue in local.infra.queues : coalesce(queue.visibilityTimeoutSeconds, 0)])...))
  schedules = { for item in flatten([
    for schedule in local.infra.schedules : [
      for index, expression in schedule.expressions : { key = "${schedule.job}-${index}", job = schedule.job, zone = schedule.zone, expression = expression }
    ]
  ]) : item.key => item }
  queue_urls = { for name, queue in aws_sqs_queue.jobs : "CADENCE_QUEUE_URL_${upper(replace(name, "/[^A-Za-z0-9]/", "_"))}" => queue.url }
  config     = merge(var.parameters, var.secrets)

  sockets = { for api in try(local.infra.webSocketApis, []) : api.endpoint => api }
  socket_routes = { for item in flatten([
    for name, api in local.sockets : [for route in api.routes : { key = "${name} ${route.routeKey}", api = name, routeKey = route.routeKey }]
  ]) : item.key => item }
  # The callback URL of each WebSocket API, and the table of the connections, for the functions that send.
  socket_send = { for name, api in local.sockets : name => {
    AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI = lookup(var.socket_callback_urls, name, "https://${aws_apigatewayv2_api.socket[name].id}.execute-api.${data.aws_region.current.id}.${data.aws_partition.current.dns_suffix}/${var.socket_stage}")
    CADENCE_CONNECTIONS_TABLE                = aws_dynamodb_table.connections[0].name
  } }
  # With one WebSocket API, each function and the jobs function can send to its sockets.
  shared_socket_env = merge({}, [for name, send in local.socket_send : send if length(local.sockets) == 1]...)
  socket_env_of     = { for name, api in local.sockets : api.routes[0].function => merge(api.environment, local.socket_send[name]) }
  # The account is `*`: a role reads only the parameters of its own account. Thus plan needs no call to STS.
  parameter_arns = flatten([
    for value in values(var.parameters) : [
      "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.id}:*:parameter/${trim(value, "/")}",
      "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.id}:*:parameter/${trim(value, "/")}/*",
    ]
  ])
}

data "aws_partition" "current" {}

data "aws_region" "current" {}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name                 = "${var.name}-lambda${local.suffix}"
  assume_role_policy   = data.aws_iam_policy_document.lambda_assume.json
  permissions_boundary = var.permissions_boundary

  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "queues" {
  count = length(local.queues) > 0 ? 1 : 0
  statement {
    actions   = ["sqs:SendMessage", "sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:ChangeMessageVisibility"]
    resources = [for queue in aws_sqs_queue.jobs : queue.arn]
  }
}

resource "aws_iam_role_policy" "queues" {
  count  = length(local.queues) > 0 ? 1 : 0
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.queues[0].json
}

data "aws_iam_policy_document" "config" {
  count = length(var.secrets) + length(var.parameters) > 0 ? 1 : 0
  dynamic "statement" {
    for_each = length(var.secrets) > 0 ? [1] : []
    content {
      actions   = ["secretsmanager:GetSecretValue"]
      resources = values(var.secrets)
    }
  }
  dynamic "statement" {
    for_each = length(var.parameters) > 0 ? [1] : []
    content {
      actions   = ["ssm:GetParametersByPath", "ssm:GetParameters", "ssm:GetParameter"]
      resources = local.parameter_arns
    }
  }
  dynamic "statement" {
    for_each = length(var.kms_key_arns) > 0 ? [1] : []
    content {
      actions   = ["kms:Decrypt"]
      resources = var.kms_key_arns
    }
  }
}

resource "aws_iam_role_policy" "config" {
  count  = length(var.secrets) + length(var.parameters) > 0 ? 1 : 0
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.config[0].json
}

resource "aws_lambda_function" "http" {
  for_each         = local.functions
  function_name    = "${var.name}-${each.key}${local.suffix}"
  role             = aws_iam_role.lambda.arn
  runtime          = "provided.al2023"
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = var.lambda_zip
  source_code_hash = filebase64sha256(var.lambda_zip)
  memory_size      = var.memory_size
  timeout          = var.timeout
  environment {
    variables = merge(var.environment, local.config, local.queue_urls, local.shared_socket_env, try(local.socket_env_of[each.key], {}), { CADENCE_SERVE = "http", CADENCE_FUNCTION = each.key })
  }

  tags = local.tags
}

resource "aws_lambda_function" "jobs" {
  count            = local.has_jobs ? 1 : 0
  function_name    = "${var.name}-jobs${local.suffix}"
  role             = aws_iam_role.lambda.arn
  runtime          = "provided.al2023"
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = var.lambda_zip
  source_code_hash = filebase64sha256(var.lambda_zip)
  memory_size      = var.memory_size
  timeout          = local.jobs_timeout
  environment {
    variables = merge(var.environment, local.config, local.queue_urls, local.shared_socket_env, { CADENCE_SERVE = "jobs", CADENCE_QUEUES = join(",", keys(local.queues)) })
  }

  tags = local.tags
}

resource "aws_apigatewayv2_api" "api" {
  name                         = "${var.name}${local.suffix}"
  protocol_type                = "HTTP"
  disable_execute_api_endpoint = var.disable_execute_api_endpoint

  tags = local.tags
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true

  tags = local.tags
}

resource "aws_apigatewayv2_integration" "http" {
  for_each               = local.functions
  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.http[each.key].invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "routes" {
  for_each             = local.routes
  api_id               = aws_apigatewayv2_api.api.id
  route_key            = each.value.routeKey
  target               = "integrations/${aws_apigatewayv2_integration.http[each.value.function].id}"
  authorization_type   = each.value.authentication == "required" && var.authorizer_id != null ? var.authorization_type : "NONE"
  authorizer_id        = each.value.authentication == "required" ? var.authorizer_id : null
  authorization_scopes = each.value.authentication == "required" && var.authorizer_id != null && length(each.value.scopes) > 0 ? each.value.scopes : null
}

resource "aws_lambda_permission" "api" {
  for_each      = local.functions
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.http[each.key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/*"
}

resource "aws_dynamodb_table" "connections" {
  count        = length(local.sockets) > 0 ? 1 : 0
  name         = "${var.name}-connections${local.suffix}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"
  attribute {
    name = "pk"
    type = "S"
  }
  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  tags = local.tags
}

resource "aws_apigatewayv2_api" "socket" {
  for_each                     = local.sockets
  name                         = "${var.name}-${each.key}${local.suffix}"
  protocol_type                = "WEBSOCKET"
  route_selection_expression   = each.value.routeSelectionExpression
  disable_execute_api_endpoint = var.disable_execute_api_endpoint

  lifecycle {
    precondition {
      condition     = alltrue([for name in keys(var.socket_callback_urls) : contains(keys(local.sockets), name)])
      error_message = "Each key of socket_callback_urls must be the name of a socket endpoint of the export."
    }
  }

  tags = local.tags
}

resource "aws_apigatewayv2_stage" "socket" {
  for_each    = local.sockets
  api_id      = aws_apigatewayv2_api.socket[each.key].id
  name        = var.socket_stage
  auto_deploy = true

  tags = local.tags
}

resource "aws_apigatewayv2_integration" "socket" {
  for_each         = local.sockets
  api_id           = aws_apigatewayv2_api.socket[each.key].id
  integration_type = "AWS_PROXY"
  integration_uri  = aws_lambda_function.http[each.value.routes[0].function].invoke_arn
}

resource "aws_apigatewayv2_route" "socket" {
  for_each  = local.socket_routes
  api_id    = aws_apigatewayv2_api.socket[each.value.api].id
  route_key = each.value.routeKey
  target    = "integrations/${aws_apigatewayv2_integration.socket[each.value.api].id}"
}

resource "aws_lambda_permission" "socket" {
  for_each      = local.sockets
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.http[each.value.routes[0].function].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.socket[each.key].execution_arn}/*/*"
}

data "aws_iam_policy_document" "sockets" {
  count = length(local.sockets) > 0 ? 1 : 0
  statement {
    actions   = ["execute-api:ManageConnections"]
    resources = [for api in aws_apigatewayv2_api.socket : "${api.execution_arn}/*"]
  }
  statement {
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem"]
    resources = [aws_dynamodb_table.connections[0].arn]
  }
}

resource "aws_iam_role_policy" "sockets" {
  count  = length(local.sockets) > 0 ? 1 : 0
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.sockets[0].json
}

resource "aws_sqs_queue" "dead" {
  for_each                  = local.queues
  name                      = "${var.name}-${replace(each.key, "/[^A-Za-z0-9_-]/", "-")}-dead${local.suffix}"
  message_retention_seconds = 1209600

  tags = local.tags
}

resource "aws_sqs_queue" "jobs" {
  for_each                   = local.queues
  name                       = "${var.name}-${replace(each.key, "/[^A-Za-z0-9_-]/", "-")}${local.suffix}"
  visibility_timeout_seconds = max(local.jobs_timeout, coalesce(each.value.visibilityTimeoutSeconds, 0))
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead[each.key].arn
    maxReceiveCount     = coalesce(each.value.maxReceiveCount, 3)
  })

  tags = local.tags
}

resource "aws_lambda_event_source_mapping" "jobs" {
  for_each                = local.queues
  event_source_arn        = aws_sqs_queue.jobs[each.key].arn
  function_name           = aws_lambda_function.jobs[0].arn
  function_response_types = ["ReportBatchItemFailures"]

  # The event source accepts a maximum concurrency from 2 to 1000.
  scaling_config {
    maximum_concurrency = min(1000, max(2, coalesce(each.value.concurrency, 2)))
  }

  tags = local.tags
}

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  count                = length(local.schedules) > 0 ? 1 : 0
  name                 = "${var.name}-scheduler${local.suffix}"
  assume_role_policy   = data.aws_iam_policy_document.scheduler_assume.json
  permissions_boundary = var.permissions_boundary

  tags = local.tags
}

resource "aws_iam_role_policy" "scheduler" {
  count = length(local.schedules) > 0 ? 1 : 0
  role  = aws_iam_role.scheduler[0].id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "lambda:InvokeFunction", Resource = aws_lambda_function.jobs[0].arn }]
  })
}

resource "aws_scheduler_schedule" "jobs" {
  for_each                     = local.schedules
  name                         = "${var.name}-${each.key}${local.suffix}"
  schedule_expression          = each.value.expression
  schedule_expression_timezone = each.value.zone
  flexible_time_window {
    mode = "OFF"
  }
  target {
    arn      = aws_lambda_function.jobs[0].arn
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ source = "cadence.scheduler", job = each.value.job, scheduledFor = "<aws.scheduler.scheduled-time>" })
  }
}

output "api_endpoint" {
  value = aws_apigatewayv2_api.api.api_endpoint
}

output "socket_endpoints" {
  value = { for name, stage in aws_apigatewayv2_stage.socket : name => stage.invoke_url }
}
''';
