/// The exit codes of the `cadence` command.
library;

/// The exit code for a correct run.
const exitOk = 0;

/// The exit code for a problem that the command found, for example a failed check.
const exitProblem = 1;

/// The exit code for an unknown command or option: `EX_USAGE` of `sysexits.h`.
const exitUsage = 64;

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
const exitConfig = 78;
