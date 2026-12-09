import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// The keys and the expected values come from the worked examples of the AWS documentation.
const exampleKeys = AwsCredentials(
  accessKeyId: 'AKIDEXAMPLE',
  secretAccessKey: 'wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY',
);
const s3Keys = AwsCredentials(
  accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
  secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
);
final august = DateTime.utc(2015, 8, 30, 12, 36);
final may = DateTime.utc(2013, 5, 24);

String hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('the signing key agrees with the example of the AWS documentation', () {
    const signer = SigV4(exampleKeys, region: 'us-east-1', service: 'iam');
    expect(hex(signer.signingKey('20120215')), 'f4780e2d9f65fa895f9c67b32ce1baf0b0d8a43505a000a1a9e090d414db404d');
    expect(hex(signer.signingKey('20150830')), 'c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9');
  });

  test('get-vanilla of the AWS test suite', () {
    const signer = SigV4(exampleKeys, region: 'us-east-1', service: 'service');
    final headers = signer.signHeaders(method: 'GET', url: Uri.parse('https://example.amazonaws.com/'), at: august);
    expect(headers['x-amz-date'], '20150830T123600Z');
    expect(
      headers['authorization'],
      'AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, '
      'SignedHeaders=host;x-amz-date, Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31',
    );
    expect(headers, isNot(contains('x-amz-content-sha256')));
  });

  group('the IAM ListUsers example', () {
    const signer = SigV4(exampleKeys, region: 'us-east-1', service: 'iam');
    final url = Uri.parse('https://iam.amazonaws.com/?Action=ListUsers&Version=2010-05-08');
    final canonical = signer.canonicalRequest(
      method: 'GET',
      url: url,
      query: const [('Version', '2010-05-08'), ('Action', 'ListUsers')],
      headers: const {
        'content-type': 'application/x-www-form-urlencoded; charset=utf-8',
        'host': 'iam.amazonaws.com',
        'x-amz-date': '20150830T123600Z',
      },
      payloadSha256: emptyPayloadSha256,
    );

    test('gives the canonical request', () {
      expect(
        canonical,
        'GET\n/\nAction=ListUsers&Version=2010-05-08\n'
        'content-type:application/x-www-form-urlencoded; charset=utf-8\nhost:iam.amazonaws.com\n'
        'x-amz-date:20150830T123600Z\n\ncontent-type;host;x-amz-date\n$emptyPayloadSha256',
      );
    });

    test('gives the string to sign', () {
      expect(
        signer.stringToSign(canonical, '20150830T123600Z').split('\n').last,
        'f536975d06c0309214f805bb90ccff089219ecd68b2577efef23edd43b7e1a59',
      );
    });

    test('gives the signature', () {
      const type = {'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8'};
      final headers = signer.signHeaders(method: 'GET', url: url, at: august, headers: type);
      expect(
        headers['authorization'],
        endsWith(
          'SignedHeaders=content-type;host;x-amz-date, '
          'Signature=5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7',
        ),
      );
    });
  });

  test('the S3 GetObject example signs x-amz-content-sha256 and the range', () {
    const signer = SigV4(s3Keys, region: 'us-east-1', service: 's3');
    final headers = signer.signHeaders(
      method: 'GET',
      url: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
      at: may,
      headers: const {'Range': 'bytes=0-9'},
    );
    expect(headers['x-amz-content-sha256'], emptyPayloadSha256);
    expect(
      headers['authorization'],
      'AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
      'SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, '
      'Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
    );
  });

  test('the S3 presigned URL example', () {
    const signer = SigV4(s3Keys, region: 'us-east-1', service: 's3');
    final url = signer.presign(
      method: 'GET',
      url: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
      at: may,
      expires: const Duration(days: 1),
    );
    expect(url.path, '/test.txt');
    expect(url.queryParameters, {
      'X-Amz-Algorithm': 'AWS4-HMAC-SHA256',
      'X-Amz-Credential': 'AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request',
      'X-Amz-Date': '20130524T000000Z',
      'X-Amz-Expires': '86400',
      'X-Amz-SignedHeaders': 'host',
      'X-Amz-Signature': 'aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404',
    });
  });

  test('temporary credentials add the token to the headers and to a presigned URL', () {
    const keys = AwsCredentials(accessKeyId: 'AKID', secretAccessKey: 'secret', sessionToken: 'token/=+');
    const signer = SigV4(keys, region: 'eu-west-1', service: 'dynamodb');
    final headers = signer.signHeaders(
      method: 'POST',
      url: Uri.parse('https://dynamodb.eu-west-1.amazonaws.com/'),
      at: may,
      body: const [],
    );
    expect(headers['x-amz-security-token'], 'token/=+');
    expect(headers['authorization'], contains('SignedHeaders=host;x-amz-date;x-amz-security-token,'));
    final url = const SigV4(keys, region: 'eu-west-1', service: 's3').presign(
      method: 'PUT',
      url: Uri.parse('https://b.s3.amazonaws.com/a b'),
      at: may,
      expires: const Duration(minutes: 15),
      headers: const {'content-type': 'image/png'},
    );
    expect(url.queryParameters['X-Amz-Security-Token'], 'token/=+');
    expect(url.queryParameters['X-Amz-SignedHeaders'], 'content-type;host');
    expect(url.query, contains('X-Amz-Security-Token=token%2F%3D%2B'));
  });

  test('awsEncode keeps the unreserved characters only, and a port that is not the default is in the host', () {
    expect(awsEncode('a-Z_0.~ /é'), 'a-Z_0.~%20%2F%C3%A9');
    const signer = SigV4(exampleKeys, region: 'us-east-1', service: 'dynamodb');
    final local = signer.signHeaders(method: 'POST', url: Uri.parse('http://localhost:8000/'), at: august);
    final other = signer.signHeaders(method: 'POST', url: Uri.parse('http://localhost:8001/'), at: august);
    expect(local['authorization'], isNot(other['authorization']));
  });

  group('AwsCredentials.fromEnvironment', () {
    test('reads the keys and the token', () {
      final keys = AwsCredentials.fromEnvironment(
        environment: const {
          'AWS_ACCESS_KEY_ID': 'AKID',
          'AWS_SECRET_ACCESS_KEY': 'secret',
          'AWS_SESSION_TOKEN': 'token',
        },
      );
      expect(keys, isPass(isA<AwsCredentials>().having((k) => k.sessionToken, 'sessionToken', 'token')));
      expect('${keys.valueOrNull}', isNot(contains('secret')));
    });

    test('gives every missing variable at one time', () {
      final result = AwsCredentials.fromEnvironment(environment: const {'AWS_SECRET_ACCESS_KEY': ''});
      final issues = (result as Fail<AwsCredentials>).issues.toList();
      expect(
        issues.map((issue) => '${issue.code} ${issue.at.pointer}'),
        [
          'cadence.required /AWS_ACCESS_KEY_ID',
          'cadence.required /AWS_SECRET_ACCESS_KEY',
        ],
      );
    });

    test('reads the region', () {
      expect(
        AwsCredentials.regionFromEnvironment(environment: const {'AWS_DEFAULT_REGION': 'eu-west-1'}),
        isPass('eu-west-1'),
      );
      expect(AwsCredentials.regionFromEnvironment(environment: const {}), isFail(hasIssue(code: 'cadence.required')));
    });
  });
}
