part of 'run_cli.dart';

/// The text that tells how to use the command.
const usage = '''
Usage: cadence <command> [options]

Write the help of one command with cadence <command> --help, or cadence help <command>.
Write the version of cadence_cli and of the cadence packages of the service with cadence --version.

Commands:
  add job <Name>
           Write a job and its test to lib/jobs and test/jobs, and write the lines to add to the app.
  add webhook <provider>
           Write a webhook endpoint and its test to lib/webhooks and test/webhooks. The providers are: stripe.
  build lambda [--arch arm64|x64] [--out <file>]
           Compile bin/bootstrap.dart for Linux, and write the zip of the function for AWS Lambda with the
           runtime provided.al2023. The program bootstrap in the zip has the mode 0755 on each operating
           system, also on Windows.
           --arch <arch>   The architecture of the function: arm64 (the default) or x64.
           --out <file>    The path of the zip. The default is build/function.zip.
  check    Build the app with the tooling root, and compare the contract snapshots with their files.
           --suggest-issues  Find the issue kinds that each handler can give, and write each kind that its
                             endpoint does not document, with the line to add.
           --issues          Compare the issues of each endpoint with the issue coverage of the tests and with
                             the kinds of --suggest-issues. Run dart test first.
           --fail            With --issues, give 1 if there is a finding.
           --samples         Check that each contract agrees with its samples, and that each endpoint has a
                             sample request.
  create <name>
           Write a new service from a template to the folder <name>, then run dart pub get and dart format.
           --runtime <name>    The runtime: shelf (the default), dart_frog, lambda, server or relic.
           --infra <format>    With lambda: write the infrastructure to infra/ as cdk or terraform.
           --db postgres       Keep the notes in Postgres, with DATABASE_URL. The tests use a store in memory.
           --db sqlite         Keep the notes in a SQLite file, with DATABASE_PATH. For one process only.
           --cadence-path <dir>  Use the packages of a checkout of cadence in <dir>, not the packages of
                               pub.dev.
  config   List the variables of the ConfigContract that config in cadence.yaml names: the name, the type,
           required or not, the default, secret or not, and the other rules.
           --json        Write the variables as JSON.
  contracts [<name>]
           List the contracts and the endpoints that use them. With a name, write the full contract: its uses, its
           JSON Schema and its CDDL.
  dev      Serve the app and its WebSockets on localhost with the dev root, and run its jobs and its outbox relay.
           --port <port>       The port. The default is PORT, or 8080.
           --clock-speed <n>   Make n seconds pass in each second for the jobs and the stores.
           --auth local        Use the authenticator of auth.local with the local issuer.
           --host <address>    The address to listen on. The default is HOST, or localhost. An address that
                               is not a loopback address needs --expose.
           --expose            Let other machines reach the app: its routes, its devOnly routes and the
                               internal causes of its problems. The explorer answers this machine only.
  explorer --env <name>
           Serve the explorer on localhost with the requests and the traces of the trace store of the environment
           in cadence.yaml. The AWS variables give the credentials. Press Ctrl+C to stop.
           --port <port>       The port. The default is 8080.
  explain <method> <target>
           Send a dry run of the request to cadence dev, and write its trace. The handler does not run, and the work
           rolls back. Gives 1 if a step stops the request before the handler.
           --body <file>       The body of the request. The default content type is application/json.
           --token <token>     A bearer token.
           --header <h: v>     A header. Give it one or more times.
           --url <url>         The URL of cadence dev. The default is http://localhost:PORT (8080).
           --json              Write the result as JSON.
  diff <git-ref>
           Compare the contract snapshot of each version with its file at the git reference, and mark each breaking
           change. Gives 1 if a change is breaking.
  infra export --format json|cdk|terraform
           Write what the infrastructure needs as JSON: the Lambda functions of lambda.functions with their route
           keys, authorizer scopes, streams and rate limits; a WebSocket API for each socket endpoint; the job
           queues; and the schedules of EventBridge Scheduler. With cdk or terraform, also write the template that
           reads the JSON.
           --out <dir>     The folder of the files. The default for cdk and terraform is infra. Without it,
                           json writes to the standard output.
           --name <name>   With terraform, the variable name of the module. The command also writes
                           deploy_policy.json: the IAM policy to apply and destroy the module, for the resources
                           with this prefix, and boundary_policy.json: the permissions boundary of the roles. The
                           default is *: the resources with each name.
           --suffix <suffix>
                           With terraform, the variable suffix of the module: each name of the policies
                           ends with -<suffix>. Letters, digits, _ and -.
           --partition <partition>
                           With terraform, the partition of the ARNs of the policies: aws (the default), aws-cn
                           for the regions of China, or aws-us-gov for GovCloud.
           --wildcard-policy
                           Give all the actions of each service in deploy_policy.json, for example sqs:*, for a
                           shorter policy. The statements of the roles, of the APIs and of all resources
                           stay exact.
  invoke <event.json>
           Give the Lambda event of the file to the app through the Lambda adapter, and write the payload of the
           answer. The formats are API Gateway v1 and v2, Function URL, ALB, SQS jobs and EventBridge
           Scheduler. Each caller is anonymous.
  job list
           List the jobs, their queues and the next slots of each schedule, in the zone of the schedule and in
           UTC.
           --json        Write the listing as JSON.
  job enqueue <Job> --input <input> --env <name>
  job retry <jobId> --env <name>
  job discard <jobId> --reason <text> --env <name>
           Send a job to its queue in the environment in cadence.yaml, after the contract of the job checks the
           input. Or send a dead job to its queue again, or delete it. The environment needs queues: the prefix of
           the queue names. The AWS variables give the credentials.
  messages init
           Write the English messages of the problems to lib/i18n/cadence_en.i18n.json, a translation file of
           Slang, with an entry for each domain kind of the app. Change the text, and add a file for each locale.
           --out <file>     The path of the file.
           --force          Write the file again if it exists.
  messages check
           List the messages that do not come from Slang: for each locale, the keys that fall back to the base
           locale, and the keys with no entry in the base file. Gives 1 if a message falls back.
           --dir <folder>   The folder of the files cadence_<locale>.i18n.json. The default is lib/i18n.
           --base <locale>  The base locale. The default is en.
  mock     Serve a mock of the app on localhost: each handler gives a documented response, and each request goes
           through its contract. A request chooses a response with Prefer: code=<status> or Prefer: example=<name>.
           --port <port>       The port. The default is PORT, or 8080.
           --seed <n>          The seed of the samples. The default is 0.
           --cors <origin>     Allow a browser on the origin, for example http://localhost:3000.
  openapi  Write the OpenAPI 3.1 document of each version. With two or more versions, the JSON has each document by
           its version.
           --api-version <v>  Write the document of the API version v only.
           --out <file>       Write to the file. With two or more versions, each file has .v<version> before its
                              extension.
           --server <url>     The base URL of the API. The default is /.
           --asyncapi         Write the AsyncAPI 3.0 document of the outbox and analytics events instead.
  outbox --env <name>
           Write the open entries of the outbox of the environment in cadence.yaml, oldest first, and the lag. The
           environment needs outbox: the name of the DynamoDB table. The AWS variables give the credentials.
           --failed            Write the dead entries and the codes of their issues.
           --limit <n>         The most entries to write. The default is 50.
           --json              Write the entries as JSON.
  routes   List the routes of the app.
           --json         Write the listing as JSON.
           --anonymous    List only the routes that an anonymous caller can call.
           --uses <name>  List each endpoint that the contract gets to, also as a nested contract.
           --indexes      List the index that each sort of an endpoint needs: the sort field and the tie breaker.
           --sql <file>   With --indexes: write a create index statement for each index to the file, with the
                          tables and the columns of indexes in cadence.yaml.
  token    Write a token of the local issuer of dev --auth local.
           --sub <id>          The subject. Required.
           --scope <scope>     A scope. Give it one or more times.
           --tenant <id>       The tenant.
           --expires-in <t>    The time until the token expires, for example 30m or 2h. The default is 1h, and the
                               maximum is 365d.
  trace <requestId>
           Write the trace of a request that cadence dev kept.
           --url <url>         The URL of cadence dev. The default is http://localhost:PORT (8080).
           --env <name>        Read the trace from the trace store of the environment in cadence.yaml, not from
                               cadence dev. The AWS variables give the credentials.
           --json              Write the trace as JSON.
  upgrade  Run dart pub upgrade for the cadence packages, run the codemods of the new versions, then cadence check.
           --offline     Give --offline to dart pub upgrade.
  webhook send <provider> <type>
           Send an example event of the provider, signed as the provider signs it. The providers are: stripe, standard.
           --to <path or URL>  The route. The default is /webhooks/<provider> on localhost:PORT (8080).
           --secret <secret>   The secret of the dev root. The default is CADENCE_WEBHOOK_SECRET.
           --id <event id>     The id of the event. The default is a new id.
           --data <JSON>       The data of a standard event. The default is {}.''';

/// The commands of [usage].
const _commands = {
  'add',
  'build',
  'check',
  'config',
  'contracts',
  'create',
  'dev',
  'diff',
  'explain',
  'explorer',
  'infra',
  'invoke',
  'job',
  'messages',
  'mock',
  'openapi',
  'outbox',
  'routes',
  'token',
  'trace',
  'upgrade',
  'webhook',
};

/// The example of each command that needs an argument.
const _examples = {
  'add': 'cadence add job SendReminder',
  'build': 'cadence build lambda',
  'create': 'cadence create my_notes',
  'diff': 'cadence diff main',
  'explain': 'cadence explain GET /notes/nte_1',
  'explorer': 'cadence explorer --env prod',
  'infra': 'cadence infra export --format json',
  'invoke': 'cadence invoke event.json',
  'job': 'cadence job retry job_1 --env prod',
  'messages': 'cadence messages init',
  'outbox': 'cadence outbox --env prod',
  'token': 'cadence token --sub usr_1',
  'trace': 'cadence trace req_1',
  'webhook': 'cadence webhook send stripe payment_intent.succeeded',
};

/// Gives the lines of [usage] for the [command]: each block that starts with the name of the command.
///
/// Gives `null` if [usage] has no block for the command.
String? commandUsage(String command) {
  final lines = <String>[];
  var inside = false;
  for (final line in usage.split('\n')) {
    // A line with two spaces and a word starts the block of a command. The other lines continue the block.
    if (RegExp(r'^  (\S+)').firstMatch(line) case final start?) inside = start[1] == command;
    if (inside) lines.add(line);
  }
  return lines.isEmpty ? null : ['Usage of cadence $command:', ...lines].join('\n');
}

/// Gives the text of `cadence --version`: the version of `cadence_cli` and of each cadence package in [locked].
String versionText(Map<String, String> locked) => [
  'cadence_cli $cliVersion',
  for (final MapEntry(key: name, value: version) in locked.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
    if (name != 'cadence_cli') '$name $version (pubspec.lock)',
].join('\n');

/// Writes the help of the [topic] to [out], and gives the exit code.
int _helpOf(StringSink out, StringSink err, String topic) {
  if (commandUsage(topic) case final text?) {
    out.writeln(text);
    return exitOk;
  }
  err.writeln('cadence: there is no command $topic. Run cadence --help to see the commands.');
  return exitUsage;
}

/// Writes why the arguments [rest] of the [command] are wrong, and the help of the command, to [err].
void _wrongArguments(StringSink err, String command, List<String> rest) {
  final example = _examples[command];
  final firstOption = rest.where((argument) => argument.startsWith('-')).firstOrNull;
  if (rest.every((argument) => argument.startsWith('-')) && example != null) {
    err.writeln('cadence $command needs an argument, for example $example.');
  } else if (firstOption != null) {
    err.writeln('cadence $command: the option $firstOption is unknown, or its value is wrong.');
  } else {
    err.writeln('cadence $command: the arguments ${rest.join(' ')} are wrong.');
  }
  if (commandUsage(command) case final text?) err.writeln(text);
}
