import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/docs_rules.dart';

void main() {
  group('slugOf and anchorsOf', () {
    test('a heading becomes lower case, with no punctuation, and with - for each space', () {
      expect(slugOf('The `docs` tree, and its checks!'), 'the-docs-tree-and-its-checks');
      expect(slugOf('[Links](x.md) <b>bold</b> under_score'), 'links-bold-under_score');
      expect(slugOf('`cadence trace <requestId>`'), 'cadence-trace-requestid');
    });

    test('a second heading with the same text gets -1, and an <a id> is an anchor', () {
      const text = '# Pages\n\n## Pages\n\n<a id="custom"></a>\n\n```\n# Not a heading\n```\n';
      expect(anchorsOf(text), {'pages', 'pages-1', 'custom'});
    });
  });

  test('linksOf finds inline and reference links, but not links in code', () {
    const text = '[a](a.md) and [b](<b c.md> "title")\n`[c](c.md)`\n```\n[d](d.md)\n```\n[e]: e.md#top\n';
    expect([for (final link in linksOf(text)) '${link.line} ${link.target}'], ['1 a.md', '1 b c.md', '6 e.md#top']);
  });

  test('regionOf gives the region with no marks of other regions and no common indent', () {
    const source =
        'a\n  // #docregion one\n  void f() {\n    // #docregion two\n    g();\n    // #enddocregion two\n  }\n\n  // #enddocregion one\n';
    expect(regionOf(source, 'one'), 'void f() {\n  g();\n}');
    expect(regionOf(source, 'two'), 'g();');
    expect(regionOf(source, 'three'), isNull);
  });

  test('unmarkedDartBlocks gives the line of each Dart block with no sample mark before it', () {
    const text =
        '<!-- sample: a.dart#r -->\n\n```dart\nint x = 1;\n```\n'
        'text\n```dart\nint y = 2;\n```\n'
        '```sh\ndart test\n```\n'
        '```dart\n```\n';
    expect(unmarkedDartBlocks(text), [7, 13]);
  });

  test('regionOf reads the marks of a SQL file, which start with --', () {
    const source = '-- #docregion table\nCREATE TABLE t (id text);\n-- #enddocregion table\n';
    expect(regionOf(source, 'table'), 'CREATE TABLE t (id text);');
  });

  group('sampleProblems', () {
    late Directory samples;

    setUp(() async {
      samples = await Directory.systemTemp.createTemp('samples_');
      File('${samples.path}/a.dart').writeAsStringSync('// #docregion r\nint x = 1;\n// #enddocregion r\n');
    });
    tearDown(() => samples.delete(recursive: true));

    List<String> problems(String text) => [
      for (final (:line, :message) in sampleProblems(text, samples)) '$line $message',
    ];

    test('a block equal to its region has no problem', () {
      expect(problems('<!-- sample: a.dart#r -->\n\n```dart\nint x = 1;\n```\n'), isEmpty);
    });

    test('a sample that drifted, a missing file, a missing region and a missing block each give the line', () {
      expect(
        problems(
          '<!-- sample: a.dart#r -->\n```dart\nint x = 2;\n```\n'
          '<!-- sample: b.dart#r -->\n```\n```\n'
          '<!-- sample: a.dart#s -->\n```\n```\n'
          '<!-- sample: a.dart#r -->\ntext\n',
        ),
        [
          '2 the sample a.dart#r is not equal to its source',
          '5 the sample b.dart#r names no file',
          '8 the sample a.dart#s names no region of the file',
          '11 the sample a.dart#r has no code block after it',
        ],
      );
    });
  });

  group('checkDocs', () {
    late Directory root;

    setUp(() async => root = await Directory.systemTemp.createTemp('check_docs_'));
    tearDown(() => root.delete(recursive: true));

    void write(String path, String text) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    List<String> problems() => [for (final problem in checkDocs(root)) '$problem'];

    test('a tree with each page in an index and each link correct has no problem', () {
      write('documentation/README.md', '# Home\n\n[Guides](guides/README.md)\n');
      write('documentation/guides/README.md', '# Guides\n\n[CORS](cors.md#setup) and [home](../README.md#home)\n');
      write('documentation/guides/cors.md', '# CORS\n\n## Setup\n\n[back](README.md) [web](https://example.com)\n');
      write('packages/a/README.md', '# a\n\n[docs](../../documentation/guides/cors.md)\n');
      expect(problems(), isEmpty);
    });

    test('a broken link, a broken anchor and a page in no index each give the file and the line', () {
      write('documentation/README.md', '# Home\n\n[Guides](guides/README.md)\n');
      write('documentation/guides/README.md', '# Guides\n\n[CORS](cors.md#nothing)\n');
      write('documentation/guides/cors.md', '# CORS\n');
      write('documentation/guides/lost.md', '# Lost\n');
      write('documentation/orphan/README.md', '# Orphan\n');
      write('packages/a/README.md', '# a\n\nline\n[gone](gone.md)\n');
      expect(problems(), [
        'documentation/guides/README.md:3: the link cors.md#nothing names no heading of documentation/guides/cors.md',
        'packages/a/README.md:4: the link gone.md names no file',
        'documentation/guides/lost.md:1: the page is in no index: link it from documentation/guides/README.md',
        'documentation/orphan/README.md:1: the page is in no index: link it from documentation/README.md',
      ]);
    });

    test('a bad percent escape in a link is a problem, not an exception', () {
      write('documentation/README.md', '# Home\n\n[bad](a%zz.md)\n');
      expect(problems(), ['documentation/README.md:3: the link a%zz.md has a percent escape that is not correct']);
    });

    test('the example page of a package is checked too', () {
      write('documentation/README.md', '# Home\n');
      write('packages/a/README.md', '# a\n\n[example](example/README.md)\n');
      write('packages/a/example/README.md', '# Example\n\n[home](../../../documentation/README.md) [gone](gone.md)\n');
      expect(problems(), ['packages/a/example/README.md:3: the link gone.md names no file']);
    });

    test('a sample mark of a README is relative to the README, and a page mark to documentation/samples', () {
      const region = '// #docregion r\nint x = 1;\n// #enddocregion r\n';
      write('documentation/samples/lib/a.dart', region);
      write('documentation/README.md', '# Home\n\n<!-- sample: lib/a.dart#r -->\n```dart\nint x = 1;\n```\n');
      write(
        'packages/a/README.md',
        '# a\n\n<!-- sample: ../../documentation/samples/lib/a.dart#r -->\n```dart\nint x = 1;\n```\n',
      );
      write(
        'packages/a/example/README.md',
        '# Example\n\n<!-- sample: lib/a.dart#r -->\n```dart\nint x = 1;\n```\n',
      );
      expect(problems(), ['packages/a/example/README.md:3: the sample lib/a.dart#r names no file']);
    });

    test('a Dart block of a README of a package needs a sample mark; a page and other languages do not', () {
      write('documentation/README.md', '# Home\n\n```dart\nint x = 1;\n```\n');
      write('packages/a/README.md', '# a\n\n```yaml\na: 1\n```\n\n```dart\nint x = 1;\n```\n');
      write('packages/a/example/README.md', '# Example\n\n```dart\nint x = 1;\n```\n');
      expect(problems(), [
        'packages/a/README.md:7: the Dart block has no sample mark: put its code in a region of '
            'documentation/samples, and write <!-- sample: <file>#<region> --> before the block',
        'packages/a/example/README.md:3: the Dart block has no sample mark: put its code in a region of '
            'documentation/samples, and write <!-- sample: <file>#<region> --> before the block',
      ]);
    });

    test('an index can link to the folder of a section, not to its README.md', () {
      write('documentation/README.md', '# Home\n\n[Guides](guides/)\n');
      write('documentation/guides/README.md', '# Guides\n');
      expect(problems(), isEmpty);
    });
  });

  test('the documentation of this repository agrees with the rules', () {
    expect([for (final problem in checkDocs(Directory('.'))) '$problem'], isEmpty);
  });
}
