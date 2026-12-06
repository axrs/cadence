/// The cadence command line: the configuration of a service in `cadence.yaml`, and the commands.
///
/// The command `cadence` calls [runCli]. The `documentation/reference/cli.md` page of the cadence repository lists
/// each command and its options.
///
/// ## The public API
///
/// - [runCli]: runs one command, and gives its exit code: [exitOk], [exitProblem], [exitUsage] or [exitConfig].
/// - [CadenceConfig], [FunctionRef] and [IndexTable]: the configuration in `cadence.yaml`.
/// - [Codemod], [RenameIdentifier], [codemods], [codemodsFor] and [compareVersions]: the codemods of
///   `cadence upgrade`.
/// - [AppRunner], [DartAppRunner], [SnapshotReader], [WebhookPost], [LintRunner], [LintFinding], [IssueFinder],
///   [FoundIssue] and [DevApi]: the types of the parameters of [runCli].
///
/// The other parts of the package are not public. They can change in each version.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_cli.dart';

export 'src/app_runner.dart' show AppRunner, DartAppRunner;
export 'src/cadence_config.dart' show CadenceConfig, FunctionRef, IndexTable, loadCadenceConfig, parseCadenceConfig;
export 'src/diff_command.dart' show SnapshotReader;
export 'src/exit_codes.dart' show exitConfig, exitOk, exitProblem, exitUsage;
export 'src/lints.dart' show LintFinding, LintRunner;
export 'src/run_cli.dart' show runCli;
export 'src/suggest_issues.dart' show FoundIssue, IssueFinder;
export 'src/trace_command.dart' show DevApi;
export 'src/upgrade_command.dart' show Codemod, RenameIdentifier, codemods, codemodsFor, compareVersions;
export 'src/webhook_command.dart' show WebhookPost;
