/// The key of the local issuer of `cadence dev --auth local` and `cadence token`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The `iss` of the local issuer.
const localIssuerUrl = 'http://localhost:8787';

/// The `aud` of the tokens of the local issuer.
const localAudience = 'cadence-dev';

/// Reads the seed of the key of the local issuer from `.dart_tool/cadence/local_issuer.json` in [directory].
///
/// If the file does not exist, writes a new random seed of 32 bytes to it. The same seed gives the same key. Thus a
/// token of `cadence token` stays valid after `cadence dev` starts again. If the file cannot be read or written,
/// gives `Fail` with `Unavailable`. This method does not throw.
///
/// On Linux and macOS, only the owner can read or write the file (mode `600`). The method makes the file empty,
/// changes its mode, and then writes the seed. Another user of the machine thus cannot read the seed and make
/// tokens that the dev server accepts. On Windows, the folder of the user keeps the file private.
Future<Checked<List<int>>> localIssuerSeed(Directory directory) async {
  final file = File('${directory.absolute.path}/.dart_tool/cadence/local_issuer.json');
  try {
    if (await file.exists()) {
      final data = jsonDecode(await file.readAsString());
      if (data case {'seed': final String text}) {
        final seed = base64Url.decode(text);
        if (seed.length == 32) return Pass(seed);
      }
    }
    final random = Random.secure();
    final seed = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    await file.parent.create(recursive: true);
    await file.writeAsString('');
    if (!Platform.isWindows) {
      final changed = await Process.run('chmod', ['600', file.path]);
      if (changed.exitCode != 0) {
        await file.delete();
        return Fail(
          Issues.of(
            Issue(const Unavailable(), hint: Because('only the owner can read ${file.path}: ${changed.stderr}')),
          ),
        );
      }
    }
    await file.writeAsString(jsonEncode({'seed': base64Url.encode(seed)}));
    return Pass(seed);
  } on Object catch (error) {
    return Fail(
      Issues.of(Issue(const Unavailable(), hint: Because('the key of the local issuer in ${file.path}: $error'))),
    );
  }
}

/// Makes the local issuer with the [seed]. The tokens of the issuer have [localIssuerUrl] and [localAudience].
LocalIssuer localIssuer(List<int> seed) => .new(issuer: localIssuerUrl, audience: localAudience, seed: seed);
