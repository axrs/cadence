/// The samples of the README of `cadence_uploads`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

import '../guides/uploads.dart';

/// Builds an app with the upload store on the local disk, for a server with no cloud storage.
///
/// The [uploadSecret] signs the URLs of the tickets.
Future<Checked<App<ProfileDeps, ProfileDeps>>> localDiskApp(
  List<Route<Object?, ProfileDeps>> shopRoutes,
  List<int> uploadSecret,
) async {
  // #docregion local
  final store = (await LocalDiskUploadStore.create(
    directory: Platform.environment['SHOP_UPLOAD_DIR'] ?? '.cadence/uploads',
    secret: uploadSecret, // 32 random bytes or more
    baseUri: Uri.parse('http://localhost:8080'),
  )).valueOrNull!;

  final app = App.build(
    routes: [...shopRoutes, ...uploads.routes, store.route<ProfileDeps>()],
    root: (uploads: store, avatars: <String, String>{}),
    interceptors: [store.interceptor<ProfileDeps>()],
  );
  // #enddocregion local
  return app;
}
