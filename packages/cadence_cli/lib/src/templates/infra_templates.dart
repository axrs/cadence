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
// - for each scheduled job, an EventBridge Scheduler schedule that invokes the jobs function (CADENCE_SERVE=jobs).
import * as fs from 'fs';
import * as path from 'path';
import { Duration } from 'aws-cdk-lib';
import * as apigw from 'aws-cdk-lib/aws-apigatewayv2';
import * as integrations from 'aws-cdk-lib/aws-apigatewayv2-integrations';
import * as iam from 'aws-cdk-lib/aws-iam';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import * as sources from 'aws-cdk-lib/aws-lambda-event-sources';
import * as scheduler from 'aws-cdk-lib/aws-scheduler';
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
  /** The prefix of the queue names, for example `shop-prod`. `cadence job --env` finds the queues by it. */
  readonly name?: string;
}

interface Route { endpoint: string; method: string; path: string; routeKey: string; authentication: string; scopes: string[]; }
interface Export {
  functions: { name: string; routes: Route[] }[];
  queues: { name: string; visibilityTimeoutSeconds: number | null; maxReceiveCount: number | null }[];
  schedules: { job: string; queue: string; zone: string; expressions: string[] | null }[];
}

export class CadenceInfra extends Construct {
  readonly api: apigw.HttpApi;
  readonly functions: Record<string, lambda.Function> = {};
  readonly queues: Record<string, sqs.Queue> = {};
  readonly jobs?: lambda.Function;

  constructor(scope: Construct, id: string, props: CadenceInfraProps) {
    super(scope, id);
    const file = props.exportFile ?? path.join(__dirname, 'cadence.infra.json');
    const infra = JSON.parse(fs.readFileSync(file, 'utf8')) as Export;
    for (const schedule of infra.schedules) {
      if (!schedule.expressions) throw new Error(`EventBridge Scheduler cannot express the schedule of ${schedule.job}.`);
    }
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
        environment: { ...props.environment, CADENCE_SERVE: 'jobs' },
      });
    }
    for (const queue of infra.queues) {
      const dead = new sqs.Queue(this, `${queue.name}-dead`, {
        queueName: props.name ? `${props.name}-${queue.name}-dead` : undefined,
        retentionPeriod: Duration.days(14),
      });
      const made = new sqs.Queue(this, `${queue.name}-queue`, {
        queueName: props.name ? `${props.name}-${queue.name}` : undefined,
        visibilityTimeout: Duration.seconds(Math.max(jobsTimeout, queue.visibilityTimeoutSeconds ?? 0)),
        deadLetterQueue: { queue: dead, maxReceiveCount: queue.maxReceiveCount ?? 3 },
      });
      this.queues[queue.name] = made;
      this.jobs!.addEventSource(new sources.SqsEventSource(made, { reportBatchItemFailures: true }));
    }
    const queueUrls = Object.fromEntries(
      Object.entries(this.queues).map(([name, queue]) => [`CADENCE_QUEUE_URL_${name.toUpperCase().replace(/[^A-Z0-9]/g, '_')}`, queue.queueUrl]),
    );
    this.api = new apigw.HttpApi(this, 'Api');
    for (const fn of infra.functions) {
      const made = new lambda.Function(this, `${fn.name}-function`, {
        ...common,
        timeout: props.timeout ?? Duration.seconds(29),
        environment: { ...props.environment, ...queueUrls, CADENCE_SERVE: 'http', CADENCE_FUNCTION: fn.name },
      });
      this.functions[fn.name] = made;
      for (const queue of Object.values(this.queues)) queue.grantSendMessages(made);
      const integration = new integrations.HttpLambdaIntegration(`${fn.name}-integration`, made);
      for (const route of fn.routes) {
        const secured = route.authentication === 'required' && props.authorizer !== undefined;
        new apigw.HttpRoute(this, `${route.endpoint}-route`, {
          httpApi: this.api,
          routeKey: apigw.HttpRouteKey.with(route.path, route.method as apigw.HttpMethod),
          integration,
          authorizer: secured ? props.authorizer : undefined,
          authorizationScopes: secured && route.scopes.length > 0 ? route.scopes : undefined,
        });
      }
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
# - for each scheduled job, an EventBridge Scheduler schedule that invokes the jobs function (CADENCE_SERVE=jobs).

terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 5.0" }
  }
}

variable "name" {
  description = "The prefix of the name of each resource."
  type        = string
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

locals {
  infra        = jsondecode(file("${path.module}/cadence.infra.json"))
  functions    = { for fn in local.infra.functions : fn.name => fn }
  routes       = { for route in flatten([for fn in local.infra.functions : [for route in fn.routes : merge(route, { function = fn.name })]]) : route.endpoint => route }
  queues       = { for queue in local.infra.queues : queue.name => queue }
  has_jobs     = length(local.infra.queues) + length(local.infra.schedules) > 0
  jobs_timeout = min(900, max(concat([30], [for queue in local.infra.queues : coalesce(queue.visibilityTimeoutSeconds, 0)])...))
  schedules = { for item in flatten([
    for schedule in local.infra.schedules : [
      for index, expression in schedule.expressions : { key = "${schedule.job}-${index}", job = schedule.job, zone = schedule.zone, expression = expression }
    ]
  ]) : item.key => item }
  queue_urls = { for name, queue in aws_sqs_queue.jobs : "CADENCE_QUEUE_URL_${upper(replace(name, "/[^A-Za-z0-9]/", "_"))}" => queue.url }
}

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
  name               = "${var.name}-lambda"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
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

resource "aws_lambda_function" "http" {
  for_each         = local.functions
  function_name    = "${var.name}-${each.key}"
  role             = aws_iam_role.lambda.arn
  runtime          = "provided.al2023"
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = var.lambda_zip
  source_code_hash = filebase64sha256(var.lambda_zip)
  memory_size      = var.memory_size
  timeout          = var.timeout
  environment {
    variables = merge(var.environment, local.queue_urls, { CADENCE_SERVE = "http", CADENCE_FUNCTION = each.key })
  }
}

resource "aws_lambda_function" "jobs" {
  count            = local.has_jobs ? 1 : 0
  function_name    = "${var.name}-jobs"
  role             = aws_iam_role.lambda.arn
  runtime          = "provided.al2023"
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = var.lambda_zip
  source_code_hash = filebase64sha256(var.lambda_zip)
  memory_size      = var.memory_size
  timeout          = local.jobs_timeout
  environment {
    variables = merge(var.environment, local.queue_urls, { CADENCE_SERVE = "jobs", CADENCE_QUEUES = join(",", keys(local.queues)) })
  }
}

resource "aws_apigatewayv2_api" "api" {
  name          = var.name
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true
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

resource "aws_sqs_queue" "dead" {
  for_each                  = local.queues
  name                      = "${var.name}-${each.key}-dead"
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "jobs" {
  for_each                   = local.queues
  name                       = "${var.name}-${each.key}"
  visibility_timeout_seconds = max(local.jobs_timeout, coalesce(each.value.visibilityTimeoutSeconds, 0))
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead[each.key].arn
    maxReceiveCount     = coalesce(each.value.maxReceiveCount, 3)
  })
}

resource "aws_lambda_event_source_mapping" "jobs" {
  for_each                = local.queues
  event_source_arn        = aws_sqs_queue.jobs[each.key].arn
  function_name           = aws_lambda_function.jobs[0].arn
  function_response_types = ["ReportBatchItemFailures"]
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
  count              = length(local.schedules) > 0 ? 1 : 0
  name               = "${var.name}-scheduler"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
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
  name                         = "${var.name}-${each.key}"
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
''';
