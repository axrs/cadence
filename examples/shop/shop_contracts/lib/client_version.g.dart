// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'client_version.dart';

/// The description of the issue kind [ClientUpgradeRequired]: its code, its status and its `fromParams`.
const _$ClientUpgradeRequiredInfo = IssueInfo<ClientUpgradeRequired>(
  'shop.client_upgrade_required',
  status: 400,
  fromParams: _$ClientUpgradeRequiredFromParams,
);

/// Makes a [ClientUpgradeRequired] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<ClientUpgradeRequired> _$ClientUpgradeRequiredFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$ClientUpgradeRequiredRead, strict: false).parse(params);

Checked<ClientUpgradeRequired> _$ClientUpgradeRequiredRead(ObjectReader f) {
  final minimum = f.required(
    'minimum',
    const Described(Integer(), 'The oldest version of the client that the shop accepts.'),
  );
  final version = f.optional(
    'version',
    const Described(
      Integer(),
      'The version that the request gave, or `null` if the request gave no version or a value that is not a number.',
    ),
  );
  return f.build(() => ClientUpgradeRequired(minimum.value, version: version.value));
}

/// The members of the issue kind [ClientUpgradeRequired]: `descriptor` and `params`. Only [ClientUpgradeRequired] mixes in this mixin.
base mixin _$ClientUpgradeRequiredIssue on DomainIssue {
  @override
  IssueInfo<ClientUpgradeRequired> get descriptor => _$ClientUpgradeRequiredInfo;

  @override
  Map<String, Object?> get params {
    final value = this as ClientUpgradeRequired;
    return {
      'minimum': value.minimum,
      'version': ?value.version,
    };
  }
}
