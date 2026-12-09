import 'dart:io';

import 'package:cadence_cli/src/create_command.dart';
import 'package:cadence_cli/src/dart_program.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  /// Finds `dart` on Windows, with a compiled command and the files of [files].
  Checked<DartProgram> onWindows(String path, Set<String> files, {Map<String, String> more = const {}}) => findDart(
    resolvedExecutable: r'C:\tools\cadence.exe',
    environment: {'Path': path, ...more},
    windows: true,
    exists: files.contains,
  );

  test('a command that runs on the Dart VM uses the same dart', () {
    expect(
      findDart(resolvedExecutable: r'C:\sdk\bin\dart.exe', environment: const {}, windows: true, exists: (_) => false),
      isA<Pass<DartProgram>>().having((pass) => pass.value.path, 'path', r'C:\sdk\bin\dart.exe'),
    );
  });

  test('the variable DART names the program', () {
    final found = onWindows(r'C:\other', {r'D:\dart\dart.exe'}, more: const {'DART': r'D:\dart\dart.exe'});
    expect(found.valueOrNull?.path, r'D:\dart\dart.exe');
    expect(found.valueOrNull?.shell, isFalse);
  });

  test('a folder of the PATH with dart.exe gives the program, with no shell', () {
    final found = onWindows(r'C:\empty;C:\dart\bin\;C:\later', {r'C:\dart\bin\dart.exe', r'C:\later\dart.exe'});
    expect(found.valueOrNull?.path, r'C:\dart\bin\dart.exe');
    expect(found.valueOrNull?.shell, isFalse);
  });

  test('a folder with only dart.bat gives the dart.exe of the SDK that it starts', () {
    final found = onWindows(r'C:\flutter\bin', {
      r'C:\flutter\bin\dart.bat',
      r'C:\flutter\bin\cache\dart-sdk\bin\dart.exe',
    });
    expect(found.valueOrNull?.path, r'C:\flutter\bin\cache\dart-sdk\bin\dart.exe');
    expect(found.valueOrNull?.shell, isFalse);
  });

  test('a batch file with no SDK next to it is the last choice, through the shell', () {
    final found = onWindows(r'C:\shims', {r'C:\shims\dart.cmd'});
    expect(found.valueOrNull?.path, 'dart');
    expect(found.valueOrNull?.shell, isTrue);
  });

  test('no dart at all gives Unavailable, and does not throw', () {
    expect(onWindows(r'C:\empty', const {}), isA<Fail<DartProgram>>());
  });

  test('on other systems, the PATH gives dart, else the system finds dart with no shell', () {
    Checked<DartProgram> find(Set<String> files) => findDart(
      resolvedExecutable: '/usr/local/bin/cadence',
      environment: const {'PATH': '/usr/bin:/opt/dart/bin'},
      windows: false,
      exists: files.contains,
    );
    expect(find({'/opt/dart/bin/dart'}).valueOrNull?.path, '/opt/dart/bin/dart');
    expect(find(const {}).valueOrNull, isA<DartProgram>().having((program) => program.shell, 'shell', isFalse));
  });

  for (final character in DartProgram.shellCharacters) {
    test('through the shell, an argument with the character $character of cmd.exe is refused', () {
      const shell = DartProgram('dart', shell: true);
      expect(shell.check(['run', 'C:\\a${character}b\\main.dart']), isA<Fail<void>>());
    });
  }

  test('through the shell, an argument with a space passes', () {
    expect(const DartProgram('dart', shell: true).check(['run', r'C:\my notes\main.dart']), isA<Pass<void>>());
  });

  test('without the shell, an argument with a character of cmd.exe passes', () {
    expect(const DartProgram(r'C:\dart.exe').check(['run', r'C:\a&b\main.dart']), isA<Pass<void>>());
  });

  test(
    'dartStep gives an argument with & to dart, and no shell reads it',
    () async {
      final directory = await Directory.systemTemp.createTemp('cadence_a&b_');
      addTearDown(() => directory.delete(recursive: true));
      final script = File('${directory.path}${Platform.pathSeparator}say.dart');
      await script.writeAsString(
        r"void main(List<String> args) => print('said ${args.join()}');"
        '\n',
      );
      expect(findDart().valueOrNull?.shell, isFalse);
      final ran = await dartStep(directory.path, ['run', script.path, 'x&echo y']);
      expect(ran.valueOrNull?.$1, 0);
      expect(ran.valueOrNull?.$2, contains('said x&echo y'));
    },
    testOn: 'windows',
  );
}
