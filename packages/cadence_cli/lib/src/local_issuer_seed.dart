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

/// Gives the file of the seed of the local issuer: `.dart_tool/cadence/local_issuer.json` in [directory].
File localIssuerFile(Directory directory) => .new('${directory.absolute.path}/.dart_tool/cadence/local_issuer.json');

/// Reads the seed of the key of the local issuer from `.dart_tool/cadence/local_issuer.json` in [directory].
///
/// If the file does not exist, writes a new random seed of 32 bytes to it. The same seed gives the same key. Thus a
/// token of `cadence token` stays valid after `cadence dev` starts again. If the file cannot be read or written,
/// gives `Fail` with `Unavailable`. This method does not throw.
///
/// On Linux and macOS, only the owner can open the folder `.dart_tool/cadence` (mode `700`). Only the owner can
/// read or write the file (mode `600`). The method sets the mode of the folder before it makes the file. It also
/// sets the mode of a file that an older version wrote. Another user of the machine thus cannot read the seed and make
/// tokens that the dev server accepts.
///
/// On Windows, the folder gets no inherited access rule, and only the current user gets full control of it
/// (`icacls /inheritance:r`). The file gets the rule of the folder. A project out of the folder of the user, for
/// example in `C:\src`, thus also keeps the seed private.
Future<Checked<List<int>>> localIssuerSeed(Directory directory) async {
  final file = localIssuerFile(directory);
  try {
    await file.parent.create(recursive: true);
    if (await _ownerOnly('700', file.parent.path) case final failed?) return failed;
    if (await _storedSeed(file) case final stored?) return stored;
    return await _newSeed(file);
  } on Object catch (error) {
    return Fail(
      Issues.of(
        Issue(
          const Unavailable(),
          hint: Because('The key of the local issuer in ${file.path} cannot be read or written ($error).'),
        ),
      ),
    );
  }
}

/// Gives the seed in the [file], or `null` if the file does not exist or has no seed of 32 bytes.
///
/// If the access rule of the file cannot change, gives the `Fail`. This function can throw.
Future<Checked<List<int>>?> _storedSeed(File file) async {
  if (!await file.exists()) return null;
  if (await _ownerOnly('600', file.path) case final failed?) return failed;
  final data = jsonDecode(await file.readAsString());
  if (data case {'seed': final String text}) {
    final seed = base64Url.decode(text);
    if (seed.length == _seedBytes) return Pass(seed);
  }
  return null;
}

/// Writes a new random seed of 32 bytes to the [file], and gives it.
///
/// The file is empty and private before it gets the seed. If the access rule cannot change, deletes the file and
/// gives the `Fail`. This function can throw.
Future<Checked<List<int>>> _newSeed(File file) async {
  final random = Random.secure();
  final seed = [for (var i = 0; i < _seedBytes; i++) random.nextInt(_byteValues)];
  await file.writeAsString('');
  if (await _ownerOnly('600', file.path) case final failed?) {
    await file.delete();
    return failed;
  }
  await file.writeAsString(jsonEncode({'seed': base64Url.encode(seed)}));
  return Pass(seed);
}

/// Gives the [mode] to the file or folder at [path], so only the owner can use it.
///
/// On Windows, a folder (mode `700`) gets no inherited access rule, and the current user gets full control. Each new
/// file and folder in it gets the same rule. A file needs no change on Windows.
///
/// If `chmod` or `icacls` fails, gives `Fail` with `Unavailable`. Else gives `null`.
Future<Fail<Never>?> _ownerOnly(String mode, String path) async {
  if (Platform.isWindows && mode != '700') return null;
  final changed = Platform.isWindows
      ? await Process.run('icacls', [path, '/inheritance:r', '/grant:r', '${_windowsUser()}:(OI)(CI)F'])
      : await Process.run('chmod', [mode, path]);
  if (changed.exitCode == 0) return null;
  return Fail(
    Issues.of(
      Issue(
        const Unavailable(),
        hint: Because('The access of $path cannot be limited to the owner (${'${changed.stderr}'.trim()}).'),
      ),
    ),
  );
}

/// The current user of Windows, with the domain if there is one.
String _windowsUser() {
  final environment = Platform.environment;
  final user = environment['USERNAME'] ?? '';
  return switch (environment['USERDOMAIN']) {
    final domain? when domain.isNotEmpty => '$domain\\$user',
    _ => user,
  };
}

/// Makes the local issuer with the [seed]. The tokens of the issuer have [localIssuerUrl] and [localAudience].
LocalIssuer localIssuer(List<int> seed) => .new(issuer: localIssuerUrl, audience: localAudience, seed: seed);

/// The length in bytes of the seed of the local issuer.
const _seedBytes = 32;

/// The number of values of a byte.
const _byteValues = 256;
