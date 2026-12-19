import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/build_command.dart';
import 'package:cadence_cli/src/lambda_zip.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The parts of the one entry of a zip, read from its central directory.
typedef _Entry = ({String name, int madeBy, int method, int crc, int mode, List<int> data});

/// Reads the one entry of the [zip], as a reader of zip reads it: the end record, the central directory, and the
/// data that the local header points to.
_Entry _read(Uint8List zip) {
  final bytes = ByteData.sublistView(zip);
  final end = zip.length - 22;
  expect(bytes.getUint32(end, Endian.little), 0x06054b50, reason: 'the end record');
  expect(bytes.getUint16(end + 10, Endian.little), 1, reason: 'one entry');
  final central = bytes.getUint32(end + 16, Endian.little);
  expect(bytes.getUint32(central, Endian.little), 0x02014b50, reason: 'the central directory');
  final nameLength = bytes.getUint16(central + 28, Endian.little);
  final local = bytes.getUint32(central + 42, Endian.little);
  final size = bytes.getUint32(central + 20, Endian.little);
  final localName = bytes.getUint16(local + 26, Endian.little);
  final data = local + 30 + localName + bytes.getUint16(local + 28, Endian.little);
  return (
    name: utf8.decode(zip.sublist(central + 46, central + 46 + nameLength)),
    madeBy: bytes.getUint16(central + 4, Endian.little) >> 8,
    method: bytes.getUint16(central + 10, Endian.little),
    crc: bytes.getUint32(central + 16, Endian.little),
    mode: bytes.getUint32(central + 38, Endian.little) >> 16,
    data: zip.sublist(data, data + size),
  );
}

void main() {
  group('the zip of a Lambda function', () {
    test('has the program bootstrap with the Unix mode 0755, stored', () {
      final entry = _read(lambdaZip(utf8.encode('x')));
      expect(entry.name, 'bootstrap');
      expect(entry.madeBy, 3, reason: 'Unix attributes');
      expect(entry.mode, 0x81ed);
      expect(entry.mode & 0x1ff, 0x1ed, reason: 'rwxr-xr-x');
      expect(entry.method, 0);
      expect(entry.crc, 0x8cdc1683, reason: 'the CRC-32 of "x"');
      expect(entry.data, utf8.encode('x'));
    });

    test('is the same for the same program, and holds a large program', () {
      final program = List.generate(300000, (index) => index * 7 & 0xff);
      expect(lambdaZip(program), lambdaZip(program));
      expect(_read(lambdaZip(program)).data, program);
    });
  });

  group('the options of cadence build', () {
    test('lambda has the defaults arm64 and build/function.zip', () {
      final options = BuildLambdaOptions.tryParse(['lambda'])!;
      expect((options.arch, options.out), ('arm64', 'build/function.zip'));
    });

    test('--arch and --out change the defaults', () {
      final options = BuildLambdaOptions.tryParse(['lambda', '--out', 'dist/api.zip', '--arch', 'x64'])!;
      expect((options.arch, options.out), ('x64', 'dist/api.zip'));
    });

    test('a wrong, repeated or missing option is refused', () {
      for (final rest in [
        <String>[],
        ['docker'],
        ['lambda', '--arch'],
        ['lambda', '--arch', 'riscv'],
        ['lambda', '--out', ''],
        ['lambda', '--out', '--arch'],
        ['lambda', '--out', 'a.zip', '--out', 'b.zip'],
        ['lambda', '--name', 'api'],
      ]) {
        expect(BuildLambdaOptions.tryParse(rest), isNull, reason: '$rest');
      }
    });
  });

  group('cadence build lambda', () {
    late Directory dir;
    late StringBuffer out;
    late StringBuffer err;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_build_');
      out = StringBuffer();
      err = StringBuffer();
    });

    tearDown(() => dir.delete(recursive: true));

    Future<Checked<void>> fakeCompile(Directory service, String arch, File program) async {
      await program.writeAsString('program for $arch');
      return Checked.ok;
    }

    test('writes the zip with the compiled program, and deletes the program', () async {
      await File('${dir.path}/bin/bootstrap.dart').create(recursive: true);
      final code = await buildLambda(
        const BuildLambdaOptions(arch: 'x64'),
        directory: dir,
        out: out,
        err: err,
        compile: fakeCompile,
      );
      expect(code, exitOk, reason: '$err');
      final entry = _read(await File('${dir.path}/build/function.zip').readAsBytes());
      expect(utf8.decode(entry.data), 'program for x64');
      expect(File('${dir.path}/build/bootstrap').existsSync(), isFalse);
      expect('$out', contains('function.zip'));
    });

    for (final name in ['function.zip', 'bootstrap']) {
      test('with --out $name, does not change the other files of the folder', () async {
        await File('${dir.path}/bin/bootstrap.dart').create(recursive: true);
        final other = File('${dir.path}/${name == 'bootstrap' ? 'function.zip' : 'bootstrap'}');
        await other.writeAsString('a file of the user');
        final options = BuildLambdaOptions(out: name);
        expect(await buildLambda(options, directory: dir, out: out, err: err, compile: fakeCompile), exitOk);
        expect(_read(await File('${dir.path}/$name').readAsBytes()).name, 'bootstrap');
        expect(await other.readAsString(), 'a file of the user');
      });
    }

    test('without bin/bootstrap.dart, or after a failed compile, writes no zip', () async {
      expect(
        await buildLambda(const BuildLambdaOptions(), directory: dir, out: out, err: err, compile: fakeCompile),
        exitConfig,
      );
      expect('$err', contains('no bin/bootstrap.dart'));
      await File('${dir.path}/bin/bootstrap.dart').create(recursive: true);
      final code = await buildLambda(
        const BuildLambdaOptions(),
        directory: dir,
        out: out,
        err: err,
        compile: (service, arch, program) async =>
            Fail(Issues.single(const Unavailable(), hint: const Because('a compile error'))),
      );
      expect(code, exitProblem);
      expect('$err', allOf(contains('did not compile for Linux on arm64'), contains('a compile error')));
      expect(File('${dir.path}/build/function.zip').existsSync(), isFalse);
    });

    test('a wrong option gives the usage', () async {
      expect(await runCli(['build', 'lambda', '--arch', 'riscv'], directory: dir, out: out, err: err), exitUsage);
      expect('$err', contains('build lambda [--arch arm64|x64]'));
    });

    test('compiles a real bootstrap for Linux', tags: 'e2e', () async {
      final service = Directory('../../examples/aws_deploy').absolute;
      final zip = '${dir.path}/function.zip';
      final code = await runCli(['build', 'lambda', '--out', zip], directory: service, out: out, err: err);
      expect(code, exitOk, reason: '$err');
      final program = _read(await File(zip).readAsBytes()).data;
      expect(program.sublist(0, 4), [0x7f, 0x45, 0x4c, 0x46], reason: 'a Linux program starts with ELF');
      expect(program[18], 0xb7, reason: 'the machine AArch64');
    });
  });
}
