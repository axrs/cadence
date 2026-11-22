/// The samples of the guide to static files that read a folder of the disk.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';

import 'static_files.dart';

// #docregion folder
/// The routes of the front end, from the [folder] of the build, for example `build/web`.
List<Route<Object?, D>> folderRoutes<D>(String folder) => frontEndRoutes<D>(DirectorySource(folder));
// #enddocregion folder

// #docregion lambda
/// The routes of the front end on Lambda, from the folder `public` of the deployment package.
///
/// Lambda gives the folder of the package in `LAMBDA_TASK_ROOT`. The folder is read-only.
List<Route<Object?, D>> lambdaRoutes<D>([Map<String, String>? environment]) {
  final task = (environment ?? Platform.environment)['LAMBDA_TASK_ROOT'] ?? Directory.current.path;
  return frontEndRoutes<D>(DirectorySource('$task/public'));
}
// #enddocregion lambda
