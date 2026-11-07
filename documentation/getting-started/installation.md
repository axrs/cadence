# Installation

Install the Dart SDK and the `cadence` command, and check that they work. This page describes cadence 0.1, a
pre-release.

## The Dart SDK

cadence needs Dart 3.11 or later. Each cadence package and each project of `cadence create` says
`sdk: ^3.11.0`. Install Dart from [dart.dev](https://dart.dev/get-dart), or use the SDK of Flutter. Then check the
version:

```sh
dart --version
```

If the Dart is older, `cadence create` stops before it writes a file, and tells the version that it found.

## The cadence command

The cadence packages are not on pub.dev yet. Until they are, install the command from a checkout of the cadence
repository. The pages of this section use the folder `~/cadence` for the checkout:

```sh
git clone https://github.com/axrs/cadence ~/cadence
cd ~/cadence
dart pub get
dart pub global activate --source path packages/cadence_cli
```

`dart pub global activate` puts the command `cadence` in the `bin` folder of the pub cache. If your shell cannot
find `cadence`, add that folder to your `PATH`. `dart pub global activate` gives the folder when it is not on the
path.

When the packages are on pub.dev, this is one command:

```sh
dart pub global activate cadence_cli
```

## Check it

```sh
cadence --help
```

The command lists its commands, from `add` to `webhook`, with their options. The
[CLI reference](../reference/README.md) describes each one.

## Next

[The first service](first-service.md): make a service, serve it, and send it requests.
