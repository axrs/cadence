part of 'contract_generator.dart';

/// The case lists of a union: the variants by their type, the parts of the variants, and the cases of `toData`.
typedef _Union = ({Map<String, ClassElement> variants, List<String> parts, List<String> cases});

/// The text of the contract of a union. The method `_union` puts the value of each placeholder `{{name}}` in it.
const _unionText = r'''
/// The contract of the union [{{className}}].
const _${{className}}Contract = Contract<{{className}}>(
  name: '{{className}}',
  schema: Union<{{className}}>({{discriminator}}, {
{{variantRules}}
  }{{options}}),
  toData: _${{className}}ToData,
);

Object? _${{className}}ToData({{className}} value) => switch (value) {
{{cases}}
};

{{parts}}''';

/// The text of an issue kind. The method `_issue` puts the value of each placeholder `{{name}}` in it.
const _issueText = r'''
/// The description of the issue kind [{{className}}]: its code, its status and its `fromParams`.
const _${{className}}Info = IssueInfo<{{className}}>({{code}}, status: {{status}}, fromParams: _${{className}}FromParams);

/// Makes a [{{className}}] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<{{className}}> _${{className}}FromParams(Map<String, Object?> params) =>
    const ObjectRule(_${{className}}Read, strict: false).parse(params);

Checked<{{className}}> _${{className}}Read(ObjectReader {{f}}) {
{{reads}}
  {{build}}
}

/// The members of the issue kind [{{className}}]: `descriptor` and `params`. Only [{{className}}] mixes in this mixin.
base mixin _${{className}}Issue on DomainIssue {
  @override
  IssueInfo<{{className}}> get descriptor => _${{className}}Info;

  @override
{{params}}
}
''';

/// The text of the getter `params` of an issue kind. The method `_paramsOf` puts the value of each placeholder
/// `{{name}}` in it.
const _paramsText = r'''
  Map<String, Object?> get params {
    final value = this as {{className}};
    return {
{{entries}}
    };
  }''';

/// The parts of a request of a client: the path, the query, the headers, the cookies and the body.
typedef _RequestParts = ({
  List<String> path,
  List<String> query,
  List<String> headers,
  List<String> cookies,
  List<String> body,
});

/// The text of the read and the Data of an object. The method `_object` puts the value of each placeholder
/// `{{name}}` in it.
const _objectText = r'''
{{contract}}{{readDoc}}Checked<{{className}}> _${{className}}Read(ObjectReader {{f}}) {
{{reads}}
  {{build}}
}

{{dataType}} _${{className}}ToData({{className}} value) => {
{{data}}
};
''';

/// The text of the contract of an object. The method `_object` puts the value of each placeholder `{{name}}` in it.
const _contractText = r'''
/// The contract `{{contractName}}` of [{{className}}].
const _${{className}}Contract = Contract<{{className}}>(name: {{nameLiteral}}, schema: {{schema}}, toData: _${{className}}ToData);

''';

/// The text of the parts of a request for a client. The method `_toRequest` puts the value of each placeholder
/// `{{name}}` in it.
const _toRequestText = r'''

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _${{className}}ToRequest({{className}} value) => {{const}}ClientRequestParts({{parts}});
''';

/// The text of the mixin of the members of a class. The method `_members` puts the value of each placeholder
/// `{{name}}` in it.
const _membersText = r'''
/// The members of [{{className}}]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _${{className}}Members {
  /// The value as a [{{className}}]. Only [{{className}}] mixes in this mixin.
  {{className}} get {{value}} => this as {{className}};

  @override
  bool operator ==(Object other) => identical(this, other) || {{equal}};

  @override
  int get hashCode => {{hash}};

  @override
  String toString() => '{{className}}({{texts}})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  {{className}} copyWith({{named}}) => {{copy}};
}
''';
