import 'package:build/build.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'support/resolve.dart';

void main() {
  test('the option endpoints gives the libraries, each with its output in lib', () {
    final read = readEndpointLibraries([
      'package:shop_contracts/products/get_product.dart',
      'package:shop_contracts/refunds/create_refund.dart',
    ]);
    expect(read.errors, isEmpty);
    expect(read.libraries.map(responsesPathOf), [
      'lib/products/get_product.responses.g.dart',
      'lib/refunds/create_refund.responses.g.dart',
    ]);
  });

  test('the option endpoints collects each problem', () {
    expect(readEndpointLibraries('package:a/a.dart').errors, ['endpoints: give a list of package: URIs.']);
    final read = readEndpointLibraries([
      'lib/a.dart',
      'package:a/a.txt',
      42,
      'package:a',
      'package:a/b.dart',
      'package:c/b.dart',
    ]);
    expect(read.libraries, [Uri.parse('package:a/b.dart')]);
    expect(read.errors, [
      'endpoints: "lib/a.dart" is not a package: URI of a Dart library.',
      'endpoints: "package:a/a.txt" is not a package: URI of a Dart library.',
      'endpoints: "42" is not a package: URI of a Dart library.',
      'endpoints: "package:a" is not a package: URI of a Dart library.',
      'endpoints: "package:c/b.dart" gives the same output as another library.',
    ]);
  });

  test('with no option, the builder writes the results next to each library of the package', () {
    final builder = clientResponsesBuilder(const BuilderOptions({}));
    expect(builder, isA<ClientResponsesBuilder>());
    expect(builder.buildExtensions, {
      '.dart': ['.responses.g.dart'],
    });
  });

  test('with the option endpoints, the builder writes the results of the libraries in the package that builds', () {
    final builder = clientResponsesBuilder(
      const BuilderOptions({
        'endpoints': ['package:shop_contracts/products/get_product.dart'],
      }),
    );
    expect(builder, isA<PackageResponsesBuilder>());
    expect(builder.buildExtensions, {
      r'$package$': ['lib/products/get_product.responses.g.dart'],
    });
  });

  test('the results of an endpoint library of another package import it with its package URI', () async {
    final generated = generateClientResponses(
      await resolveLibrary('test/fixtures/client_endpoints.dart'),
      source: 'package:shop_contracts/client_endpoints.dart',
    );
    expect(generated.errors, isEmpty);
    expect(generated.source, contains("import 'package:shop_contracts/client_endpoints.dart';"));
  });
}
