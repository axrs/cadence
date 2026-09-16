# cadence

The cadence core. The decision engine, routes, codecs, units of work and effects.

This package does not know about a transport. The adapter packages connect it to a server.
Do not import `dart:io`, `shelf`, `dart_frog` or an AWS SDK in this package.

Status: **pre-release**. This package has no public API yet.
